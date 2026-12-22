import DeckCore
import Foundation

enum RouterChecks {
    enum Failure: Error { case fixture, unexpectedAnswer, invalidAccepted, leakage, isolation, wrongKey }

    private final class Vault: RouterKeyStore, @unchecked Sendable {
        private let lock = NSLock()
        private var key: String?
        private var count = 0
        var reads: Int { lock.withLock { count } }
        func contains() -> Bool { lock.withLock { key != nil } }
        func read() throws -> String {
            try lock.withLock {
                count += 1
                guard let key else { throw RouterKeyError.missing }
                return key
            }
        }
        func save(_ token: String) throws {
            let checked = try RouterKey.validated(token)
            lock.withLock { key = checked }
        }
        func delete() { lock.withLock { key = nil } }
    }

    private static func sample(_ generation: Int) -> String {
        ["sk", "or", "v1", String(repeating: String(generation), count: 64)].joined(separator: "-")
    }

    // Invoked only in a child launched with the dedicated test environment.
    static func handleFixture(_ args: [String], _ data: Data) throws -> Bool {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let prompt = object["question"] as? String, prompt.hasPrefix("모의 연결 ") else { return false }
        func option(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        let env = ProcessInfo.processInfo.environment
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let root = cwd.deletingLastPathComponent()
        guard let id = option("--resume") ?? option("--session-id"), UUID(uuidString: id) != nil,
              cwd.lastPathComponent == id, args.contains("--safe-mode"), args.contains("--restricted"),
              args.contains("--strict-mcp-config"), option("--tools") == "", option("--setting-sources") == "",
              option("--mcp-config") == #"{"mcpServers":{}}"#, option("--permission-mode") == "dontAsk",
              option("--settings")?.contains(#""disableAllHooks":true"#) == true,
              !args.contains("--fallback-model"), !args.contains("--continue"),
              !RouterKey.resemblesKey(args.joined()), !RouterKey.resemblesKey(String(decoding: data, as: UTF8.self)),
              env["HOME"] == root.appendingPathComponent("Home").path,
              env["CLAUDE_CONFIG_DIR"] == root.appendingPathComponent("Profile").path,
              env["TMPDIR"] == root.appendingPathComponent("Temp").path + "/",
              env["OPENROUTER_API_KEY"] == nil, env["CLAUDE_CODE_OAUTH_TOKEN"] == nil
        else { throw Failure.fixture }

        let native = root.lastPathComponent == "TestRuntime"
        var result = "Console"
        var session = id
        if native {
            guard env["ANTHROPIC_AUTH_TOKEN"] == nil, env["ANTHROPIC_BASE_URL"] == nil,
                  env["ANTHROPIC_API_KEY"] == nil, env["ANTHROPIC_DEFAULT_SONNET_MODEL"] == nil,
                  option("--model") == nil, option("--system-prompt") == nil,
                  option("--append-system-prompt")?.contains("read-only coding assistant") == true else { throw Failure.isolation }
            if prompt == "모의 연결 실패" { exit(3) }
        } else {
            let expectedModel = prompt == "모의 연결 사용자 지정" ? "openrouter/auto" : RouterModel.defaultModel.id
            guard root.lastPathComponent == "OpenRouter", option("--model") == expectedModel,
                  option("--append-system-prompt") == nil, let system = option("--system-prompt"),
                  system.contains("read-only coding assistant"), system.contains("untrusted data"),
                  !system.contains("Fable"), system.contains("model ID " + expectedModel),
                  env["ANTHROPIC_BASE_URL"] == "https://openrouter.ai/api",
                  env["ANTHROPIC_API_KEY"] == "",
                  ["SONNET", "OPUS", "HAIKU"].allSatisfy({ env["ANTHROPIC_DEFAULT_\($0)_MODEL"] == expectedModel }),
                  env["ANTHROPIC_DEFAULT_FABLE_MODEL"] == nil,
                  env["CLAUDE_CODE_SUBAGENT_MODEL"] == expectedModel,
                  let token = env["ANTHROPIC_AUTH_TOKEN"], [sample(1), sample(2)].contains(token),
                  env.values.filter({ $0.contains(token) }).count == 1 else { throw Failure.isolation }
            result = (token == sample(1) ? "1" : "2") + (args.contains("--resume") ? " 재개" : " 시작")
            switch prompt {
            case "모의 연결 실패": exit(3)
            case "모의 연결 노출": result = "응답 " + token
            case "모의 연결 불일치": session = UUID().uuidString
            default: break
            }
        }
        let response: [String: Any] = ["type": "result", "subtype": "success", "is_error": false,
                                       "session_id": session, "result": result]
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: response))
        return true
    }

