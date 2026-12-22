import AppKit
import SwiftUI

// A native text view keeps the typing caret, clicks and IME composition in AppKit.
struct ChatInput: NSViewRepresentable {
    final class Cursor {
        var range: NSRange?
    }

    @Binding var text: String
    let cursor: Cursor
    let editable: Bool
    let prompt: String
    let focusRequest: Int
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let input = ComposerTextView()
        input.delegate = context.coordinator
        input.isRichText = false
        input.importsGraphics = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.font = .systemFont(ofSize: 15)
        input.textColor = .textColor
        input.insertionPointColor = .textColor
        input.drawsBackground = false
        input.textContainerInset = NSSize(width: 1, height: 5)
        input.isVerticallyResizable = true
        input.isHorizontallyResizable = false
        input.autoresizingMask = [.width]
        input.textContainer?.widthTracksTextView = true
        scroll.documentView = input
        input.string = text
        if let range = cursor.range, NSMaxRange(range) <= text.utf16.count {
            input.setSelectedRange(range)
            input.scrollRangeToVisible(range)
        }
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let input = scroll.documentView as? ComposerTextView else { return }
        coordinator.parent.cursor.range = input.selectedRange()
        input.delegate = nil
        input.submit = nil
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let input = scroll.documentView as? ComposerTextView else { return }
        context.coordinator.parent = self
        input.submit = submit
        input.isEditable = editable
        input.setAccessibilityLabel(prompt)
        if input.string != text && !input.hasMarkedText() { input.string = text }
        if context.coordinator.lastFocus != focusRequest && editable {
            context.coordinator.lastFocus = focusRequest
            DispatchQueue.main.async { [weak input] in
                guard let input, input.isEditable, let window = input.window, window.attachedSheet == nil else { return }
                window.makeFirstResponder(input)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatInput
        var lastFocus: Int
        init(_ parent: ChatInput) { self.parent = parent; lastFocus = parent.focusRequest }

        func textDidChange(_ notification: Notification) {
            if let input = notification.object as? NSTextView { parent.text = input.string }
        }
    }
}

final class ComposerTextView: NSTextView {
    var submit: (() -> Void)?

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        // AppKit may defer textDidChange until composition ends, past a click on Send or another chat.
        if let coordinator = delegate as? ChatInput.Coordinator, coordinator.parent.text != self.string {
            coordinator.parent.text = self.string
        }
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
        // Let the input method commit marked text before treating Enter as a send.
        if isEditable, !hasMarkedText(), event.keyCode == 36 || event.keyCode == 76 {
            if modifiers.isEmpty {
                if !event.isARepeat { submit?() }
                return
            }
            if modifiers == .shift {
                insertNewline(nil)
                return
            }
        }
        super.keyDown(with: event)
    }
}
