import AppKit
import DeckCore
import SwiftUI

// Explicit offline self-check for both SwiftPM and the packaged executable.
@MainActor
enum DemoCheck {
    enum Failure: Error { case rendering, conversation }

    static func run() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let paths = DeckPaths(root: fm.temporaryDirectory.appendingPathComponent("DeckCheck-\(UUID())"))
        defer { try? fm.removeItem(at: paths.root) }
        let state = Workspace(paths: paths, demo: true)
        await state.load()
        guard let first = state.active, state.files.count == 1 else { throw Failure.conversation }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1180, height: 750),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: DeckView(state: state))
        window.contentView = host
        try await render(host, "welcome")
        try await send(state)
        guard let saved = state.active, saved.id == first.id, saved.turns.count == 2, state.files.isEmpty
        else { throw Failure.conversation }
        state.start()
        state.text = "두 번째 대화"
        try await send(state)
        guard state.active?.id != first.id else { throw Failure.conversation }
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
        window.orderOut(nil)
    }

    private static func send(_ state: Workspace) async throws {
        state.send()
        for _ in 0..<100 where state.sending { try await Task.sleep(nanoseconds: 30_000_000) }
        guard !state.sending, state.notice == nil, state.active?.turns.last?.role == .assistant
        else { throw Failure.conversation }
    }

    private static func render(_ host: NSView, _ label: String) async throws {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Failure.rendering }
        host.cacheDisplay(in: host.bounds, to: image)
        guard image.pixelsWide >= 880, image.pixelsHigh >= 590 else { throw Failure.rendering }
        if CommandLine.arguments.contains("--save-demo-images") {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ClaudeDeck-\(label)-\(UUID()).png")
            try image.representation(using: .png, properties: [:])?.write(to: url, options: .withoutOverwriting)
            print(url.path)
        }
    }
}
