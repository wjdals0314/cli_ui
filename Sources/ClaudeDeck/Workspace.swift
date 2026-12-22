import AppKit
import SwiftUI
import DeckCore

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var chats: [Conversation] = []
    @Published private(set) var active: Conversation?
    @Published private(set) var files: [Attachment] = []
    @Published private(set) var installation: Installation?
    @Published private(set) var sending = false
    @Published private(set) var checking = false
    @Published private(set) var canSave = true
    @Published var setup = false
    @Published var plan: SetupPlan?
    @Published var notice: String?
    @Published var setupMessage: String?
    @Published var text = ""
    let demo: Bool
    let paths: DeckPaths
    private let client: any Responding
    private let archive: History
    private let detectInstallation: @Sendable () -> Installation
    private var task: Task<Void, Never>?
    private var loaded = false

    init(paths: DeckPaths, demo: Bool = false,
         detectInstallation: @escaping @Sendable () -> Installation = { Installation.inspect() }) {
        self.paths = paths
        self.demo = demo
        self.detectInstallation = detectInstallation
        self.archive = History(paths: paths)
        if demo { self.client = ExampleClient() }
        else { self.client = ClaudeClient(paths: paths) }
    }

    var ready: Bool {
        demo || (try? installation?.executable()) != nil
    }

    func load() async {
        guard !loaded else { return }
        loaded = true
        do {
            chats = try archive.load()
            active = chats.first
            if demo && active == nil { try prepareExample() }
        } catch {
            canSave = false
            notice = DeckError.archive.localizedDescription
        }
        await refresh()
        if !demo && (!ready || chats.isEmpty) { setup = true }
    }

    func refresh() async {
        guard !demo, !checking else { return }
        checking = true
        installation = await Task.detached(priority: .userInitiated, operation: detectInstallation).value
        checking = false
    }

    func chooseProject() {
        guard !sending, !demo else { return }
        let panel = NSOpenPanel()
        panel.message = "폴더만 선택해도 코드를 읽거나 명령을 실행하지 않아요."
        panel.prompt = "프로젝트 선택"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.resolvesAliases = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { start(try ProjectFolder(url: url)) }
        catch { notice = error.localizedDescription }
    }

    func start(_ project: ProjectFolder? = nil) {
        guard !sending else { return }
        guard let project = project ?? active?.project else { chooseProject(); return }
        if active?.turns.isEmpty == true && active?.project == project { return }
        switchTo(Conversation(project: project))
    }

    func switchTo(_ chat: Conversation) {
        guard !sending, active?.id != chat.id else { return }
        active = chat
        files = []
        text = ""
        notice = nil
    }

    func chooseFiles() {
        guard !sending, let project = active?.project else { return }
        do {
            if demo {
                files = try project.select([project.url.appendingPathComponent("Greeting.swift")])
            } else {
                try project.validate()
                let panel = NSOpenPanel()
                panel.directoryURL = project.url
                panel.prompt = "선택 완료"
                panel.message = "최대 5개까지 선택할 수 있어요. 새 선택으로 기존 첨부 목록을 교체해요."
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = true
                panel.resolvesAliases = false
                guard panel.runModal() == .OK else { return }
                files = try project.select(panel.urls)
            }
            notice = nil
        } catch { notice = error.localizedDescription }
    }

    func remove(_ attachment: Attachment) {
        if !sending { files.removeAll { $0.id == attachment.id } }
    }

    func send() {
        guard !sending, task == nil, canSave, let chat = active else { return }
        guard ready else { setup = true; return }
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        let request = ClaudeRequest(chat: chat, files: files, text: input)
        do { _ = try request.payload() }
        catch { notice = error.localizedDescription; return }
        var pending = chat
        pending.record(Turn(.user, text: input, files: files.map(\.path)))
        // Journal the exact UUID first. A crash or cancellation must never resume another conversation.
        guard persist(pending) else { return }
        files = []
        text = ""
        notice = nil
        sending = true
        task = Task {
            defer { sending = false; task = nil }
            do {
                let result = try await client.answer(request)
                try Task.checkCancellation()
                pending.record(Turn(.assistant, text: result))
                _ = persist(pending)
            } catch is CancellationError {
                notice = "요청을 중지했어요. CLI에서 처리한 내용은 세션에 남을 수 있어요."
            } catch {
                notice = error is DeckError || error is ProcessFailure
                    ? error.localizedDescription : "요청을 완료하지 못했어요. CLI 설치와 첨부 파일을 확인해 주세요."
            }
        }
    }

    func stop() { task?.cancel() }

    private func persist(_ chat: Conversation) -> Bool {
        chats.removeAll { $0.id == chat.id }
        chats.insert(chat, at: 0)
        active = chat
        do { try archive.save(chats); return true }
        catch {
            canSave = false
            notice = DeckError.archive.localizedDescription
            return false
        }
    }

    func preview(_ step: SetupStep) {
        guard !demo, !sending, let installation else { return }
        do { plan = try SetupPlan(step, installed: installation, paths: paths); setupMessage = nil }
        catch { setupMessage = error.localizedDescription }
    }

    func approve(_ shown: SetupPlan) async {
        guard !demo, !sending, !checking, plan?.id == shown.id else { return }
        plan = nil
        checking = true
        defer { checking = false }
        do {
            let current = await Task.detached { Installation.inspect() }.value
            installation = current
            let command = try shown.approvedCommand(paths: paths, current: current)
            let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            _ = try await NSWorkspace.shared.open([command], withApplicationAt: terminal, configuration: .init())
            setupMessage = "터미널의 안내를 완료한 뒤 ‘다시 확인’을 눌러 주세요. 암호는 앱에 입력하지 마세요."
        } catch {
            setupMessage = error is DeckError ? error.localizedDescription : "터미널을 열지 못했어요. 설치 상태를 다시 확인해 주세요."
        }
    }

    private func prepareExample() throws {
        let folder = try paths.directory("Example")
        let file = folder.appendingPathComponent("Greeting.swift")
        try Data("func greet(_ name: String) -> String { \"Hello, \" + name }\n".utf8)
            .write(to: file, options: .withoutOverwriting)
        start(try ProjectFolder(url: folder))
        chooseFiles()
        text = "이 함수가 어떻게 동작하는지 설명해 줘."
    }
}

private struct ExampleClient: Responding {
    func answer(_ request: ClaudeRequest) async throws -> String {
        _ = try request.payload()
        try await Task.sleep(nanoseconds: 300_000_000)
        let text = request.resuming ? "같은 예제 세션에서 이어서 답변했어요."
            : "greet 함수는 이름 앞에 Hello와 쉼표를 붙여요. 예를 들어 greet(\"Mina\")는 \"Hello, Mina\"를 반환합니다."
        let data = try JSONSerialization.data(withJSONObject: [
            "type": "result", "subtype": "success", "is_error": false, "result": text, "session_id": request.id.uuidString
        ])
        return try request.response(data)
    }
}
