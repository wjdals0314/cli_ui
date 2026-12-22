import AppKit
import SwiftUI
import DeckCore

typealias ViewState<Value> = SwiftUI.State<Value>

@main
struct ClaudeDeckApp: App {
    @NSApplicationDelegateAdaptor(DeckDelegate.self) private var delegate
    @StateObject private var workspace: Workspace

    init() {
        let demo = CommandLine.arguments.contains("--demo")
        let paths = demo ? DeckPaths(root: FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("DeckExample-\(UUID())", isDirectory: true)) : DeckPaths()
        _workspace = StateObject(wrappedValue: Workspace(paths: paths, demo: demo))
    }

    var body: some Scene {
        Window("ClaudeDeck", id: "workspace") {
            DeckView(state: workspace)
                .task { await workspace.load() }
                .onDisappear { workspace.stop() }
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