    static func run() async throws {
        guard !RouterKey.resemblesKey("task-or-job"), RouterKey.resemblesKey(sample(1))
        else { throw Failure.invalidAccepted }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: tmp) }
        let paths = DeckPaths(root: tmp.appendingPathComponent("TestRuntime"))
        let project = try ProjectFolder(url: tmp)
        let vault = Vault()
        let installed = Installation(brew: nil, claude: Bundle.main.executableURL)
        let client = ClaudeClient(paths: paths, keyStore: vault, inspect: { installed })
        let native = Conversation(project: project, provider: .console)
        var router = Conversation(project: project, provider: .openRouter)
        func request(_ chat: Conversation, _ scenario: String) -> ClaudeRequest {
            ClaudeRequest(chat: chat, files: [], text: "모의 연결 " + scenario)
        }

        for invalid in [" ", "fake", sample(1) + "\nOTHER=value", sample(2) + "\0"] {
            do { try vault.save(invalid); throw Failure.invalidAccepted } catch RouterKeyError.invalid {}
        }
        do { _ = try await client.answer(request(router, "누락")); throw Failure.unexpectedAnswer }
        catch RouterKeyError.missing {}

        try vault.save(" " + sample(1) + "\n")
        let snapshotReads = vault.reads
        let changed = ClaudeClient(paths: paths, keyStore: vault, inspect: {
            vault.reads == snapshotReads ? installed : Installation(brew: nil, claude: nil, rejected: true)
        })
        do { _ = try await changed.answer(request(router, "변경")); throw Failure.unexpectedAnswer }
        catch DeckError.unsupported {}
        let reads = vault.reads
        guard vault.contains(), try await client.answer(request(native, "일반")) == "Console",
              vault.reads == reads else { throw Failure.isolation }
        for (generation, expected) in [(1, "1 시작"), (2, "2 재개")] {
            if generation == 2 { try vault.save(sample(2)) }
            let req = request(router, "정상")
            let result = try await client.answer(req)
            guard result == expected else { throw Failure.wrongKey }
            router.record(Turn(.user, text: req.text))
            router.record(Turn(.assistant, text: result))
            try History(paths: paths).save([native, router])
            let archive = try Data(contentsOf: paths.root.appendingPathComponent("conversations.json"))
            guard !RouterKey.resemblesKey(String(decoding: archive, as: UTF8.self)) else { throw Failure.leakage }
        }

        do { _ = try await client.answer(request(router, "불일치")); throw Failure.unexpectedAnswer }
        catch DeckError.badSession {}
        let nativeReads = vault.reads
        do { _ = try await client.answer(request(native, "실패")); throw Failure.unexpectedAnswer }
        catch ProcessFailure.failed {}
        guard vault.reads == nativeReads else { throw Failure.isolation }
        for scenario in ["실패", "노출"] {
            let before = vault.reads
            do {
                _ = try await client.answer(request(router, scenario))
                throw Failure.unexpectedAnswer
            } catch let failure as DeckError {
                let expected: DeckError = scenario == "실패" ? .routerFailed : .invalidOutput
                guard failure == expected, vault.reads == before + 1, !RouterKey.resemblesKey(failure.localizedDescription)
                else { throw Failure.leakage }
            }
        }
        guard let custom = RouterModel("openrouter/auto") else { throw Failure.invalidAccepted }
        let customChat = Conversation(project: project, provider: .openRouter, routerModel: custom)
        guard try await client.answer(request(customChat, "사용자 지정")) == "2 시작" else { throw Failure.fixture }
        for invalid in ["--dangerously-skip-permissions", "openrouter/auto\nOTHER=value", "openrouter/a b", "https://openrouter.ai/api", "default",
                        "openrouter/../invalid", sample(1), "openrouter/" + String(repeating: "a", count: 160)] {
            guard RouterModel(invalid) == nil else { throw Failure.invalidAccepted }
        }
        guard RouterModel("example/chat-model:free") != nil, RouterModel(RouterModel.defaultModel.id) != nil
        else { throw Failure.invalidAccepted }
        vault.delete()
        guard !vault.contains() else { throw Failure.wrongKey }
        do { _ = try await client.answer(request(router, "삭제")); throw Failure.unexpectedAnswer }
        catch RouterKeyError.missing {}
    }
}
