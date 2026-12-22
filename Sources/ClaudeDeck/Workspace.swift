import AppKit
import SwiftUI
import DeckCore

protocol ChatPreferences: AnyObject {
    func string(forKey key: String) -> String?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: ChatPreferences {}

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var chats: [Conversation] = []
    @Published private var parked: [Conversation] = []
    var unsent: [Conversation] {
        parked.filter { $0.provider == provider && drafts[$0.id]?.preview == nil }
    }
    private var draftNumber = 0
    func sidebarTitle(_ chat: Conversation) -> String {
        guard chat.turns.isEmpty, let number = drafts[chat.id]?.number else { return chat.title }
        return "작성 중인 초안 \(number)"
    }

    func hasPendingEdit(for chat: Conversation) -> Bool {
        chat.provider == provider && drafts[chat.id]?.pendingEdit != nil
    }

    func deletionNotice(_ chat: Conversation) -> String {
        if chat.turns.isEmpty { return "‘\(sidebarTitle(chat))’의 입력 내용과 첨부 선택을 지웁니다. 복구할 수 없어요." }
        let hasDraft = drafts.contains { id, value in
            (id == chat.id || value.preview?.id == chat.id) &&
                (!value.text.isEmpty || !value.files.isEmpty || value.pendingEdit != nil)
        }
        return "‘\(chat.title)’의 앱 기록을 삭제합니다. CLI 자체 기록은 그대로 남습니다."
            + (hasDraft ? " 연결된 초안과 첨부 선택, 미승인 수정안도 지워집니다." : "")
    }
    // Only active can be submitted. History from another provider is for display only.
    @Published private(set) var active: Conversation?
    var displayedChat: Conversation? { draft.preview ?? active }
    var sessionNotice: String? {
        guard let previous = draft.preview?.provider ?? draft.previousProvider else { return nil }
        return "\(provider.title)에서 새 세션을 시작합니다. \(previous.title)의 대화와 첨부는 전송하지 않습니다."
    }
    @Published private(set) var installation: Installation?
    private struct Draft {
        let cursor = ChatInput.Cursor()
        var number: Int?
        var preview: Conversation?
        var previousProvider: ChatProvider?
        var files: [Attachment] = []
        var editing: Bool = false
        var notice: String?
        var modelInfo: String?
        var text: String = ""
        var pendingEdit: EditProposal?
    }

    // Drafts and unapproved edits live only in memory, keyed by their session.
    @Published private var drafts: [UUID?: Draft] = [:]
    @Published private var unassigned: [ChatProvider: Draft] = [:]
    var hasUnassignedDraft: Bool { unassigned[provider] != nil }
    private var draft: Draft {
        get { drafts[active?.id] ?? Draft() }
        set { drafts[active?.id] = newValue }
    }
    private(set) var files: [Attachment] {
        get { draft.files }
        set { draft.files = newValue }
    }
    private(set) var editing: Bool {
        get { draft.editing }
        set { draft.editing = newValue }
    }
    var notice: String? {
        get { draft.notice }
        set { draft.notice = newValue }
    }
    private(set) var modelInfo: String? {
        get { draft.modelInfo }
        set { draft.modelInfo = newValue }
    }
    var text: String {
        get { draft.text }
        set { draft.text = newValue }
    }
    var composerCursor: ChatInput.Cursor { draft.cursor }
    var composerText: Binding<String> {
        let id = active?.id
        let source = provider
        return Binding(get: { self.drafts[id]?.text ?? "" }, set: { value in
            if self.active?.id == id && self.provider == source && !self.sendingHere { self.text = value }
        })
    }
    var pendingEdit: EditProposal? {
        get { draft.pendingEdit }
        set { draft.pendingEdit = newValue }
    }

    @Published private(set) var sendingID: UUID?
    var sending: Bool { sendingID != nil }
    var sendingHere: Bool { sending && sendingID == active?.id }
    var runningChat: Conversation? {
        guard let sendingID else { return nil }
        return chats.first { $0.id == sendingID }
    }

