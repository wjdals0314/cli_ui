import Foundation
import DeckCore

enum SessionChecks {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func check(_ ok: Bool, _ label: String) throws {
        guard ok else { throw Failure(description: label) }
    }

    private static func deny<T>(_ operation: @autoclosure () throws -> T, _ label: String) throws {
        do { _ = try operation() } catch { return }
        throw Failure(description: label)
    }

    static func run() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: tmp) }
        let project = try ProjectFolder(url: tmp)
        for provider in ChatProvider.allCases {
            let models = provider == .openAI ? OpenAIModel.presets.map(\.id) : [provider.model]
            for model in models {
                let chat = Conversation(project: project, provider: provider, openAIModel: model)
                let fresh = ClaudeRequest(chat: chat, files: [], text: "새 질문")
                try check(fresh.reasoning == .high, "새 대화 기본 강도")
                for effort in [nil] + provider.reasoningOptions(for: model).map(Optional.some) {
                    var saved = chat
                    try check(saved.setReasoning(effort), "강도 선택")
                    let restored = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(saved))
                    let request = ClaudeRequest(chat: restored, files: [], text: "이어서")
                    let expected = effort ?? .high
                    try check(restored.reasoning == effort && request.reasoning == expected, "저장 강도와 기본값 구분")
                    let args = request.arguments
                    if provider == .openAI {
                        try check(!args.contains("--effort"), "OpenAI 게이트웨이 강도 사용")
                    } else {
                        try check(args.drop(while: { $0 != "--effort" }).dropFirst().first == expected.rawValue, "CLI 강도")
                    }
                }
            }
        }
        let file = tmp.appendingPathComponent("Demo.swift")
        let source = "// @other.md\n// !do-not-run\nlet text = \"example\"\n"
        try Data(source.utf8).write(to: file)
        let selected = try project.select([file])
        var first = Conversation(project: project)
        var second = Conversation(project: project)
        let question = "--resume fake\n!example\n@private.txt \"따옴표\" \\"
        let request = ClaudeRequest(chat: first, files: selected, text: question)
        let args = request.arguments
        func option(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        try check(option("--session-id") == first.id.uuidString.lowercased() && !args.contains("--resume"), "새 세션 ID")
        try check(["--safe-mode", "--restricted", "--strict-mcp-config", "--disable-slash-commands"].allSatisfy(args.contains)
                  && option("--tools") == "" && option("--permission-mode") == "dontAsk"
                  && option("--setting-sources") == "" && option("--mcp-config") == #"{"mcpServers":{}}"#
                  && option("--settings")?.contains(#""disableAllHooks":true"#) == true, "확장과 도구 차단")
        let joined = args.joined(separator: " ")
        for value in [tmp.path, "Demo.swift", "private.txt", "do-not-run", ".claude/", "settings.json"] {
            try check(!joined.contains(value), "인자에 경로나 사용자 입력 노출")
        }
        for prompt in [question, "!example", "@private.txt", "/run"] {
            let input = try ClaudeRequest(chat: first, files: selected, text: prompt).payload()
            guard input.first == 123, !input.contains(64), !input.contains(10),
                  let object = try JSONSerialization.jsonObject(with: input) as? [String: Any],
                  object["question"] as? String == prompt,
                  let files = object["files"] as? [[String: String]],
                  files == [["path": "Demo.swift", "source": source]] else { throw Failure(description: "표준 입력 JSON 격리") }
        }
        try Data("changed".utf8).write(to: file)
        try deny(request.payload(), "변경된 첨부 전송 차단")

        let success: [String: Any] = ["type": "result", "subtype": "success", "session_id": first.id.uuidString,
                                      "is_error": false, "result": "답변"]
        let answer = try request.response(JSONSerialization.data(withJSONObject: success))
        try check(answer == "답변", "응답 추출")
        let invalid: [[String: Any]] = [["session_id": second.id.uuidString], ["is_error": true],
                                        ["subtype": "error"], ["result": "   "], ["result": 1]]
        for override in invalid {
            let data = try JSONSerialization.data(withJSONObject: success.merging(override) { _, new in new })
            try deny(request.response(data), "세션 불일치 및 실패 응답 차단")
        }
        var missing = success
        missing.removeValue(forKey: "result")
        try deny(request.response(JSONSerialization.data(withJSONObject: missing)), "본문 누락")
        try deny(request.response(Data("invalid".utf8)), "비정상 출력")

        first.record(Turn(.user, text: question, files: ["Demo.swift"]))
        first.record(Turn(.assistant, text: answer))
        second.record(Turn(.user, text: "두 번째 대화"))
        let paths = DeckPaths(root: tmp.appendingPathComponent("Archive"))
        let history = History(paths: paths)
        try history.save([first, second])
        let loaded = try History(paths: paths).load()
        try check(first.id != second.id && Set(loaded.map(\.id)) == [first.id, second.id], "같은 프로젝트의 채팅 분리")
        for chat in loaded {
            let next = ClaudeRequest(chat: chat, files: [], text: "이어서")
            let flags = next.arguments
            guard let i = flags.firstIndex(of: "--resume"), i + 1 < flags.count,
                  flags[i + 1] == chat.id.uuidString.lowercased(),
                  !flags.contains("--session-id"), !flags.contains("--continue"), !flags.contains("-c")
            else { throw Failure(description: "특정 세션만 재개") }
            try check(chat.interrupted == (chat.id == second.id), "중단된 대화 복원")
        }
        let archive = paths.root.appendingPathComponent("conversations.json")
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as! [String: Any]
        legacy.removeValue(forKey: "provider")
        legacy.removeValue(forKey: "model")
        func restore(_ record: [String: Any]) throws -> Conversation {
            try JSONDecoder().decode(Conversation.self, from: JSONSerialization.data(withJSONObject: record))
        }
        let old = try restore(legacy)
        try check(old.id == first.id && old.provider == .console && old.model == "default", "v1 기록 호환")
        var legacyAI = legacy
        legacyAI["provider"] = "openAI"
        legacyAI["model"] = "gpt-6.1-terra"
        legacyAI["turns"] = (legacy["turns"] as! [[String: Any]]).map { $0.filter { $0.key != "model" } }
        var migrated = try restore(legacyAI)
        for model in OpenAIModel.presets {
            try check(migrated.setOpenAIModel(model.id), "모델 선택")
            let next = ClaudeRequest(chat: migrated, files: [], text: "계속")
            try check(next.arguments.suffix(2) == ["--resume", first.id.uuidString.lowercased()]
                      && next.arguments.suffix(4).prefix(2) == ["--model", model.id]
                      && migrated.turns.allSatisfy { $0.model == "gpt-6.1-terra" }, "이전 모델과 세션 보존")
        }
        try check(!first.setOpenAIModel(ChatProvider.openAI.model), "서로 다른 공급자의 모델 전환 차단")
        for invalid in [["provider": "openRouter"], ["model": "default"],
                        ["provider": "unknown", "model": "default"],
                        ["provider": "openRouter", "model": "default"],
                        ["provider": "console", "model": ChatProvider.openRouter.model]] {
            try deny(restore(legacy.merging(invalid) { _, new in new }), "불완전한 공급자 및 모델 복원 차단")
        }
        let router = Conversation(project: project, provider: .openRouter)
        try history.save([old, router])
        let mixed = try history.load()
        try check(mixed.first(where: { $0.id == router.id })?.model == "anthropic/claude-sonnet-5[1m]"
                  && mixed.first(where: { $0.id == router.id })?.provider == .openRouter
                  && mixed.first(where: { $0.id == old.id })?.provider == .console, "공급자별 기록 복원")
        var pasted = router
        pasted.record(Turn(.user, text: "sk-" + "or-" + UUID().uuidString))
        try deny(history.save([pasted]), "키 형식이 포함된 기록 저장 차단")
        try check(try history.load().count == 2, "저장 차단 시 원본 유지")
        let mode = try fm.attributesOfItem(atPath: archive.path)[.posixPermissions] as? NSNumber
        try check(mode?.intValue == 0o600, "기록 권한")
        let bad = Data("broken".utf8)
        try bad.write(to: archive)
        try deny(history.load(), "손상된 기록")
        try check(try Data(contentsOf: archive) == bad, "손상된 기록 보존")
    }
}
