import SwiftUI
import DeckCore

struct SetupView: View {
    @ObservedObject var state: Workspace
    var enterExample: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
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
                Text("이미 설치된 도구는 그대로 사용합니다. 필요한 항목만 선택해 주세요.")
                    .foregroundStyle(Palette.quiet)
                if state.demo {
                    Text("예제 모드에서는 설치와 실제 인증을 실행하지 않습니다.").padding(.vertical, 18)
                } else if let info = state.installation {
                    row(.homebrew, name: "Homebrew", icon: "shippingbox", subtitle:
                        info.brew?.path ?? (info.claude == nil ? "Claude Code 캐스크 설치에 필요" : "기존 CLI 사용 시 선택 사항"), info)
                    row(.claude, name: "Claude Code CLI", icon: "terminal", subtitle:
                        info.claude?.path ?? (info.rejected ? "공식 서명 확인 실패 · 실행 중단" : "Homebrew에서 설치"), info)
                    row(.console, name: "Claude Console", icon: "person.badge.key", subtitle:
                        "전용 프로필로 인증 · 계정 상태는 조회하지 않아요", info)
                    if info.managed { Text(DeckError.managed.localizedDescription).foregroundStyle(Palette.rust) }
                }
                if let notice = state.setupMessage {
                    Text(notice).foregroundStyle(Palette.rust).fixedSize(horizontal: false, vertical: true)
                }
                Text("설치와 인증은 각각 확인 후 진행됩니다. 인증을 마쳤다면 설정을 닫고 질문을 보내세요.")
                    .font(.callout).foregroundStyle(Palette.quiet)
                HStack {
                    Link("공식 설치 안내", destination: SetupStep.claude.source)
                    Spacer()
                    if !state.demo, let enterExample {
                        Button("오프라인 예제 열기", action: enterExample).disabled(state.checking)
                    }
                    Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(26).frame(width: 560).background(Palette.cream).foregroundStyle(Palette.ink)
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
        .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 12))
    }
}