    @Published private(set) var checking = false
    @Published private(set) var historyUnavailable = false
    @Published private(set) var replySaveError: String?
    var canSave: Bool { !historyUnavailable && replySaveError == nil }
    @Published private(set) var provider: ChatProvider = .console
    @Published private(set) var hasRouterKey = false
    @Published private(set) var hasOpenAIKey = false
    @Published private(set) var liteLLMInstalled = false
    @Published private(set) var openAIModel = ChatProvider.openAI.model
    @Published private(set) var openAIReasoning: OpenAIReasoning?
    @Published private(set) var routerModel = RouterModel.defaultModel
    @Published var setup = false {
        didSet {
            if !setup {
                setupMessage = nil
                plan = nil
            }
        }
    }
    @Published var plan: SetupPlan?
    @Published var setupMessage: String?
    let demo: Bool
    let paths: DeckPaths
    private let client: any Responding
    private let archive: History
    private let detectInstallation: @Sendable () -> Installation
    private let keys: any RouterKeyStore
    private let openAIKeys: any RouterKeyStore
    private let preferences: (any ChatPreferences)?
    private static let providerPreference = "ClaudeDeck.selectedProvider"
    private static let routerModelPreference = "ClaudeDeck.openRouterModel"
    private static let openAIModelPreference = "ClaudeDeck.openAIModel"
    private static let openAIReasoningPreference = "ClaudeDeck.openAIReasoning"
    private static let chatPreference = "ClaudeDeck.selectedConversation"
    private var task: Task<Void, Never>?
    private var loaded = false

    init(paths: DeckPaths, demo: Bool = false, preferences: (any ChatPreferences)? = nil,
         keys: any RouterKeyStore = KeychainRouterKeyStore(),
         openAIKeys: any RouterKeyStore = KeychainRouterKeyStore(openAI: true),
         responder: (any Responding)? = nil,
         detectInstallation: @escaping @Sendable () -> Installation = { Installation.inspect() }) {
        self.paths = paths
        self.demo = demo
        self.detectInstallation = detectInstallation
        self.keys = keys
        self.openAIKeys = openAIKeys
        self.preferences = demo ? nil : preferences
        self.archive = History(paths: paths)
        if demo { self.client = ExampleClient() }
        else { self.client = responder ?? ClaudeClient(paths: paths, keyStore: keys, openAIStore: openAIKeys) }
    }

    var cliReady: Bool { (try? installation?.executable()) != nil }
    var ready: Bool {
        demo || (cliReady && (provider == .console || (provider == .openRouter && hasRouterKey)
                              || (provider == .openAI && hasOpenAIKey && liteLLMInstalled)))
    }

    var openAIInstallAvailable: Bool { cliReady && (installation?.brew != nil || LiteLLMRuntime(paths: paths).hasLocalPython) }

    var modelLabel: String {
        provider == .console ? "CLI 기본 모델" : (active?.model ?? defaultModel)
    }

    private var defaultModel: String {
        switch provider {
        case .console: return provider.model
        case .openRouter: return routerModel.id
        case .openAI: return openAIModel
        }
    }

    @discardableResult
    func saveOpenAIModel(_ id: String) -> Bool {
        guard !demo, !sending, !checking, canSave, provider == .openAI, let model = OpenAIModel.preset(id)
        else { return false }
        if var chat = active, chat.model != id {
            guard chat.setOpenAIModel(id), saveChanges(chat) else { return false }
        }
        openAIModel = id
        if let openAIReasoning, !model.efforts.contains(openAIReasoning) { setDefaultOpenAIReasoning(nil) }
        preferences?.set(id, forKey: Self.openAIModelPreference)
        modelInfo = nil
        if setup { setupMessage = "다음 질문부터 \(model.title)로 요청해요." }
        return true
    }

    var reasoningOptions: [OpenAIReasoning] {
        guard !demo else { return [] }
        return provider.reasoningOptions(for: active?.model ?? defaultModel)
    }

    var defaultReasoning: OpenAIReasoning? { provider.defaultReasoning(for: active?.model ?? defaultModel) }

    var selectedReasoning: OpenAIReasoning? {
        if let active { return active.reasoning ?? defaultReasoning }
        return draftReasoning ?? defaultReasoning
    }

    func reasoningTitle(_ effort: OpenAIReasoning) -> String {
        effort.title + (effort == defaultReasoning ? " (Default)" : "")
    }

    private var providerDefaults: [ChatProvider: OpenAIReasoning] = [:]
    private var draftReasoning: OpenAIReasoning? {
        provider == .openAI ? openAIReasoning : providerDefaults[provider]
    }

    private func setDefaultOpenAIReasoning(_ value: OpenAIReasoning?) {
        openAIReasoning = value
        preferences?.set(value?.rawValue ?? "default", forKey: Self.openAIReasoningPreference)
    }

