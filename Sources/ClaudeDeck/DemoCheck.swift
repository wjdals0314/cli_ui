import AppKit
import DeckCore
import SwiftUI

// Explicit offline self-check for both SwiftPM and the packaged executable.
@MainActor
enum DemoCheck {
    enum Failure: Error { case rendering, conversation, setup, provider, isolation, typing, deletion }

    static func run() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let paths = DeckPaths(root: fm.temporaryDirectory.appendingPathComponent("DeckCheck-\(UUID())"))
        defer { try? fm.removeItem(at: paths.root) }
        try await checkSetup(paths)
        try await checkHistoryFailures(DeckPaths(root: try paths.directory("MockHistory")))
        try await checkProviders(DeckPaths(root: try paths.directory("MockProviders")))
        try await checkOpenAI(DeckPaths(root: try paths.directory("MockOpenAI")))
        try await checkEditReview(DeckPaths(root: try paths.directory("MockEdits")))
        let state = Workspace(paths: paths, demo: true)
        await state.load()
        guard let first = state.active, state.files.count == 1 else { throw Failure.conversation }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1180, height: 750),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: DeckView(state: state))
        window.contentView = host
        try await render(host, "welcome")
        try await checkComposer(host, window: window, state: state)
        guard let saved = state.active, saved.id == first.id, saved.turns.count == 2, state.files.isEmpty
        else { throw Failure.conversation }
        state.start()
        state.text = "두 번째 대화"
        try await send(state)
        guard state.active?.id != first.id else { throw Failure.conversation }
        try await checkDraftInput(host, state: state, other: saved)
        let restored = Workspace(paths: paths, demo: true)
        await restored.load()
        guard restored.chats.count == 2, let original = restored.chats.first(where: { $0.id == first.id })
        else { throw Failure.conversation }
        restored.switchTo(original)
        restored.text = "이어서 설명해 줘."
        try await send(restored)
        guard restored.active?.id == first.id, restored.active?.turns.count == 4,
              restored.active?.turns.last?.text.contains("같은 예제 세션") == true else { throw Failure.conversation }
        host.rootView = DeckView(state: restored)
        window.setContentSize(NSSize(width: 900, height: 625))
        try await render(host, "resumed")
        guard let other = restored.chats.first(where: { $0.id != first.id }) else { throw Failure.deletion }
        restored.text = "작성 중인 초안"
        guard restored.deleteChat(other.id), restored.chats.map(\.id) == [first.id],
              restored.active?.id == first.id, restored.text == "작성 중인 초안",
              try History(paths: paths).load().map(\.id) == [first.id]
        else { throw Failure.deletion }
        guard restored.deleteChat(first.id), !restored.deleteChat(first.id),
              restored.chats.isEmpty, restored.active?.id != first.id,
              restored.active?.project == first.project, restored.active?.turns.isEmpty == true,
              restored.text.isEmpty, try History(paths: paths).load().isEmpty
        else { throw Failure.deletion }
        let reopened = Workspace(paths: paths, demo: true)
        await reopened.load()
        guard reopened.chats.isEmpty, reopened.active?.id != first.id else { throw Failure.deletion }
        try await render(host, "deleted")
        window.orderOut(nil)
    }

    private static func checkEditReview(_ paths: DeckPaths) async throws {
        let state = Workspace(paths: paths, demo: true)
        await state.load()
        guard let chat = state.active, let file = state.files.first else { throw Failure.conversation }
        let url = chat.project.url.appendingPathComponent(file.path)
        let original = try Data(contentsOf: url)
        state.toggleEditing()
        state.text = "인사말을 한국어로 바꿔줘"
        let extra = chat.project.url.appendingPathComponent("Extra.swift")
        try original.write(to: extra)
        try state.attach([extra, url])
        state.send()
        guard !state.sending, state.editFileNotice != nil, state.chats.isEmpty, let first = state.files.first
        else { throw Failure.conversation }
        state.remove(first)
        guard state.editFileNotice == nil, state.notice == nil, state.files.first?.path == file.path
        else { throw Failure.conversation }
        try await send(state)
        guard let cancelled = state.pendingEdit, try Data(contentsOf: url) == original
        else { throw Failure.conversation }
        let view = NSHostingView(rootView: EditReview(proposal: cancelled, cancel: {}, apply: {}))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 530),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil) }
        try await render(view, "edit-review", minimum: (700, 490))
        state.pendingEdit = nil
        state.applyEdit(cancelled)
        guard try Data(contentsOf: url) == original else { throw Failure.conversation }
        state.text = "인사말을 한국어로 바꿔줘"
        state.send()
        guard let origin = state.active else { throw Failure.conversation }
        let other = Conversation(project: chat.project)
        state.switchTo(other)
        state.text = "다른 대화"
        try await waitForReply(state)
        guard state.active?.id == other.id, state.text == "다른 대화", state.pendingEdit == nil,
              state.files.isEmpty, !state.editing, state.hasPendingEdit(for: origin), !state.hasPendingEdit(for: other)
        else { throw Failure.conversation }
        state.switchTo(origin)
        guard state.editing, state.files.first?.path == file.path, let approved = state.pendingEdit, approved.id != cancelled.id else { throw Failure.conversation }
        guard let draft = state.unsent.first, draft.id == other.id else { throw Failure.conversation }
        state.switchTo(draft)
        state.applyEdit(approved)
        guard state.text == "다른 대화", state.pendingEdit == nil, try Data(contentsOf: url) == original
        else { throw Failure.conversation }
        state.switchTo(origin)
        state.applyEdit(approved)
        guard state.active?.id == chat.id, state.pendingEdit == nil, !state.hasPendingEdit(for: origin),
              try String(contentsOf: url, encoding: .utf8).contains("안녕하세요"),
              state.files.first?.text == approved.replacement,
              let stored = try History(paths: paths).load().first(where: { $0.id == chat.id }),
              stored.turns.first(where: { $0.id == cancelled.id })?.appliedFile == nil,
              stored.turns.last?.id == approved.id, stored.turns.last?.appliedFile == file.path,
              stored.turns.last?.text.contains("아직 파일") == false else { throw Failure.conversation }
    }

    private static func composer(in view: NSView) -> ComposerTextView? {
        if let input = view as? ComposerTextView { return input }
        return view.subviews.lazy.compactMap(composer(in:)).first
    }

    private static func checkDraftInput(_ host: NSView, state: Workspace, other: Conversation) async throws {
        try await render(host, "draft-input")
        guard let current = state.active, let input = composer(in: host) else { throw Failure.typing }
        let insertion = NSRange(location: NSNotFound, length: 0)
        input.insertText("초안 ", replacementRange: insertion)
        input.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: insertion)
        guard input.hasMarkedText(), state.text == "초안 한" else { throw Failure.typing }
        state.switchTo(other)
        try await render(host, "draft-other")
        guard let second = composer(in: host), second.string.isEmpty else { throw Failure.typing }
        second.insertText("한글 선택", replacementRange: insertion)
        let range = NSRange(location: 0, length: 2)
        second.setSelectedRange(range)
        state.switchTo(current)
        try await render(host, "draft-restored")
        guard composer(in: host)?.string == "초안 한" else { throw Failure.typing }
        state.switchTo(other)
        try await render(host, "selection-restored")
        guard composer(in: host)?.selectedRange() == range else { throw Failure.typing }
    }

    private static func checkComposer(_ host: NSView, window: NSWindow, state: Workspace) async throws {
        guard let input = composer(in: host), input.isEditable, input.accessibilityLabel() == "Claude Code에 질문하기"
        else { throw Failure.typing }
        state.toggleEditing()
        try await render(host, "edit-composer")
        guard input.accessibilityLabel()?.contains("고칠지") == true else { throw Failure.typing }
        state.toggleEditing()
        state.text = ""
        await Task.yield()
        try await render(host, "empty-composer")
        let insertionPoint = input.convert(NSPoint(x: 12, y: 12), to: host.superview)
        guard host.hitTest(insertionPoint) === input, window.makeFirstResponder(input),
              window.firstResponder === input else { throw Failure.typing }
        input.insertText("한글 입력", replacementRange: NSRange(location: NSNotFound, length: 0))
        guard state.text == "한글 입력" else { throw Failure.typing }
        func enter(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
            else { throw Failure.typing }
            return event
        }
        input.keyDown(with: try enter(.shift))
        guard state.text == "한글 입력\n", !state.sending else { throw Failure.typing }
        input.insertText("두 번째 줄", replacementRange: NSRange(location: NSNotFound, length: 0))
        input.keyDown(with: try enter([]))
        for _ in 0..<100 where state.sending { try await Task.sleep(nanoseconds: 30_000_000) }
        guard !state.sending, state.active?.turns.first?.text == "한글 입력\n두 번째 줄",
              state.active?.turns.last?.role == .assistant, state.text.isEmpty else { throw Failure.typing }
    }

    private final class MockKeys: RouterKeyStore, @unchecked Sendable {
        private let lock = NSLock()
        private var saved: String?
        let openAI: Bool
        init(openAI: Bool = false) { self.openAI = openAI }
        func contains() -> Bool { lock.withLock { saved != nil } }
        func read() throws -> String {
            try lock.withLock {
                guard let saved else { throw RouterKeyError.missing }
                return saved
            }
        }
        func save(_ token: String) throws {
            let valid = try openAI ? OpenAIKey.validated(token) : RouterKey.validated(token)
            lock.withLock { saved = valid }
        }
        func delete() { lock.withLock { saved = nil } }
    }

    private final class MockPreferences: ChatPreferences {
        private var values: [String: String] = [:]
        func string(forKey key: String) -> String? { values[key] }
        func set(_ value: Any?, forKey key: String) { values[key] = value as? String }
    }

    private actor MockClient: Responding {
        private(set) var lastRequest: ClaudeRequest?

        func answer(_ request: ClaudeRequest) async throws -> String {
            lastRequest = request
            if request.text.hasPrefix("지연") { try await Task.sleep(nanoseconds: 350_000_000) }
            if request.text == "모의 오류" { throw DeckError.invalidOutput }
            _ = try request.payload()
            if request.provider != .console {
                guard let flag = request.arguments.firstIndex(of: "--model"), request.arguments[flag + 1] == request.model
                else { throw Failure.provider }
            }
            if let effort = request.reasoning, request.provider != .openAI {
                guard let flag = request.arguments.firstIndex(of: "--effort"), request.arguments[flag + 1] == effort.rawValue
                else { throw Failure.provider }
            }
            return request.provider.title + (request.resuming ? " 재개" : " 시작")
        }
    }

    private static func checkHistoryFailures(_ paths: DeckPaths) async throws {
        let prefs = MockPreferences(), client = MockClient()
        func workspace() -> Workspace {
            Workspace(paths: paths, preferences: prefs, keys: MockKeys(), openAIKeys: MockKeys(openAI: true),
                      responder: client, detectInstallation: { Installation(brew: nil, claude: URL(fileURLWithPath: "/Mock/claude")) })
        }
        let state = workspace(), fm = FileManager.default
        await state.load()
        let folder = try ProjectFolder(url: try paths.directory("Sample"))
        let file = paths.root.appendingPathComponent("conversations.json")
        state.start(folder)
        state.text = "지연 저장 테스트"
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        state.send()
        guard !state.sending, state.canSave, state.chats.isEmpty, state.active?.turns.isEmpty == true,
              state.text == "지연 저장 테스트", state.notice != nil, await client.lastRequest == nil
        else { throw Failure.conversation }
        try fm.removeItem(at: file)
        state.send()
        guard state.sendingHere, let id = state.active?.id else { throw Failure.conversation }
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        state.start()
        try await waitForReply(state)
        state.retryReplySave()
        guard !state.canSave, state.replySaveError != nil, state.active?.id != id,
              state.chats.first?.turns.last?.role == .assistant else { throw Failure.conversation }
        try fm.removeItem(at: file)
        state.retryReplySave()
        guard state.canSave, !state.sending, try History(paths: paths).load().first?.turns.count == 2
        else { throw Failure.conversation }
        let broken = Data("broken".utf8)
        try broken.write(to: file)
        prefs.set("openAI", forKey: "ClaudeDeck.selectedProvider")
        let protected = workspace()
        await protected.load()
        protected.start(folder)
        protected.retryReplySave()
        guard protected.provider == .openAI, protected.historyUnavailable, !protected.canSave,
              try Data(contentsOf: file) == broken else { throw Failure.conversation }
    }

    private static func checkOpenAI(_ paths: DeckPaths) async throws {
        let routerKeys = MockKeys(), openAIKeys = MockKeys(openAI: true)
        let client = MockClient()
        let prefs = MockPreferences()
        let installed = Installation(brew: URL(fileURLWithPath: "/opt/homebrew/bin/brew"),
                                     claude: URL(fileURLWithPath: "/Example/bin/mock-claude"))
        func workspace() -> Workspace {
            Workspace(paths: paths, preferences: prefs, keys: routerKeys, openAIKeys: openAIKeys,
                      responder: client, detectInstallation: { installed })
        }
        let state = workspace()
        await state.load()
        state.selectProvider(.openAI)
        guard state.selectedReasoning == .high, state.reasoningTitle(.high) == "High (Default)",
              state.reasoningTitle(.medium) == "Medium",
              state.saveOpenAIModel("gpt-6.1-terra"), state.selectReasoning(OpenAIReasoning.none),
              state.saveOpenAIModel("gpt-6.2-sol"), state.selectedReasoning == .high
        else { throw Failure.provider }
        let restoredDraft = workspace()
        await restoredDraft.load()
        guard restoredDraft.selectedReasoning == .high else { throw Failure.provider }
        prefs.set("medium", forKey: "ClaudeDeck.openAIReasoning")
        let customized = workspace()
        await customized.load()
        guard customized.selectedReasoning == .medium, customized.reasoningTitle(.high) == "High (Default)",
              customized.selectReasoning(nil), customized.selectedReasoning == .high
        else { throw Failure.provider }
        state.start(try ProjectFolder(url: try paths.directory("Sample")))
        guard let fresh = state.active, fresh.reasoning == nil,
              ClaudeRequest(chat: fresh, files: [], text: "새 대화").reasoning == .high
        else { throw Failure.provider }
        let openAIKey = ["sk", "proj", UUID().uuidString].joined(separator: "-")
        let routerKey = ["sk", "or", UUID().uuidString].joined(separator: "-")
        let wrongAccepted = await state.connectOpenAI(routerKey)
        let saved = await state.connectOpenAI(openAIKey)
        guard !wrongAccepted, saved, !state.ready, state.hasOpenAIKey, !state.liteLLMInstalled,
              !routerKeys.contains(), try openAIKeys.read() == openAIKey,
              !state.saveOpenAIModel(routerKey),
              state.saveOpenAIModel("gpt-6.3-astra"),
              !state.selectReasoning(OpenAIReasoning.none),
              state.selectReasoning(.max),
              state.selectedReasoning?.title == "Max"
        else { throw Failure.provider }
        let host = NSHostingView(rootView: SetupView(state: state))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.orderOut(nil) }
        try await render(host, "openai-first-run", minimum: (550, 355))
        // A disposable installation marker exercises readiness, not the user's installed gateway.
        let installedRoot = try paths.directory("LiteLLM-" + LiteLLMRuntime.version)
        let bin = installedRoot.appendingPathComponent("venv/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["python", "litellm"] {
            let file = bin.appendingPathComponent(name)
            try Data().write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        try Data().write(to: installedRoot.appendingPathComponent("ready"))
        await state.refresh()
        guard state.ready else { throw Failure.provider }
        state.text = "OpenAI 테스트"
        try await send(state)
        guard let savedChat = state.active, savedChat.provider == .openAI,
              savedChat.model == "gpt-6.3-astra", savedChat.reasoning == .max, savedChat.turns.last?.text == "OpenAI 시작"
        else { throw Failure.provider }
        let reopened = workspace()
        await reopened.load()
        guard reopened.ready, reopened.active?.id == savedChat.id,
              reopened.modelLabel == "gpt-6.3-astra", reopened.selectedReasoning == .max else { throw Failure.provider }
        reopened.text = "이어서"
        guard reopened.selectReasoning(.xhigh), reopened.selectedReasoning?.title == "XHigh",
              reopened.active?.id == savedChat.id, reopened.active?.turns.count == savedChat.turns.count,
              reopened.text == "이어서" else { throw Failure.provider }
        let composer = NSHostingView(rootView: DeckView(state: reopened))
        window.contentView = composer
        window.setContentSize(NSSize(width: 880, height: 590))
        window.appearance = NSAppearance(named: .darkAqua)
        let file = savedChat.project.url.appendingPathComponent("Sample.swift")
        try Data("let sample = 1".utf8).write(to: file)
        try reopened.attach([file])
        try checkLocalModel(reopened)
        reopened.setup = true
        guard reopened.saveOpenAIModel("gpt-6.1-terra"), reopened.setupMessage?.contains("Terra") == true,
              reopened.active?.id == savedChat.id,
              reopened.text == "이어서", reopened.files.first?.path == file.lastPathComponent,
              reopened.selectedReasoning == .xhigh, reopened.active?.turns.first?.model == savedChat.model
        else { throw Failure.provider }
        reopened.setup = false
        guard reopened.setupMessage == nil else { throw Failure.setup }
        try await render(composer, "openai-effort-composer")
        guard composer.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua else { throw Failure.rendering }
        window.appearance = NSAppearance(named: .aqua)
        try await send(reopened)
        guard let request = await client.lastRequest, request.provider == .openAI,
              request.id == savedChat.id, request.resuming, request.model == "gpt-6.1-terra",
              request.reasoning == .xhigh, request.files.count == 1,
              reopened.active?.id == savedChat.id,
              reopened.active?.turns.last?.text == "OpenAI 재개",
              let archived = try History(paths: paths).load().first(where: { $0.id == savedChat.id }),
              archived.reasoning == .xhigh, archived.turns.map(\.model) == [savedChat.model, savedChat.model, request.model, request.model]
        else { throw Failure.provider }
        guard reopened.selectReasoning(OpenAIReasoning.none), reopened.saveOpenAIModel("gpt-6-luna"),
              reopened.selectedReasoning == OpenAIReasoning.none, reopened.saveOpenAIModel("gpt-6.2-sol"),
              reopened.selectedReasoning == .high, !reopened.reasoningOptions.contains(.none),
              reopened.active?.id == savedChat.id
        else { throw Failure.provider }
        guard reopened.selectReasoning(nil), reopened.selectedReasoning == .high,
              reopened.reasoningTitle(.high) == "High (Default)",
              reopened.active?.id == savedChat.id,
              try History(paths: paths).load().first(where: { $0.id == savedChat.id })?.reasoning == nil,
              let resumedDefault = reopened.active,
              ClaudeRequest(chat: resumedDefault, files: [], text: "기본값").reasoning == .high
        else { throw Failure.provider }
        try await render(composer, "openai-default-composer")
        guard composer.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua else { throw Failure.rendering }
        try await checkProviderIsolation(reopened, client: client, workspace: workspace, host: composer,
                                         file: file, routerKey: routerKey, paths: paths)
        await reopened.deleteOpenAIKey()
        guard !reopened.ready, !openAIKeys.contains(), reopened.chats.contains(where: { $0.id == savedChat.id })
        else { throw Failure.provider }
    }

    private static func checkProviderIsolation(_ state: Workspace, client: MockClient,
                                               workspace: () -> Workspace, host: NSView,
                                               file: URL, routerKey: String, paths: DeckPaths) async throws {
        guard let original = state.active else { throw Failure.isolation }
        state.selectProvider(.openRouter)
        await state.connectRouter(routerKey)
        state.text = "OpenRouter 전용 질문"
        try state.attach([file])
        try await send(state)
        guard let router = state.active, router.provider == .openRouter, router.id != original.id,
              router.turns.first?.files == [file.lastPathComponent] else { throw Failure.isolation }
        try state.attach([file])
        state.text = "OpenRouter 미전송 초안"
        state.toggleEditing()
        let oldInput = state.composerText
        state.selectProvider(.openAI)
        guard state.sessionNotice != nil, state.text.isEmpty, state.files.isEmpty else { throw Failure.isolation }
        state.switchTo(router)
        oldInput.wrappedValue = "늦게 도착한 입력"
        guard state.provider == .openAI, state.ready, state.modelLabel == "gpt-6.2-sol",
              state.displayedChat?.id == router.id, state.displayedChat?.turns.last?.model == router.model,
              state.active?.turns.isEmpty == true, state.sessionNotice != nil,
              state.text.isEmpty, state.files.isEmpty, !state.editing, state.pendingEdit == nil
        else { throw Failure.isolation }
        state.text = "/model"
        state.send()
        guard state.modelInfo == "OpenAI 모델: gpt-6.2-sol", !state.sending,
              state.saveOpenAIModel("gpt-6-luna"), state.selectReasoning(OpenAIReasoning.none)
        else { throw Failure.isolation }
        let restored = workspace()
        await restored.load()
        guard restored.provider == .openAI, restored.modelLabel == "gpt-6-luna",
              restored.displayedChat?.id == router.id, restored.active?.id != router.id,
              restored.active?.turns.isEmpty == true, restored.sessionNotice != nil
        else { throw Failure.isolation }
        let question = "새 질문"
        state.text = question
        try await render(host, "openai-router-history")
        try await send(state)
        guard let sent = await client.lastRequest, sent.provider == .openAI, sent.model == "gpt-6-luna",
              sent.reasoning == OpenAIReasoning.none, !sent.resuming, !sent.proposesEdit,
              sent.id != router.id, sent.id != original.id, sent.files.isEmpty,
              sent.arguments.suffix(4) == ["--model", sent.model, "--session-id", sent.id.uuidString.lowercased()],
              !sent.arguments.contains("--resume"),
              !sent.arguments.joined().contains(router.id.uuidString.lowercased()),
              !sent.arguments.joined().contains(router.model),
              let input = try JSONSerialization.jsonObject(with: sent.payload()) as? [String: Any],
              input.count == 2, input["question"] as? String == question, (input["files"] as? [Any])?.isEmpty == true,
              state.displayedChat?.id == sent.id, state.sessionNotice == nil,
              state.active?.turns.map(\.text) == [question, "OpenAI 시작"]
        else { throw Failure.isolation }
        let history = try History(paths: paths).load()
        guard let old = history.first(where: { $0.id == router.id }), old.provider == .openRouter,
              old.model == router.model, old.turns.map(\.id) == router.turns.map(\.id),
              old.turns.allSatisfy({ $0.model == router.model }), history.count == 3
        else { throw Failure.isolation }
        guard let second = state.active else { throw Failure.conversation }
        state.text = "두 번째 초안"
        try state.attach([file])
        state.switchTo(original)
        state.text = "첫 번째 초안"
        state.switchTo(second)
        guard state.text == "두 번째 초안", state.files.count == 1, state.modelLabel == sent.model
        else { throw Failure.conversation }
        state.switchTo(original)
        guard state.text == "첫 번째 초안", state.files.isEmpty, state.modelLabel == original.model
        else { throw Failure.conversation }
        state.text = "지연 응답"
        state.send()
        state.switchTo(second)
        guard state.sendingID == original.id, !state.sendingHere else { throw Failure.conversation }
        try await waitForReply(state)
        guard state.active?.id == second.id, state.text == "두 번째 초안", state.files.count == 1,
              state.modelLabel == sent.model, state.selectedReasoning == OpenAIReasoning.none,
              state.active?.turns.count == second.turns.count,
              let updated = state.chats.first(where: { $0.id == original.id }),
              updated.turns.count == original.turns.count + 2, updated.turns.last?.model == original.model,
              updated.turns.last?.text == "OpenAI 재개"
        else { throw Failure.conversation }
        state.selectProvider(.openRouter)
        state.switchTo(router)
        guard state.text == "OpenRouter 미전송 초안", state.files.count == 1, state.editing,
              state.active?.id == router.id, state.sessionNotice == nil else { throw Failure.isolation }
        state.selectProvider(.openAI)
        guard let draft = state.active else { throw Failure.conversation }
        state.text = "프로젝트 초안"
        try state.attach([file])
        state.start()
        guard let next = state.active, next.id != draft.id, state.text.isEmpty, state.files.isEmpty,
              state.unsent.map(\.id) == [draft.id] else { throw Failure.conversation }
        state.start()
        guard state.active?.id == next.id else { throw Failure.conversation }
        state.text = "두 번째 프로젝트 초안"
        state.selectProvider(.openRouter)
        guard state.unsent.isEmpty, state.text.isEmpty, state.files.isEmpty else { throw Failure.isolation }
        state.selectProvider(.openAI)
        guard state.text.isEmpty, state.files.isEmpty, state.unsent.map(\.id) == [next.id, draft.id],
              state.sidebarTitle(next) != state.sidebarTitle(draft), state.deletionNotice(next).contains("복구")
        else { throw Failure.conversation }
        state.switchTo(draft)
        guard state.text == "프로젝트 초안", state.files.count == 1, state.deleteChat(next.id),
              state.unsent.isEmpty, state.active?.id == draft.id else { throw Failure.deletion }
        let blank = workspace()
        await blank.load()
        guard blank.active == nil else { throw Failure.conversation }
        blank.text = "폴더 선택 전 글"
        blank.selectProvider(.openRouter)
        guard blank.text.isEmpty, !blank.hasUnassignedDraft else { throw Failure.isolation }
        blank.selectProvider(.openAI)
        guard blank.text == "폴더 선택 전 글" else { throw Failure.conversation }
        blank.switchTo(original)
        guard blank.text.isEmpty, blank.hasUnassignedDraft else { throw Failure.isolation }
        blank.text = "기존 대화에만"
        blank.restoreUnassignedDraft()
        guard blank.text == "폴더 선택 전 글", blank.active == nil else { throw Failure.conversation }
        blank.start(original.project)
        guard blank.text == "폴더 선택 전 글", blank.active?.id != original.id,
              !blank.hasUnassignedDraft else { throw Failure.conversation }
        blank.switchTo(original)
        guard blank.text == "기존 대화에만" else { throw Failure.isolation }
    }

    private static func checkProviders(_ paths: DeckPaths) async throws {
        let keys = MockKeys()
        let preferences = MockPreferences()
        let install = Installation(brew: URL(fileURLWithPath: "/opt/homebrew/bin/brew"),
                                   claude: URL(fileURLWithPath: "/Example/bin/mock-claude"))
        func workspace() -> Workspace {
            Workspace(paths: paths, preferences: preferences, keys: keys, responder: MockClient(), detectInstallation: { install })
        }
        let state = workspace()
        await state.load()
        let project = try paths.directory("Sample")
        let file = project.appendingPathComponent("Sample.swift")
        try Data("let example = 1".utf8).write(to: file, options: .withoutOverwriting)
        state.start(try ProjectFolder(url: project))
        state.setup = false
        guard state.selectedReasoning == .high, state.reasoningTitle(.high) == "High (Default)" else { throw Failure.provider }
        state.text = "첫 질문"
        try await send(state)
        guard let first = state.active, first.turns.last?.text == "Claude Console 시작" else { throw Failure.provider }
        try state.attach([file])
        try checkLocalModel(state)
        state.text = "보내지 않을 내용"
        state.selectProvider(.openRouter)
        guard state.selectedReasoning == .high, state.reasoningTitle(.high) == "High (Default)",
              !state.ready, state.active?.id != first.id, state.active?.turns.isEmpty == true,
              state.files.isEmpty, state.text.isEmpty else { throw Failure.provider }
        state.text = "다른 공급자에 보낼 질문"
        state.send()
        state.preview(.console)
        guard state.setup, state.plan == nil, !state.sending, state.chats.count == 1 else { throw Failure.provider }

        let setup = NSHostingView(rootView: SetupView(state: state).preferredColorScheme(.light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: setup.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = setup
        defer { window.orderOut(nil) }
        try await render(setup, "router", minimum: (550, 350))
        await state.connectRouter("invalid")
        guard !state.ready, !keys.contains(), state.setupMessage != nil else { throw Failure.provider }
        let token = ["sk", "or", UUID().uuidString].joined(separator: "-")
        await state.connectRouter(token)
        guard state.ready, try keys.read() == token, state.chats.count == 1 else { throw Failure.provider }
        window.setContentSize(setup.fittingSize)
        try await render(setup, "connected", minimum: (550, 350))
        state.setup = false
        state.text = token
        state.send()
        guard !state.sending, state.chats.count == 1, state.notice != nil else { throw Failure.provider }
        guard state.selectReasoning(.xhigh), state.selectedReasoning == .xhigh else { throw Failure.provider }
        state.text = "두 번째 질문"
        try await send(state)
        guard let router = state.active, router.provider == .openRouter, router.turns.last?.text == "OpenRouter 시작"
        else { throw Failure.provider }
        state.text = "초안 유지"
        guard state.selectReasoning(nil), state.selectedReasoning == .high,
              state.reasoningTitle(.high) == "High (Default)",
              state.active?.id == router.id, state.text == "초안 유지",
              let defaultRouter = state.active,
              Array(ClaudeRequest(chat: defaultRouter, files: [], text: "기본값").arguments.suffix(4).prefix(2)) == ["--effort", "high"]
        else { throw Failure.provider }
        let restored = workspace()
        await restored.load()
        guard restored.provider == .openRouter, restored.active?.id == router.id, restored.selectedReasoning == .high else { throw Failure.provider }
        restored.switchTo(first)
        try restored.attach([file])
        try checkLocalModel(restored)
        restored.text = "초안"
        let oldInput = restored.composerText
        restored.switchTo(router)
        oldInput.wrappedValue = "이전 입력"
        guard restored.text.isEmpty else { throw Failure.conversation }
        restored.text = "지연 응답"
        restored.send()
        restored.switchTo(first)
        guard restored.sendingID == router.id, !restored.sendingHere, restored.text == "초안" else { throw Failure.provider }
        restored.text += " 유지"
        restored.send()
        restored.stop()
        try await waitForReply(restored)
        guard restored.displayedChat?.id == first.id, restored.displayedChat?.turns.count == first.turns.count,
              restored.provider == .openRouter, restored.active?.turns.isEmpty == true,
              restored.files.first?.path == file.lastPathComponent, restored.text == "초안 유지",
              restored.notice == nil, restored.pendingEdit == nil,
              restored.chats.first(where: { $0.id == router.id })?.turns.last?.text == "OpenRouter 재개"
        else { throw Failure.provider }
        restored.switchTo(router)
        try restored.attach([file])
        restored.toggleEditing()
        restored.text = "지연 취소\n"
        restored.send()
        restored.switchTo(first)
        restored.switchTo(router)
        guard restored.sendingHere else { throw Failure.provider }
        restored.stop()
        restored.switchTo(first)
        try await waitForReply(restored)
        guard restored.notice == nil, restored.text == "초안 유지", restored.files.count == 1,
              preferences.string(forKey: "ClaudeDeck.selectedConversation") == first.id.uuidString
        else { throw Failure.conversation }
        restored.switchTo(router)
        guard restored.active?.interrupted == true, restored.notice != nil, restored.editing,
              restored.text == "지연 취소\n", restored.files.first?.path == file.lastPathComponent
        else { throw Failure.provider }
        restored.text = "모의 오류"
        restored.send()
        restored.switchTo(first)
        try await waitForReply(restored)
        guard restored.notice == nil, restored.text == "초안 유지", restored.files.count == 1 else { throw Failure.conversation }
        restored.switchTo(router)
        guard restored.notice == DeckError.invalidOutput.localizedDescription,
              restored.text == "모의 오류", restored.editing, let retry = restored.files.first
        else { throw Failure.conversation }
        restored.remove(retry)
        restored.toggleEditing()
        restored.text = "두 번째 초안"
        restored.switchTo(first)
        guard restored.text == "초안 유지", restored.files.count == 1 else { throw Failure.conversation }
        restored.switchTo(router)
        guard restored.text == "두 번째 초안", restored.files.isEmpty else { throw Failure.conversation }
        restored.text = "이어서"
        try await send(restored)
        let resumedCount = restored.active?.turns.count
        guard restored.active?.turns.last?.text == "OpenRouter 재개" else { throw Failure.provider }
        let host = NSHostingView(rootView: DeckView(state: restored))
        window.contentView = host
        window.setContentSize(NSSize(width: 900, height: 610))
        try await render(host, "router-chat")
        let customModel = "nvidia/nemotron-3.5-super-vl:free"
        guard !restored.saveRouterModel(token), restored.active?.id == router.id,
              restored.saveRouterModel(" " + customModel + " "), restored.active?.model == customModel,
              restored.active?.id != router.id, restored.active?.turns.isEmpty == true,
              restored.files.isEmpty, restored.text.isEmpty else { throw Failure.provider }
        let emptyID = restored.active?.id
        let savedCount = restored.chats.count
        restored.text = "/model"
        restored.send()
        guard !restored.sending, restored.modelInfo == "OpenRouter 모델: " + customModel,
              restored.active?.id == emptyID, restored.active?.turns.isEmpty == true,
              restored.chats.count == savedCount else { throw Failure.provider }
        restored.text = "너 무슨 모델이야?"
        try await send(restored)
        guard restored.modelInfo == nil, restored.active?.turns.last?.text == "OpenRouter 시작",
              restored.active?.turns.first?.text == "너 무슨 모델이야?" else { throw Failure.provider }
        restored.text = "니 모델 알려줘"
        try await send(restored)
        guard restored.active?.turns.suffix(2).map(\.text) == ["니 모델 알려줘", "OpenRouter 재개"]
        else { throw Failure.provider }
        let customID = restored.active?.id
        restored.switchTo(router)
        guard restored.modelLabel == router.model, restored.routerModel.id == customModel else { throw Failure.provider }
        restored.text = "/model"
        restored.send()
        guard restored.modelInfo?.hasSuffix(router.model) == true, !restored.sending,
              restored.active?.turns.count == resumedCount
        else { throw Failure.provider }
        restored.start()
        guard restored.active?.model == customModel else { throw Failure.provider }
        let archived = try History(paths: paths).load()
        guard archived.first(where: { $0.id == customID })?.model == customModel else { throw Failure.provider }
        await restored.connectRouter(token + "2")
        guard try keys.read() == token + "2", restored.active?.id != router.id else { throw Failure.provider }
        let reopened = workspace()
        await reopened.load()
        guard reopened.active == nil, reopened.provider == .openRouter, reopened.chats.count == 3, reopened.routerModel.id == customModel
        else { throw Failure.provider }
        window.setContentSize(NSSize(width: 880, height: 590))
        guard restored.saveRouterModel("vendor/" + String(repeating: "m", count: 153)) else { throw Failure.provider }
        try await render(host, "long-model")
        guard let scroll = composer(in: host)?.enclosingScrollView else { throw Failure.rendering }
        let frame = scroll.convert(scroll.bounds, to: host)
        guard frame.minX >= 238, frame.maxX <= host.bounds.maxX, frame.width > 320 else { throw Failure.rendering }
        await restored.deleteRouterKey()
        guard !keys.contains(), !restored.ready, restored.provider == .openRouter else { throw Failure.provider }
        restored.switchTo(first)
        guard let attachment = restored.files.first, restored.text == "초안 유지" else { throw Failure.conversation }
        restored.remove(attachment)
        restored.selectProvider(.console)
        restored.switchTo(first)
        guard restored.selectedReasoning == .high, restored.selectReasoning(nil), restored.selectedReasoning == .high,
              restored.reasoningTitle(.high) == "High (Default)",
              let defaultConsole = restored.active,
              Array(ClaudeRequest(chat: defaultConsole, files: [], text: "기본값").arguments.suffix(4).prefix(2)) == ["--effort", "high"]
        else { throw Failure.provider }
        restored.text = "다시 Console에서"
        try await send(restored)
        guard restored.active?.id == first.id, restored.active?.turns.last?.text == "Claude Console 재개",
              restored.chats.count == 3 else { throw Failure.provider }
    }

    private static func checkLocalModel(_ state: Workspace) throws {
        let current = state.active
        let files = state.files
        let draft = state.text
        state.text = "  /MODEL  "
        state.send()
        guard !state.sending, state.active?.id == current?.id,
              state.active?.turns.count == current?.turns.count,
              state.modelInfo == state.provider.title + " 모델: " + state.modelLabel,
              !files.isEmpty, state.files.map(\.id) == files.map(\.id) else { throw Failure.isolation }
        state.text = draft
    }

    private static func checkSetup(_ paths: DeckPaths) async throws {
        let state = Workspace(paths: paths, detectInstallation: { Installation(brew: nil, claude: nil) })
        await state.load()
        guard state.setup, !state.ready, state.plan == nil else { throw Failure.setup }
        let host = NSHostingView(rootView: SetupView(state: state).preferredColorScheme(.light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.orderOut(nil) }
        try await render(host, "setup", minimum: (550, 300))
        state.preview(.homebrew)
        guard state.plan?.step == .homebrew else { throw Failure.setup }
        window.setContentSize(host.fittingSize)
        try await render(host, "preview", minimum: (550, 300))
        state.plan = nil
        guard !FileManager.default.fileExists(atPath: paths.root.appendingPathComponent("Setup").path)
        else { throw Failure.setup }
    }

    private static func waitForReply(_ state: Workspace) async throws {
        for _ in 0..<100 where state.sending { try await Task.sleep(nanoseconds: 30_000_000) }
        guard !state.sending else { throw Failure.conversation }
    }

    private static func send(_ state: Workspace) async throws {
        state.send()
        guard state.sendingHere else { throw Failure.conversation }
        try await waitForReply(state)
        guard !state.sending, state.notice == nil, state.active?.turns.last?.role == .assistant
        else { throw Failure.conversation }
    }

    private static func render(_ host: NSView, _ label: String, minimum: (Int, Int) = (880, 590)) async throws {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Failure.rendering }
        host.cacheDisplay(in: host.bounds, to: image)
        guard image.pixelsWide >= minimum.0, image.pixelsHigh >= minimum.1 else { throw Failure.rendering }
        if CommandLine.arguments.contains("--save-demo-images") {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ClaudeDeck-\(label)-\(UUID()).png")
            try image.representation(using: .png, properties: [:])?.write(to: url, options: .withoutOverwriting)
            print(url.path)
        }
    }
}
