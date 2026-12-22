import AppKit
import SwiftUI
import DeckCore

typealias ViewState<Value> = SwiftUI.State<Value>

@main
struct ClaudeDeckApp: App {
    @NSApplicationDelegateAdaptor(DeckDelegate.self) private var delegate

    var body: some Scene {
        Window("ClaudeDeck", id: "workspace") {
            Text("ClaudeDeck").frame(minWidth: 860, minHeight: 570)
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
