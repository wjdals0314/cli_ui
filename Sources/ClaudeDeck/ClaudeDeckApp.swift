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
                print("PASS  ClaudeDeck 공급자 전환, 모의 연결·교체·삭제, 설치 미리보기와 취소, 예제, 저장·복원, 재개, 화면 렌더링")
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
    @ViewState private var example: Workspace?

    init() {
        let demo = CommandLine.arguments.contains("--demo")
        _workspace = StateObject(wrappedValue: demo ? Self.makeExample() : Workspace(paths: DeckPaths(), preferences: UserDefaults.standard))
    }

    private static func makeExample() -> Workspace {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("DeckExample-\(UUID())", isDirectory: true)
        return Workspace(paths: DeckPaths(root: url), demo: true)
    }

    var body: some Scene {
        Window("ClaudeDeck", id: "workspace") {
            if let example {
                DeckView(state: example, exitExample: { self.example = nil })
                    .task { await example.load() }
                    .onDisappear { example.stop() }
            } else {
                DeckView(state: workspace, enterExample: {
                    workspace.setup = false
                    example = Self.makeExample()
                })
                    .task { await workspace.load() }
                    .onDisappear { workspace.stop() }
            }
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