    @discardableResult
    func selectReasoning(_ value: OpenAIReasoning?) -> Bool {
        let options = reasoningOptions
        guard !sending, !checking, task == nil, canSave, !options.isEmpty, value.map({ options.contains($0) }) ?? true
        else { return false }
        guard var chat = active else {
            if provider == .openAI { setDefaultOpenAIReasoning(value) }
            else { providerDefaults[provider] = value; objectWillChange.send() }
            return true
        }
        guard chat.reasoning != value else { return true }
        guard chat.setReasoning(value) else { return false }
        return saveChanges(chat)
    }

    private func saveChanges(_ chat: Conversation, appliedEdit: Bool = false) -> Bool {
        if let index = chats.firstIndex(where: { $0.id == chat.id }) {
            var updated = chats
            updated[index] = chat
            do { try archive.save(updated); replySaveError = nil }
            catch {
                guard appliedEdit else {
                    if setup { setupMessage = DeckError.archive.localizedDescription }
                    else { notice = DeckError.archive.localizedDescription }
                    return false
                }
                replySaveError = "파일은 수정했지만 적용 결과를 대화 기록에 저장하지 못했어요."
            }
            chats = updated
        }
        active = chat // Keep the exact session UUID, current draft and selected attachments.
        return true
    }

    @discardableResult
    func saveRouterModel(_ value: String) -> Bool {
        guard !demo, !sending, !checking, provider == .openRouter else { return false }
        guard let model = RouterModel(value.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            setupMessage = "OpenRouter에 표시된 제공자/모델 ID를 입력해 주세요."
            return false
        }
        let startsNewChat = active.map { $0.model != model.id } ?? false
        routerModel = model
        modelInfo = nil
        preferences?.set(model.id, forKey: Self.routerModelPreference)
        if startsNewChat { resetDraft(keepUnsent: true) }
        setupMessage = startsNewChat ? "모델을 저장하고 새 대화를 열었어요. 이전 대화는 원래 모델로 유지됩니다." : "새 대화에 사용할 모델을 저장했어요."
        return true
    }

    func load() async {
        guard !loaded else { return }
        loaded = true
        if let id = preferences?.string(forKey: Self.openAIModelPreference), let model = OpenAIModel.preset(id) {
            openAIModel = id
            if let raw = preferences?.string(forKey: Self.openAIReasoningPreference) {
                if raw == "default" { openAIReasoning = nil }
                else if let effort = OpenAIReasoning(rawValue: raw), model.efforts.contains(effort) { openAIReasoning = effort }
            }
        }
        routerModel = preferences?.string(forKey: Self.routerModelPreference).flatMap(RouterModel.init) ?? .defaultModel
        let preferred = preferences?.string(forKey: Self.providerPreference).flatMap(ChatProvider.init(rawValue:))
        do {
            chats = try archive.load()
            provider = preferred ?? chats.first?.provider ?? .console
            if let selection = preferences?.string(forKey: Self.chatPreference) {
                if let chat = chats.first(where: { $0.id.uuidString == selection }) { openChat(chat) }
            } else {
                active = chats.first?.provider == provider ? chats.first : nil
            }
            if demo && active == nil { try prepareExample() }
        } catch {
            provider = preferred ?? .console
            historyUnavailable = true
        }
        await refresh()
        if !demo && !ready { setup = true }
    }

    func refresh() async {
        guard !demo, !checking else { return }
        checking = true
        installation = await Task.detached(priority: .userInitiated, operation: detectInstallation).value
        refreshProviderStatus()
        checking = false
    }

    private func refreshProviderStatus() {
        guard !demo else { return }
        switch provider {
        case .console: break
        case .openRouter:
            do { hasRouterKey = try keys.contains() }
            catch { hasRouterKey = false; setupMessage = RouterKeyError.unavailable.localizedDescription }
        case .openAI:
            liteLLMInstalled = LiteLLMRuntime(paths: paths).installed
            do { hasOpenAIKey = try openAIKeys.contains() }
            catch { hasOpenAIKey = false; setupMessage = RouterKeyError.unavailable.localizedDescription }
        }
    }

    func installLiteLLM() async {
        guard !demo, !sending, !checking, provider == .openAI, let installation else { return }
        checking = true
        setupMessage = "LiteLLM을 이 앱 전용 폴더에 설치하고 있어요. 잠시 걸릴 수 있습니다."
        defer { refreshProviderStatus(); checking = false }
        do {
            try await LiteLLMRuntime(paths: paths).install(using: installation)
            setupMessage = "LiteLLM 설치를 완료했어요."
        } catch let error as DeckError {
            setupMessage = error.localizedDescription
        } catch {
            setupMessage = DeckError.liteLLMInstall.localizedDescription
        }
    }

