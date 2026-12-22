import Foundation
import DeckCore

enum ProcessChecks {
    enum Failure: Error { case fixture, expectedFailure }

    // This test executable doubles as a child process. No provider or installer is contacted.
    static func fixture() throws {
        let args = CommandLine.arguments
        let mode = args[1]
        switch mode {
        case "--wait": Thread.sleep(forTimeInterval: 10)
        case "--fail": exit(4)
        case "--overflow": FileHandle.standardOutput.write(Data(repeating: 65, count: 4_194_305))
        case "-p":
            let data = FileHandle.standardInput.readDataToEndOfFile()
            if try RouterChecks.handleFixture(args, data) { return }
            guard let id = args.last, let uuid = UUID(uuidString: id),
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let question = object["question"] as? String, question.contains("질문"),
                  FileManager.default.currentDirectoryPath.hasSuffix(id),
                  args.contains("--restricted"), args.contains("--safe-mode"),
                  ProcessInfo.processInfo.environment["CLAUDE_CODE_RESTRICTED"] == "1" else { throw Failure.fixture }
            let response: [String: Any] = ["type": "result", "subtype": "success", "is_error": false,
                "session_id": uuid.uuidString, "result": args.contains("--resume") ? "이어짐" : "시작"]
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: response))
        default: throw Failure.fixture
        }
    }

    static func run() async throws {
        guard let binary = Bundle.main.executableURL else { throw Failure.fixture }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: tmp) }
        let paths = DeckPaths(root: tmp.appendingPathComponent("TestRuntime"))
        let env = try paths.environment()
        let project = try ProjectFolder(url: tmp)
        var chat = Conversation(project: project)
        let directory = try paths.directory(chat.id.uuidString.lowercased())
        let runner = ProcessRunner()
        let file = tmp.appendingPathComponent("Greeting.swift")
        try Data(repeating: 65, count: 65_536).write(to: file)
        let files = try project.select([file])
        for expected in ["시작", "이어짐"] {
            let req = ClaudeRequest(chat: chat, files: files, text: "질문 $(example) --anything")
            let data = try await runner.run(executable: binary, arguments: req.arguments, environment: env,
                                            directory: directory, input: req.payload(), timeout: 5)
            guard try req.response(data) == expected else { throw Failure.fixture }
            chat.record(Turn(.user, text: req.text))
            chat.record(Turn(.assistant, text: expected))
        }
        for mode in ["--fail", "--overflow", "--wait"] {
            do {
                _ = try await runner.run(executable: binary, arguments: [mode], environment: env,
                    directory: directory, input: Data(), timeout: mode == "--wait" ? 0.2 : 5)
                throw Failure.expectedFailure
            } catch ProcessFailure.failed where mode == "--fail" {
            } catch ProcessFailure.timeout where mode == "--wait" {
            } catch ProcessFailure.oversized where mode == "--overflow" {}
        }
        let task = Task { try await runner.run(executable: binary, arguments: ["--wait"], environment: env,
                                               directory: directory, input: Data(), timeout: 5) }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        do { _ = try await task.value; throw Failure.expectedFailure } catch is CancellationError {}
    }
}
