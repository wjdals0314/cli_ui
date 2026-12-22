import Foundation
import DeckCore

enum SelectionChecks {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func deny<T>(_ operation: @autoclosure () throws -> T, _ label: String) throws {
        do { _ = try operation() } catch { return }
        throw Failure(description: "차단 실패 — \(label)")
    }

    static func run() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("demo")
        let outside = tmp.appendingPathComponent("demo-copy")
        let src = root.appendingPathComponent("Sources")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        let file = src.appendingPathComponent("테스트 파일.swift")
        let foreign = outside.appendingPathComponent("테스트 파일.swift")
        let body = Data("let n = 1\r\n".utf8)
        try body.write(to: file)
        try body.write(to: foreign)
        let project = try ProjectFolder(url: root)
        let restored = try JSONDecoder().decode(ProjectFolder.self, from: JSONEncoder().encode(project))
        try restored.validate()
        guard restored == project, let original = try project.select([file]).first,
              original.path == "Sources/테스트 파일.swift", body.elementsEqual(original.text.utf8)
        else { throw Failure(description: "프로젝트 복원과 상대 경로") }
        try original.validate(in: restored)
        try deny(project.select([file, file]), "중복")
        try deny(project.select([foreign]), "같은 접두사 외부 폴더")
        try deny(project.select([src.appendingPathComponent("../Sources/테스트 파일.swift")]), "상위 경로")
        try deny(project.select([URL(string: "https://example.invalid/File.swift")!]), "비로컬 URL")

        for name in [".env", ".hidden.swift", "CLAUDE.md", "config.ts", "secret.py", "auth.json", "id_rsa.txt"] {
            let bad = root.appendingPathComponent(name)
            try body.write(to: bad)
            try deny(project.select([bad]), name)
        }
        let sample = root.appendingPathComponent("Note.md")
        for bytes in [Data([255]), Data([97, 0]), Data("password: placeholder".utf8),
                      Data("-----BEGIN PRIVATE KEY-----".utf8), Data(repeating: 65, count: 65_537)] {
            try bytes.write(to: sample)
            try deny(project.select([sample]), "비밀값, 바이너리, 파일 용량")
        }
        let files = (0..<6).map { root.appendingPathComponent("File\($0).swift") }
        for item in files { try body.write(to: item) }
        try deny(project.select(files), "개수")
        for item in files.prefix(2) { try Data(repeating: 65, count: 65_536).write(to: item) }
        _ = try project.select(Array(files.prefix(2)))
        try deny(project.select(Array(files.prefix(3))), "합계")

        try Data("let n = 2\r\n".utf8).write(to: file)
        try deny(original.validate(in: project), "크기가 같은 변경")
        try body.write(to: file)
        let renewed = try project.select([file])[0]
        try body.write(to: file, options: .atomic)
        try deny(renewed.validate(in: project), "내용이 같은 교체")
        let hard = outside.appendingPathComponent("Hard.swift")
        try fm.linkItem(at: file, to: hard)
        try deny(project.select([file]), "하드 링크")
        try fm.removeItem(at: hard)
        let before = try project.select([file])[0]
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: foreign)
        try deny(project.select([file]), "파일 링크")
        try deny(before.validate(in: project), "선택 이후 파일 링크 교체")
        try fm.removeItem(at: file)
        try body.write(to: file)
        for dir in [src, root] {
            let moved = tmp.appendingPathComponent("Moved")
            let item = try project.select([file])[0]
            try fm.moveItem(at: dir, to: moved)
            try fm.createSymbolicLink(at: dir, withDestinationURL: moved)
            try deny(project.select([file]), "폴더 링크")
            try deny(item.validate(in: project), "선택 이후 폴더 링크 교체")
            if dir == root { try deny(ProjectFolder(url: root), "루트 링크") }
            try fm.removeItem(at: dir)
            try fm.moveItem(at: moved, to: dir)
        }
        // The assistant's result does not select a path, write anything, or bypass approval checks.
        let attachment = try project.select([file])[0]
        let chat = Conversation(project: project)
        let request = ClaudeRequest(chat: chat, files: [attachment], text: "n 값을 바꿔줘", proposesEdit: true)
        let proposalData = try JSONSerialization.data(withJSONObject: [
            "summary": "n 변경", "replacement": "let n = 99\n", "path": foreign.path
        ])
        let proposal = try EditProposal(result: String(decoding: proposalData, as: UTF8.self), request: request)
        guard try Data(contentsOf: file) == body, proposal.original.path == attachment.path else {
            throw Failure(description: "승인 전 원본, 모델 경로 무시")
        }
        try deny(proposal.apply(in: ProjectFolder(url: outside)), "다른 프로젝트")
        try Data("let n = 77\n".utf8).write(to: file)
        try deny(proposal.apply(in: project), "검토 이후 변경")
        try body.write(to: file)
        let fresh = ClaudeRequest(chat: chat, files: try project.select([file]), text: "n 값을 바꿔줘", proposesEdit: true)
        try deny(EditProposal(result: #"{"summary":"변경","replacement":"password: fabricated"}"#, request: fresh), "민감한 내용")
        let approval = try EditProposal(result: String(decoding: proposalData, as: UTF8.self), request: fresh)
        try approval.apply(in: project)
        guard try String(contentsOf: file, encoding: .utf8) == "let n = 99\n" else {
            throw Failure(description: "승인한 파일 적용")
        }
        try deny(approval.apply(in: project), "이전 승인 재사용")
        let linkedRequest = ClaudeRequest(chat: chat, files: try project.select([file]), text: "한 번 더", proposesEdit: true)
        let linked = try EditProposal(result: #"{"summary":"변경","replacement":"let n = 0"}"#, request: linkedRequest)
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: foreign)
        try deny(linked.apply(in: project), "검토 이후 외부 링크로 바뀐 파일")
        try fm.removeItem(at: file)
        try body.write(to: file)
        try fm.moveItem(at: root, to: tmp.appendingPathComponent("Replaced"))
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        try deny(restored.validate(), "복원 뒤 프로젝트 교체")
        guard try Data(contentsOf: foreign) == body else { throw Failure(description: "외부 파일 보존") }
    }
}
