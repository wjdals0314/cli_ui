import SwiftUI
import DeckCore

enum Palette {
    private static func adaptive(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static let sidebar = Color(red: 0.11, green: 0.115, blue: 0.13)
    static let orange = Color(red: 1, green: 0.65, blue: 0.43)
    static let onOrange = Color(red: 0.16, green: 0.155, blue: 0.15)
    static let ink = Color(nsColor: .labelColor)
    static let canvas = adaptive(.init(srgbRed: 0.978, green: 0.974, blue: 0.96, alpha: 1),
                                 .init(srgbRed: 0.14, green: 0.145, blue: 0.16, alpha: 1))
    static let surface = adaptive(.white, .init(srgbRed: 0.19, green: 0.195, blue: 0.21, alpha: 1))
    static let rust = adaptive(.init(srgbRed: 0.65, green: 0.26, blue: 0.11, alpha: 1),
                               .init(srgbRed: 1, green: 0.68, blue: 0.48, alpha: 1))
    static let success = adaptive(.init(srgbRed: 0.08, green: 0.45, blue: 0.22, alpha: 1), .systemGreen)
    static let quiet = adaptive(.init(white: 0.38, alpha: 1), .init(white: 0.76, alpha: 1))
    static let border = Color(nsColor: .separatorColor)
}

struct DeckView: View {
    @ObservedObject var state: Workspace
    @ViewState private var focusRequest = 0
    @ViewState private var pendingDeletion: Conversation? = nil

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 238)
            VStack(spacing: 0) {
                header
                Divider()
                if state.displayedChat?.turns.isEmpty != false {
                    welcome.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    messages
                }
                composer.frame(maxWidth: 760).padding(.horizontal, 26).padding(.bottom, 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Palette.ink).background(Palette.canvas)
        }
        .frame(minWidth: 880, minHeight: 590)
        .tint(Palette.rust)
        .sheet(isPresented: $state.setup, onDismiss: { focusRequest += 1 }) { SetupView(state: state) }
        .sheet(item: $state.pendingEdit, onDismiss: { focusRequest += 1 }) { proposal in
            EditReview(proposal: proposal, cancel: { state.pendingEdit = nil },
                       apply: { state.applyEdit(proposal) })
        }
        .alert("최근 대화에서 삭제할까요?", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { chat in
            Button("취소", role: .cancel) {}
            Button("삭제", role: .destructive) { state.deleteChat(chat.id) }
        } message: { chat in
            Text(verbatim: state.deletionNotice(chat))
        }
        .onChange(of: state.active?.id) {
            if !state.setup { focusRequest += 1 }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "terminal.fill").font(.title).foregroundStyle(Palette.orange)
                Text("ClaudeDeck").font(.system(size: 18, weight: .semibold, design: .rounded))
            }.padding(.leading, 4).padding(.bottom, 10)
            Button {
                state.start()
                focusRequest += 1
            } label: {
                HStack {
                    Image(systemName: "plus")
                    Text("새 대화").fontWeight(.semibold)
                    Spacer()
                    Text("⌘ N").font(.caption.monospaced())
                }
                .padding(.horizontal, 13).frame(height: 40).foregroundStyle(Palette.onOrange)
                .background(Palette.orange, in: RoundedRectangle(cornerRadius: 10))
            }.disabled(state.checking).keyboardShortcut("n", modifiers: .command)
                .accessibilityLabel("새 대화")
            Text("프로젝트").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.67))
            Button { state.chooseProject() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder").foregroundStyle(Palette.orange)
                    Text(state.active?.project.url.lastPathComponent ?? "폴더 선택").lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .padding(.horizontal, 13).frame(height: 42)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            }
            .disabled(state.sending || state.demo).help(state.active?.project.url.path ?? "폴더 선택")
            .accessibilityLabel("프로젝트 폴더 선택")
            .accessibilityValue(state.active?.project.url.lastPathComponent ?? "선택 안 함")
            Text("최근 대화").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.67))
            ScrollView {
                LazyVStack(spacing: 5) {
                    if state.hasUnassignedDraft {
                        Button { state.restoreUnassignedDraft() } label: {
                            Label("프로젝트 미지정 초안", systemImage: "square.and.pencil")
                                .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }.disabled(state.checking)
                    }
                    if state.chats.isEmpty && state.unsent.isEmpty && !state.hasUnassignedDraft {
                        Text("첫 질문을 보내면 여기에 저장돼요.")
                            .font(.caption).foregroundStyle(.white.opacity(0.57))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(state.unsent + state.chats) { chat in
                        HStack(spacing: 0) {
                            Button { state.switchTo(chat) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(verbatim: state.sidebarTitle(chat)).lineLimit(1).font(.body.weight(.medium))
                                    if chat.id == state.sendingID {
                                        Label("응답 중", systemImage: "ellipsis.circle").font(.caption).foregroundStyle(Palette.orange)
                                    } else if state.hasPendingEdit(for: chat) {
                                        Text(state.demo ? "수정안 검토" : chat.provider.title + " · 수정안 검토")
                                            .font(.caption.weight(.medium)).foregroundStyle(Palette.orange)
                                    } else if !state.demo {
                                        Text(chat.provider.title).font(.caption.weight(.medium)).foregroundStyle(Palette.orange)
                                    }
                                    HStack {
                                        Text(chat.project.url.lastPathComponent).lineLimit(1)
                                        Spacer()
                                        Text(chat.updated.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month().day())).fixedSize()
                                    }.font(.caption).foregroundStyle(.white.opacity(0.65))
                                }
                                .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }.disabled(state.checking)
                                .accessibilityAddTraits(chat.id == state.displayedChat?.id ? .isSelected : [])
                            Button { pendingDeletion = chat } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.7))
                                    .frame(width: 32, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Text(verbatim: state.sidebarTitle(chat) + " 삭제"))
                            .help("대화 삭제")
                            .disabled(!state.canDeleteChat)
                            .padding(.trailing, 4)
                        }
                        .background(.white.opacity(chat.id == state.displayedChat?.id ? 0.105 : 0),
                                    in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            Rectangle().fill(.white.opacity(0.13)).frame(height: 1)
            Button { state.setup = true } label: {
                HStack(spacing: 9) {
                    Circle().fill(state.ready ? Color.mint : Palette.orange).frame(width: 8, height: 8)
                    Text(state.demo ? "오프라인 예제" : (state.ready ? state.provider.title : "시작 설정"))
                    Spacer()
                    Image(systemName: "gearshape")
                }.padding(.horizontal, 4).frame(height: 32).contentShape(Rectangle())
            }
            .accessibilityLabel("설치 및 인증 설정")
            .accessibilityValue(state.demo ? "오프라인 예제" : state.provider.title + (state.ready ? " 준비됨" : " 설정 필요"))
            .disabled(state.sending)
        }
        .padding(.horizontal, 16).padding(.vertical, 22).background(Palette.sidebar)
        .buttonStyle(.plain).foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 9) {
            Text(state.active?.project.url.lastPathComponent ?? "워크스페이스").foregroundStyle(Palette.quiet)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Palette.quiet)
            Text(state.displayedChat?.title ?? "새 대화").fontWeight(.semibold)
            Spacer(minLength: 6)
            if !state.demo {
                Button { state.setup = true } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: state.provider.title + " · " + state.modelLabel)
                            .truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.caption2)
                    }.frame(maxWidth: 300, alignment: .trailing)
                }.buttonStyle(.plain).font(.callout).disabled(state.sending)
                    .lineLimit(1)
                    .help(state.provider == .console ? state.modelLabel : "다음 질문의 " + state.provider.title + " 요청 모델: " + state.modelLabel)
            }
            Label(state.demo ? "모의 응답" : (state.editing ? "코드 수정" : "검토"),
                  systemImage: state.editing ? "pencil" : "doc.text.magnifyingglass")
                .font(.caption.weight(.medium)).fixedSize().padding(.horizontal, 10).padding(.vertical, 6)
                .background(Palette.ink.opacity(0.07), in: Capsule())
        }
        .lineLimit(1).padding(.horizontal, 26).frame(height: 60)
    }

    private var welcome: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 16) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 26, weight: .medium))
                    .frame(width: 60, height: 60).foregroundStyle(Palette.rust)
                    .background(Palette.orange.opacity(0.27), in: RoundedRectangle(cornerRadius: 18))
                Text(state.active == nil ? "어떤 프로젝트를 살펴볼까요?" : "코드에서 궁금한 점을 물어보세요")
                    .font(.system(size: 27, weight: .bold))
                Text(state.editing ? "수정안을 검토하고 승인하면 파일에 적용합니다."
                     : "직접 첨부한 코드만 읽고, 파일을 바꾸거나 명령을 실행하지 않아요.")
                    .foregroundStyle(Palette.quiet)
                if state.active == nil {
                    Button { state.chooseProject() } label: {
                        Label("프로젝트 선택", systemImage: "folder.badge.plus")
                            .padding(.horizontal, 18).frame(height: 39)
                            .foregroundStyle(Palette.canvas).background(Palette.ink, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                } else if state.text.isEmpty && !state.editing {
                    HStack {
                        ForEach(["함수 동작 설명", "버그 원인 분석", "테스트 케이스 제안"], id: \.self) { ask in
                            Button {
                                if state.files.isEmpty { state.chooseFiles() }
                                guard !state.files.isEmpty, state.text.isEmpty else { return }
                                state.text = ["함수 동작 설명": "이 함수가 어떻게 동작하는지 설명해 줘.",
                                              "버그 원인 분석": "이 코드에서 버그가 생길 만한 부분과 원인을 찾아 줘."][ask]
                                    ?? "이 코드에 필요한 테스트 케이스를 제안해 줘."
                                focusRequest += 1
                            } label: {
                                Text(ask).padding(.horizontal, 12).frame(height: 33)
                                    .background(Palette.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Palette.border))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.top, 6)
                }
            }.fixedSize(horizontal: false, vertical: true)
            Text("질문과 첨부 파일을 확인한 뒤 전송하세요.").foregroundStyle(Palette.quiet)
        }
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(state.displayedChat?.turns ?? []) { turn in
                        if turn.role == .user {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(turn.files, id: \.self) { path in
                                    Label(path, systemImage: "paperclip").font(.caption.monospaced()).foregroundStyle(Palette.quiet)
                                }
                                Text(verbatim: turn.text).textSelection(.enabled)
                            }.padding(15).background(Palette.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 15))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        } else {
                            VStack(alignment: .leading, spacing: 11) {
                                Label(responseLabel(turn), systemImage: "terminal.fill")
                                    .foregroundStyle(Palette.rust).fontWeight(.semibold)
                                Text(verbatim: turn.text).textSelection(.enabled).lineSpacing(5)
                                if let path = turn.appliedFile {
                                    Label(path + " 수정 완료", systemImage: "checkmark.circle.fill")
                                        .font(.callout).foregroundStyle(Palette.success)
                                }
                            }
                        }
                    }
                    if state.sendingHere {
                        HStack { ProgressView().controlSize(.small); Text("답변을 기다리고 있어요…") }
                    } else if state.active?.interrupted == true && state.notice == nil {
                        Text("답변을 받지 못했어요. 다음 요청은 이 세션으로만 재개해요. 세션이 없다면 새 대화를 시작하세요.")
                            .font(.callout).foregroundStyle(Palette.rust)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: 760, alignment: .leading).padding(26).frame(maxWidth: .infinity)
            }
            .onChange(of: state.displayedChat?.turns.last?.id, initial: true) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: state.displayedChat?.turns.last?.appliedFile) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private func responseLabel(_ turn: Turn) -> String {
        guard !state.demo, let chat = state.displayedChat else { return "Claude Code" }
        guard chat.provider != .console else { return chat.provider.title }
        return chat.provider.title + " · " + (turn.model ?? chat.model)
    }

    private var modelMenu: some View {
        Menu {
            ForEach(OpenAIModel.presets) { model in
                Button { state.saveOpenAIModel(model.id) } label: {
                    if state.modelLabel == model.id { Label(model.title, systemImage: "checkmark") }
                    else { Text(model.title) }
                }
            }
        } label: {
            Text(OpenAIModel.preset(state.modelLabel)?.title ?? state.modelLabel)
                .font(.callout.weight(.medium))
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 135)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityIdentifier("composer-openai-model")
        .accessibilityLabel("OpenAI 모델")
        .accessibilityValue(state.modelLabel)
        .help("다음 질문과 새 대화에 사용할 OpenAI 모델")
        .disabled(state.sending || state.checking || !state.canSave)
    }

    private var inputPrompt: String {
        if state.editing { return "첨부한 파일을 어떻게 고칠지 알려주세요" }
        return state.demo ? "Claude Code에 질문하기" : state.provider.title + "에 질문하기"
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.historyUnavailable {
                Label("기록을 열 수 없어 저장과 전송을 중단했어요. 파일과 권한을 확인한 뒤 앱을 다시 여세요.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Palette.rust).fixedSize(horizontal: false, vertical: true)
            } else if let error = state.replySaveError {
                HStack {
                    Text(error)
                    Button("다시 저장") { state.retryReplySave() }
                }.font(.callout).foregroundStyle(Palette.rust)
            }
            if !state.sendingHere, let running = state.runningChat {
                Button { state.switchTo(running) } label: {
                    Label("‘" + running.title + "’ 응답 중 · 완료 후 전송 가능", systemImage: "arrow.turn.up.left")
                        .lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.plain).foregroundStyle(Palette.rust).font(.callout)
            }
            if let notice = state.sessionNotice {
                Label(notice, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(Palette.rust).fixedSize(horizontal: false, vertical: true)
            }
            if let info = state.modelInfo {
                Label(info, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true).help(info)
                    .textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
            }
            if let error = state.notice {
                Text(error).foregroundStyle(Palette.rust).font(.callout).textSelection(.enabled)
            }
            if let guidance = state.editFileNotice {
                Text(guidance).foregroundStyle(Palette.rust).font(.callout)
            }
            VStack(alignment: .leading, spacing: 12) {
                if !state.files.isEmpty {
                    VStack(spacing: 3) {
                        ForEach(state.files) { file in
                            HStack {
                                Label(file.path, systemImage: "doc.text").font(.caption.monospaced())
                                    .lineLimit(1).truncationMode(.middle).help(file.path)
                                Spacer()
                                Button { state.remove(file) } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .frame(width: 26, height: 24).contentShape(Rectangle())
                                }
                                .accessibilityLabel("\(file.path) 첨부 해제").help("첨부 해제").disabled(state.sendingHere)
                            }
                        }
                    }.foregroundStyle(Palette.quiet)
                }
                ZStack(alignment: .topLeading) {
                    ChatInput(text: state.composerText, cursor: state.composerCursor, editable: !state.sendingHere,
                              prompt: inputPrompt, focusRequest: focusRequest, submit: state.send)
                        .id(state.active?.id.uuidString ?? state.provider.rawValue)
                    if state.text.isEmpty {
                        Text(inputPrompt).font(.system(size: 15)).foregroundStyle(Palette.quiet)
                            .padding(.top, 5).padding(.leading, 6)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .frame(height: 70)
                HStack {
                    Button { state.chooseFiles() } label: {
                        Label(state.files.isEmpty ? "코드 첨부" : "파일 다시 선택", systemImage: "paperclip")
                            .font(.callout.weight(.medium)).padding(.vertical, 7).padding(.horizontal, 10)
                            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 8))
                    }.disabled(state.active == nil || state.sendingHere)
                    Button { state.toggleEditing() } label: {
                        Label("코드 수정", systemImage: state.editing ? "pencil.circle.fill" : "pencil.circle")
                            .font(.callout.weight(.medium)).padding(.vertical, 7).padding(.horizontal, 10)
                            .background(state.editing ? Palette.orange.opacity(0.25) : Palette.canvas,
                                        in: RoundedRectangle(cornerRadius: 8))
                    }
                    .accessibilityValue(state.editing ? "켜짐" : "꺼짐")
                    .help("첨부 파일 한 개의 수정안을 받아 확인한 뒤 적용")
                    .disabled(state.active == nil || state.sendingHere || state.checking)
                    Spacer()
                    ViewThatFits(in: .horizontal) {
                        Text(state.sendingHere ? "중지" : state.sending ? "전송 불가" : (state.active == nil ? "전송하려면 프로젝트를 선택하세요" : "↵ 전송 · ⇧↵ 줄바꿈"))
                            .font(.caption).foregroundStyle(Palette.quiet).lineLimit(1).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }.layoutPriority(-1)
                    if state.provider == .openAI && !state.demo { modelMenu }
                    if !state.reasoningOptions.isEmpty {
                        Menu {
                            ForEach(state.reasoningOptions) { effort in
                                Button { state.selectReasoning(effort) } label: {
                                    if state.selectedReasoning == effort { Label(state.reasoningTitle(effort), systemImage: "checkmark") }
                                    else { Text(state.reasoningTitle(effort)) }
                                }
                            }
                        } label: {
                            Text("추론 " + (state.selectedReasoning.map(state.reasoningTitle) ?? "기본값"))
                                .font(.callout.weight(.medium))
                                .padding(.vertical, 7).padding(.horizontal, 9)
                                .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .accessibilityIdentifier("composer-reasoning-effort")
                        .accessibilityLabel("추론 강도")
                        .accessibilityValue(state.selectedReasoning.map(state.reasoningTitle) ?? "기본값")
                        .help("추론 강도 선택 · 공급자와 모델에 따라 가능한 단계가 달라요.")
                        .disabled(state.sending || state.checking || !state.canSave)
                    }
                    Button { state.sendingHere ? state.stop() : state.send() } label: {
                        Image(systemName: state.sendingHere ? "stop.fill" : "arrow.up")
                            .font(.headline.bold()).foregroundStyle(Palette.onOrange).frame(width: 36, height: 36)
                            .background(Palette.orange, in: Circle())
                    }
                    .accessibilityLabel(state.sendingHere ? "응답 중지" : "보내기")
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(state.sending && !state.sendingHere)
                    .disabled(!state.sending && (!state.canAnswerModelLocally && (!state.canSave || state.active == nil || state.editFileNotice != nil ||
                        state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)))
                }
            }
            .padding(16).buttonStyle(.plain).background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Palette.border).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.04), radius: 12, y: 4)
            Text(state.demo ? "예제 모드 · 네트워크 연결과 설치 없이 실행됩니다."
                 : "질문과 선택한 파일 전체를 \(state.provider.title)로 전송합니다. API 요금이 발생할 수 있어요.")
                .font(.caption).foregroundStyle(Palette.quiet).frame(maxWidth: .infinity)
        }
    }
}

struct EditReview: View {
    let proposal: EditProposal
    let cancel: () -> Void
    let apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("파일 수정안 검토").font(.title2.bold())
            Text(verbatim: proposal.original.path).font(.callout.monospaced())
            Text(verbatim: proposal.summary).font(.callout).textSelection(.enabled)
                .lineLimit(4)
            HStack(spacing: 12) {
                preview("원본", proposal.original.text)
                preview("변경안", proposal.replacement)
            }
            Text("적용을 눌러야 이 파일이 바뀝니다. 그 사이 파일이 수정되면 덮어쓰지 않습니다.")
                .font(.caption).foregroundStyle(Palette.quiet)
            HStack {
                Spacer()
                Button("취소", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("이 파일에 적용", action: apply).buttonStyle(.borderedProminent)
            }
        }
        .padding(22).frame(minWidth: 720, minHeight: 510)
        .foregroundStyle(Palette.ink).background(Palette.canvas)
    }

    private func preview(_ title: String, _ content: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ScrollView([.vertical, .horizontal]) {
                Text(verbatim: content)
                    .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