    func connectOpenAI(_ value: String) async -> Bool {
        guard !demo, !sending, !checking, provider == .openAI, !value.isEmpty else { return false }
        do {
            let token = try OpenAIKey.validated(value)
            try openAIKeys.save(token)
            if hasOpenAIKey || active?.turns.isEmpty == false { resetDraft() }
            hasOpenAIKey = true
            setupMessage = liteLLMInstalled ? "OpenAI 키를 저장했어요. 첫 전송에서 연결을 확인합니다."
                : "OpenAI 키를 저장했어요. LiteLLM을 한 번 설치해 주세요."
            return true
        } catch {
            setupMessage = (error as? RouterKeyError ?? .unavailable).localizedDescription
            return false
        }
    }

    func deleteOpenAIKey() async {
        guard !demo, !sending, !checking, provider == .openAI else { return }
        do {
            try openAIKeys.delete()
            hasOpenAIKey = false
            resetDraft()
            setupMessage = "이 앱의 OpenAI 키를 삭제했어요."
        } catch { setupMessage = RouterKeyError.unavailable.localizedDescription }
    }

    func selectProvider(_ value: ChatProvider) {
        guard !demo, !sending, !checking, provider != value else { return }
        plan = nil
        setupMessage = nil
        let previous = provider
        parkDraft()
        provider = value
        preferences?.set(value.rawValue, forKey: Self.providerPreference)
        active = active.map { newSession($0.project) }
        if active == nil { drafts[nil] = unassigned.removeValue(forKey: value) }
        draft.previousProvider = previous
        rememberSelection()
        refreshProviderStatus()
    }

    private func newSession(_ project: ProjectFolder) -> Conversation {
        Conversation(project: project, provider: provider, routerModel: routerModel,
                     openAIModel: openAIModel, reasoning: draftReasoning)
    }

    private func resetDraft(keepUnsent: Bool = false) {
        if keepUnsent { parkDraft() }
        else if active?.turns.isEmpty != false { drafts[active?.id] = nil }
        active = active.map { newSession($0.project) }
        rememberSelection()
    }

    private func rememberSelection() {
        // An unsent chat is not in History. Keep it unselected after restarting instead of
        // silently reopening the previous session with a replacement credential.
        preferences?.set(displayedChat?.id.uuidString ?? "new", forKey: Self.chatPreference)
    }

    // A connection here is local. Authentication happens only on an explicit Send.
    func connectRouter(_ value: String) async {
        guard !demo, !sending, !checking, provider == .openRouter else { return }
        checking = true
        defer { checking = false }
        do {
            let token = try RouterKey.validated(value)
            try await Task.detached { [keys] in try keys.save(token) }.value
            if hasRouterKey || active?.turns.isEmpty == false { resetDraft() }
            hasRouterKey = true
            setupMessage = "키체인에 저장했어요. 실제 인증은 질문을 보낼 때 진행됩니다."
        } catch {
            setupMessage = (error as? RouterKeyError ?? .unavailable).localizedDescription
        }
    }

    func deleteRouterKey() async {
        guard !demo, !sending, !checking, provider == .openRouter else { return }
        checking = true
        defer { checking = false }
        do {
            try await Task.detached { [keys] in try keys.delete() }.value
            hasRouterKey = false
            resetDraft()
            setupMessage = "이 Mac의 ClaudeDeck 키체인 항목을 삭제했어요."
        } catch { setupMessage = RouterKeyError.unavailable.localizedDescription }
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
        guard !checking else { return }
        guard let project = project ?? active?.project else { chooseProject(); return }
        let model = defaultModel
        if draft.preview == nil && active?.turns.isEmpty == true && active?.project == project &&
            active?.model == model && text.isEmpty && files.isEmpty && !editing { return }
        let session = newSession(project)
        if active == nil {
            // Only assigning a project explicitly may take the unassigned input into a session.
            drafts[session.id] = drafts.removeValue(forKey: nil)
            active = session
            rememberSelection()
        } else {
            switchTo(session)
        }
    }

    func restoreUnassignedDraft() {
        guard !checking, active != nil, let saved = unassigned.removeValue(forKey: provider) else { return }
        parkDraft()
        active = nil
        drafts[nil] = saved
        rememberSelection()
    }

