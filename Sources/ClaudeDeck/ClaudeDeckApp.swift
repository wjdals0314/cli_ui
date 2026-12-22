import AppKit
import SwiftUI
import DeckCore

typealias ViewState<Value> = SwiftUI.State<Value>

@main
enum Entry {
    @MainActor static func main() async {
        if CommandLine.arguments.contains("--check-demo") {
            do {
                try await DemoCheck.run()
                print("PASS  ClaudeDeck 대화 전환·중지·초안·수정안, OpenAI 모델·강도·세션, 공급자 간 요청 격리, 모의 설정·복원, 화면 렌더링")
            } catch {
                print("FAIL  예제 검사 실패", error)
                exit(1)
            }
        } else {
            ClaudeDeckApp.main()
        }
    }
}

struct ClaudeDeckApp: App {
    @NSApplicationDelegateAdaptor(DeckDelegate.self) private var delegate
    @StateObject private var workspace: Workspace

    init() {
        _workspace = StateObject(wrappedValue: Workspace(paths: DeckPaths(), preferences: UserDefaults.standard))
    }

    var body: some Scene {
        Window("ClaudeDeck", id: "workspace") {
            DeckView(state: workspace)
                .task { await workspace.load() }
                .onDisappear { workspace.cancelOnClose() }
        }.defaultSize(width: 1180, height: 750)
    }
}

final class DeckDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
