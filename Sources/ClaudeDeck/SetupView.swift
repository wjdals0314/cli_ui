import SwiftUI
import DeckCore

struct SetupView: View {
    @ObservedObject var state: Workspace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let plan = state.plan {
                Text(plan.step.title).font(.title2.bold())
                Text(plan.step.changes).fixedSize(horizontal: false, vertical: true)
                Link(plan.step.source.absoluteString, destination: plan.step.source)
                Text("터미널에서 실행할 명령").font(.headline)
                ScrollView {
                    Text(verbatim: plan.script).font(.system(size: 12, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding()
                }.frame(height: 158).background(.white, in: RoundedRectangle(cornerRadius: 10))
                Text("설치기의 확인과 macOS 인증은 직접 진행해 주세요. 앱은 비밀번호를 받지 않습니다.")
                    .font(.callout).foregroundStyle(Palette.quiet)
                HStack {
                    Button("취소") { state.plan = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("승인하고 터미널에서 진행") { Task { await state.approve(plan) } }
                        .buttonStyle(.borderedProminent).disabled(state.checking)
                }
            } else {
                HStack {
                    Text("시작 설정").font(.title2.bold())
                    Spacer()
                    if state.checking { ProgressView().controlSize(.small) }
                    Button("다시 확인") { Task { await state.refresh() } }.disabled(state.checking || state.demo)
                }
                if state.demo {
                    Text("예제 모드에서는 설치와 실제 인증을 실행하지 않습니다.").padding(.vertical, 18)
                } else if let info = state.installation {
                    Picker("공급자", selection: Binding(get: { state.provider }, set: state.selectProvider)) {
                        ForEach(ChatProvider.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }.pickerStyle(.segmented).labelsHidden().disabled(state.checking)
                    Text("공급자를 바꾸면 새 대화가 열리고 작성 중인 질문과 첨부가 비워집니다.")
                        .font(.callout).foregroundStyle(Palette.quiet)
                    row(.homebrew, name: "Homebrew", icon: "shippingbox", subtitle:
                        info.brew?.path ?? (info.claude == nil ? "Claude Code 캐스크 설치에 필요" : "기존 CLI 사용 시 선택 사항"), info)
                    row(.claude, name: "Claude Code CLI", icon: "terminal", subtitle:
                        info.claude?.path ?? (info.rejected ? "공식 서명 확인 실패 · 실행 중단" : "Homebrew에서 설치"), info)
                    if state.provider == .console {
                        row(.console, name: "Claude Console", icon: "person.badge.key", subtitle:
                            "전용 프로필로 인증 · 계정 상태는 조회하지 않아요", info)
                        Text("터미널에서 인증을 마쳤다면 설정을 닫고 질문을 보내세요.")
                            .font(.callout).foregroundStyle(Palette.quiet)
                    } else if state.provider == .openRouter {
                        RouterSettings(state: state)
                    } else {
                        OpenAISettings(state: state)
                    }
                    if info.managed { Text(DeckError.managed.localizedDescription).foregroundStyle(Palette.rust) }
                }
                if let notice = state.setupMessage {
                    Text(notice).font(.callout).foregroundStyle(Palette.rust).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Link("공식 설치 안내", destination: SetupStep.claude.source)
                    Spacer()
                    Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction).disabled(state.checking)
                }
            }
        }
        .padding(22).frame(width: 560).background(Palette.cream).foregroundStyle(Palette.ink)
        .interactiveDismissDisabled(state.checking)
        .onDisappear { state.plan = nil }
    }

    private func row(_ step: SetupStep, name: String, icon: String, subtitle: String, _ info: Installation) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).frame(width: 26).foregroundStyle(Palette.rust)
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.headline)
                Text(subtitle).lineLimit(2).truncationMode(.middle).font(.caption)
                    .help(subtitle).foregroundStyle(Palette.quiet)
            }
            Spacer(minLength: 3)
            if step == .homebrew && info.brew != nil || step == .claude && info.claude != nil {
                Label("설치됨", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
            } else {
                Button(step == .console ? "인증 안내" : "설치 안내") { state.preview(step) }
                    .disabled(!step.available(info) || state.checking)
            }
        }
        .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct RouterSettings: View {
    @ObservedObject var state: Workspace
    @ViewState private var draft = ""
    @ViewState private var confirmingDelete = false
    @ViewState private var modelDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("OpenRouter API 키", systemImage: "key").font(.headline)
                Spacer()
                if state.hasRouterKey {
                    Label("키 저장됨", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Link("키 발급", destination: URL(string: "https://openrouter.ai/settings/keys")!)
            }
            Text("Claude 계정 로그인 없이 사용할 수 있어요. 질문과 첨부는 OpenRouter로 전송되며 크레딧이 차감될 수 있어요.")
                .font(.callout).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
            HStack {
                SecureField(state.hasRouterKey ? "교체할 새 키 입력" : "OpenRouter API 키 입력", text: $draft)
                    .privacySensitive().textFieldStyle(.roundedBorder)
                Button(state.hasRouterKey ? "키 교체" : "연결") {
                    let value = draft
                    draft = ""
                    Task { await state.connectRouter(value) }
                }.disabled(draft.isEmpty).buttonStyle(.borderedProminent)
                if state.hasRouterKey {
                    Button("키 삭제", role: .destructive) { confirmingDelete = true }
                }
            }
            Text(state.hasRouterKey ? "키를 교체하거나 삭제하면 새 대화가 열립니다." : "이 Mac의 키체인에 저장합니다. 첫 전송 전에는 키의 유효성을 확인하지 않아요.")
                .font(.caption).foregroundStyle(Palette.quiet)
            Divider().padding(.vertical, 3)
            HStack {
                Label("OpenRouter 모델 ID", systemImage: "cpu").font(.headline)
                Spacer()
                Link("모델 목록", destination: URL(string: "https://openrouter.ai/models")!)
            }
            HStack {
                TextField("예: anthropic/claude-sonnet-5", text: $modelDraft)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("OpenRouter 모델 ID")
                Button("모델 저장") {
                    if state.saveRouterModel(modelDraft) { modelDraft = state.routerModel.id }
                }.disabled(modelDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("모델을 바꾸면 새 대화가 열리고 작성 중인 질문과 첨부가 비워져요. 일부 모델은 Claude Code와 호환되지 않을 수 있어요.")
                .font(.caption).foregroundStyle(Palette.quiet)
        }
        .onAppear { modelDraft = state.routerModel.id }
        .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
        .disabled(state.checking)
        .onDisappear { draft = "" }
        .alert("OpenRouter 키를 삭제할까요?", isPresented: $confirmingDelete) {
            Button("취소", role: .cancel) {}
            Button("키 삭제", role: .destructive) {
                draft = ""
                Task { await state.deleteRouterKey() }
            }
        } message: {
            Text("ClaudeDeck의 키체인 항목만 삭제합니다. 기존 대화와 Claude Console 인증은 유지됩니다.")
        }
    }
}

private struct OpenAISettings: View {
    @ObservedObject var state: Workspace
    @ViewState private var draft = ""
    @ViewState private var modelDraft = OpenAIModel.recommended.id
    @ViewState private var effortDraft: OpenAIReasoning = .medium
    @ViewState private var confirmingInstall = false
    @ViewState private var confirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("OpenAI API 키", systemImage: "key").font(.headline)
                Spacer()
                if state.hasOpenAIKey { Label("키 저장됨", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                Link("키 발급", destination: URL(string: "https://platform.openai.com/api-keys")!)
            }
            Text("Claude 계정은 필요 없어요. 키는 이 Mac의 키체인에 저장되며, 첫 전송부터 OpenAI API 요금이 적용될 수 있어요.")
                .font(.callout).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
            HStack {
                SecureField(state.hasOpenAIKey ? "교체할 새 키 입력" : "OpenAI API 키 입력", text: $draft)
                    .privacySensitive().textFieldStyle(.roundedBorder)
                Button(!state.liteLLMInstalled && state.openAIInstallAvailable ? "저장 및 준비" : (state.hasOpenAIKey ? "키 교체" : "키 저장")) {
                    let value = draft
                    draft = ""
                    Task {
                        if await state.connectOpenAI(value), !state.liteLLMInstalled, state.openAIInstallAvailable {
                            confirmingInstall = true
                        }
                    }
                }.disabled(draft.isEmpty).buttonStyle(.borderedProminent)
                if state.hasOpenAIKey {
                    Button("키 삭제", role: .destructive) { confirmingDelete = true }
                }
            }
            Divider().padding(.vertical, 3)
            HStack {
                Label("LiteLLM", systemImage: "network").font(.headline)
                Spacer()
                if state.liteLLMInstalled {
                    Label("설치됨", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("앱에서 설치") { confirmingInstall = true }.disabled(!state.openAIInstallAvailable)
                }
            }
            Text(state.liteLLMInstalled ? "질문을 보낼 때만 맥 내부에서 실행돼요."
                 : "Claude Code가 준비되면 여기서 한 번만 설치하세요. Python이 없으면 Homebrew가 필요해요. 터미널 명령은 필요 없어요.")
                .font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker("모델", selection: $modelDraft) {
                    ForEach(OpenAIModel.presets) { Text($0.title).tag($0.id) }
                }
                Picker("추론 강도", selection: $effortDraft) {
                    ForEach((OpenAIModel.preset(modelDraft) ?? .recommended).efforts) {
                        Text($0.title).tag($0)
                    }
                }
                Button("저장") { state.saveOpenAIModel(modelDraft, reasoning: effortDraft) }
                    .disabled(modelDraft == state.openAIModel && effortDraft == state.openAIReasoning)
            }
            Text("모델이나 추론 강도를 바꾸면 새 대화부터 적용돼요.")
                .font(.caption).foregroundStyle(Palette.quiet)
        }
        .onAppear { modelDraft = state.openAIModel; effortDraft = state.openAIReasoning }
        .onChange(of: modelDraft) {
            if OpenAIModel.preset(modelDraft)?.efforts.contains(effortDraft) != true { effortDraft = .medium }
        }
        .onDisappear { draft = "" }
        .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
        .disabled(state.checking)
        .alert("LiteLLM을 설치할까요?", isPresented: $confirmingInstall) {
            Button("취소", role: .cancel) {}
            Button("설치") { Task { await state.installLiteLLM() } }
        } message: {
            Text("필요하면 Homebrew로 Python 3.12를 설치합니다. LiteLLM과 의존성은 PyPI에서 받아 ClaudeDeck 전용 폴더에 설치합니다. API 키나 질문은 보내지 않아요.")
        }
        .confirmationDialog("OpenAI 키를 삭제할까요?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("키 삭제", role: .destructive) { draft = ""; Task { await state.deleteOpenAIKey() } }
            Button("취소", role: .cancel) {}
        } message: { Text("ClaudeDeck의 OpenAI 키만 삭제합니다. 다른 공급자와 대화는 유지됩니다.") }
    }
}