    func switchTo(_ selection: Conversation) {
        guard !checking, displayedChat?.id != selection.id else { return }
        let chat = chats.first { $0.id == selection.id } ?? selection
        guard chat.provider == provider || (!demo && !chat.turns.isEmpty) else { return }
        parkDraft()
        openChat(chat)
        rememberSelection()
    }

    private func parkDraft() {
        guard let active else {
            if let saved = drafts.removeValue(forKey: nil), !saved.text.isEmpty {
                unassigned[provider] = saved
            }
            return
        }
        guard active.turns.isEmpty else { return }
        if !text.isEmpty || !files.isEmpty || editing || active.reasoning != draftReasoning {
            if draft.number == nil {
                draftNumber += 1
                draft.number = draftNumber
            }
            parked.insert(active, at: 0)
        } else {
            drafts[active.id] = nil
        }
    }

    private func openChat(_ chat: Conversation) {
        if let index = parked.firstIndex(where: {
            $0.provider == provider && ($0.id == chat.id || drafts[$0.id]?.preview?.id == chat.id)
        }) {
            active = parked.remove(at: index)
        } else if chat.provider == provider {
            active = chat
        } else {
            active = newSession(chat.project)
            draft.preview = chat
        }
    }

    var canDeleteChat: Bool { canSave && !sending && !checking && task == nil }

    @discardableResult
    func deleteChat(_ id: UUID) -> Bool {
        guard canDeleteChat else { return false }
        if let index = parked.firstIndex(where: { $0.id == id }) {
            parked.remove(at: index)
            drafts[id] = nil
            return true
        }
        guard chats.contains(where: { $0.id == id }) else { return false }
        let remaining = chats.filter { $0.id != id }
        do { try archive.save(remaining) }
        catch {
            notice = "대화를 삭제하지 못했어요. 최근 대화는 그대로 유지했어요."
            return false
        }
        let deletingSelection = displayedChat?.id == id
        parked.removeAll { drafts[$0.id]?.preview?.id == id }
        drafts = drafts.filter { $0.key != id && $0.value.preview?.id != id }
        chats = remaining
        if deletingSelection { resetDraft() }
        return true
    }

    func chooseFiles() {
        guard !sendingHere, let project = active?.project else { return }
        do {
            if demo {
                try attach([project.url.appendingPathComponent("Greeting.swift")])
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
                try attach(panel.urls)
            }
            notice = nil
        } catch { notice = error.localizedDescription }
    }

    func attach(_ urls: [URL]) throws {
        guard !sendingHere, let project = active?.project else { throw DeckError.invalidInput }
        files = try project.select(urls)
    }

    func remove(_ attachment: Attachment) {
        if !sendingHere { files.removeAll { $0.id == attachment.id } }
    }

    func toggleEditing() {
        guard !sendingHere, !checking, pendingEdit == nil else { return }
        editing.toggle()
        notice = nil
    }

    func applyEdit(_ proposal: EditProposal) {
        guard !sendingHere, !checking, pendingEdit?.id == proposal.id,
              var chat = active, chat.id == proposal.sessionID else { return }
        do {
            try chat.applyEdit(proposal)
            pendingEdit = nil
            _ = saveChanges(chat, appliedEdit: true)
            notice = nil
            // Reload the applied file so a follow-up edit uses the current snapshot.
            files = (try? chat.project.select([chat.project.url.appendingPathComponent(proposal.original.path)])) ?? []
        } catch {
            pendingEdit = nil
            notice = error.localizedDescription
        }
    }

    var canAnswerModelLocally: Bool {
        !demo && text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "/model"
    }

    var editFileNotice: String? {
        guard editing, !sendingHere, !canAnswerModelLocally, files.count != 1 else { return nil }
        return files.isEmpty ? "수정할 파일 한 개를 첨부해 주세요." : "파일 \(files.count)개가 선택됐어요. 수정할 파일 한 개만 남겨 주세요."
    }

    func send() {
        guard !sending, !checking, task == nil, pendingEdit == nil else { return }
        let originalText = text
        let input = originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        if canAnswerModelLocally {
            // A settings lookup must never send the selected files or start a CLI session.
            modelInfo = provider.title + " 모델: " + modelLabel
            text = ""
            return
        }
        guard canSave, let chat = active, chat.provider == provider, editFileNotice == nil else { return }
        refreshProviderStatus()
        guard ready else { setup = true; return }
        let request = ClaudeRequest(chat: chat, files: files, text: input, proposesEdit: editing)
        do { _ = try request.payload() }
        catch { notice = error.localizedDescription; return }
        var pending = chat
        pending.record(Turn(.user, text: input, files: files.map(\.path)))
        // Journal the exact UUID first. A crash or cancellation must never resume another conversation.
        guard persist(pending, beforeSend: true) else { return }
        if draft.preview != nil {
            draft.preview = nil
            rememberSelection()
        }
        draft.previousProvider = nil
        files = []
        text = ""
        notice = nil
        modelInfo = nil
        sendingID = request.id
        task = Task {
            defer { sendingID = nil; task = nil }
            do {
                let result = try await client.answer(request)
                try Task.checkCancellation()
                if request.proposesEdit {
                    do {
                        let change = try EditProposal(result: result, request: request)
                        pending.record(Turn(proposal: change))
                        persist(pending)
                        drafts[request.id, default: Draft()].pendingEdit = change
                    } catch {
                        pending.record(Turn(.assistant, text: "적용할 수 있는 수정안을 받지 못했어요. 원본은 변경하지 않았습니다."))
                        persist(pending)
                        drafts[request.id, default: Draft()].notice = error.localizedDescription
                    }
                    drafts[request.id, default: Draft()].files = request.files
                } else {
                    pending.record(Turn(.assistant, text: result))
                    persist(pending)
                }
            } catch {
                // The user may be composing in a different chat. Never restore into the visible draft.
                var failed = drafts[request.id] ?? Draft()
                failed.text = originalText
                failed.files = request.files
                if Task.isCancelled || error is CancellationError {
                    failed.notice = "요청을 중지했어요. CLI에서 처리한 내용은 세션에 남을 수 있어요."
                } else if let error = error as? RouterKeyError {
                    if request.provider == .openAI { hasOpenAIKey = false } else { hasRouterKey = false }
                    failed.notice = error.localizedDescription
                    if sendingHere {
                        setupMessage = failed.notice
                        setup = true
                    }
                } else {
                    failed.notice = error is DeckError || error is ProcessFailure
                        ? error.localizedDescription : "요청을 완료하지 못했어요. CLI 설치와 첨부 파일을 확인해 주세요."
                }
                drafts[request.id] = failed
            }
        }
    }

    func stop() { if sendingHere { task?.cancel() } }
    func cancelOnClose() { task?.cancel() }

    @discardableResult
    private func persist(_ chat: Conversation, beforeSend: Bool = false) -> Bool {
        let updated = [chat] + chats.filter { $0.id != chat.id }
        do { try archive.save(updated) }
        catch {
            if beforeSend {
                notice = "기록을 저장할 수 없어 질문을 보내지 않았어요. 저장 공간과 권한을 확인한 뒤 다시 보내세요."
                return false
            }
            // A reply already arrived. Keep it available for a local save without resending.
            replySaveError = "답변을 저장하지 못했어요. 앱을 닫으면 답변이 사라집니다."
        }
        chats = updated
        if active?.id == chat.id { active = chat }
        return canSave
    }

    func retryReplySave() {
        guard replySaveError != nil, !historyUnavailable else { return }
        do { try archive.save(chats); replySaveError = nil }
        catch { replySaveError = "기록을 다시 저장하지 못했어요. 저장 공간과 권한을 확인해 주세요." }
    }

    func preview(_ step: SetupStep) {
        guard !demo, !sending, !checking, let installation, step != .console || provider == .console else { return }
        do { plan = try SetupPlan(step, installed: installation, paths: paths); setupMessage = nil }
        catch { setupMessage = error.localizedDescription }
    }

    func approve(_ shown: SetupPlan) async {
        guard !demo, !sending, !checking, plan?.id == shown.id,
              shown.step != .console || provider == .console else { return }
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
        if request.proposesEdit {
            return String(decoding: try JSONEncoder().encode([
                "summary": "인사말을 한국어로 바꿉니다.",
                "replacement": request.files[0].text.replacingOccurrences(of: "Hello", with: "안녕하세요")
            ]), as: UTF8.self)
        }
        let text = request.resuming ? "같은 예제 세션에서 이어서 답변했어요."
            : "greet 함수는 이름 앞에 Hello와 쉼표를 붙여요. 예를 들어 greet(\"Mina\")는 \"Hello, Mina\"를 반환합니다."
        let data = try JSONSerialization.data(withJSONObject: [
            "type": "result", "subtype": "success", "is_error": false, "result": text, "session_id": request.id.uuidString
        ])
        return try request.response(data)
    }
}
