import AppKit
import SwiftUI

@MainActor private final class QueryState {
    var query = "HanNoMatchFixture"
    var focused = true
    var submissions = 0
    var moves = 0
    var escapes = 0
}

private final class TestField: NSTextField {
    let editor = NSTextView()
    override func currentEditor() -> NSText? { editor }
}

@main struct LauncherSearchFieldChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let state = QueryState()
        let view = LauncherSearchField(
            text: Binding(get: { state.query }, set: { state.query = $0 }),
            focused: Binding(get: { state.focused }, set: { state.focused = $0 }),
            placeholder: "Spotlight Han 搜尋", accessibilityLabel: "Search", enabled: true,
            submit: { state.submissions += 1 }, tab: { true },
            move: { state.moves += $0; return true }, escape: { state.escapes += 1 })
        let coordinator = view.makeCoordinator()
        let field = TestField(string: state.query)
        let changed = Notification(name: NSControl.textDidChangeNotification, object: field,
                                   userInfo: ["NSFieldEditor": field.editor])

        // The exact failure: the visible editor was cleared while the control's
        // committed value still contains the previous search. Empty is an edit.
        let staleControl = NSTextField(string: state.query)
        field.editor.string = ""
        coordinator.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: staleControl,
                                                       userInfo: ["NSFieldEditor": field.editor]))
        precondition(state.query.isEmpty && !staleControl.stringValue.isEmpty)

        for text in ["騰訊會議", "腾讯会议", "", "HanNoMatchFixture", ""] {
            field.editor.string = text
            coordinator.controlTextDidChange(changed)
            coordinator.parent.placeholder = "搜尋應用程式…"
            coordinator.applyModel(to: field)
            precondition(state.query == text && field.editor.string == text)
        }

        field.editor.setMarkedText("ㄊㄒ", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        coordinator.controlTextDidChange(changed)
        coordinator.applyModel(to: field)
        precondition(field.editor.hasMarkedText() && state.query == field.editor.string)
        precondition(!coordinator.control(field, textView: field.editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        precondition(!coordinator.control(field, textView: field.editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        precondition(state.submissions == 0 && state.escapes == 0)

        // Explicit clear/reset synchronizes both the active editor and the model.
        state.query = ""
        coordinator.applyModel(to: field)
        precondition(field.editor.string.isEmpty && field.stringValue.isEmpty && !field.editor.hasMarkedText())
        coordinator.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        precondition(state.query.isEmpty && !state.focused)
        coordinator.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: field))
        precondition(state.focused)
        state.query = "cal"
        coordinator.applyModel(to: field)
        precondition(field.editor.string == "cal" && field.stringValue == "cal")
        precondition(coordinator.control(field, textView: field.editor, doCommandBy: #selector(NSResponder.insertTab(_:))))
        precondition(coordinator.control(field, textView: field.editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        precondition(coordinator.control(field, textView: field.editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        precondition(coordinator.control(field, textView: field.editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        precondition(state.submissions == 1 && state.moves == 1 && state.escapes == 1)
        precondition(!coordinator.control(field, textView: field.editor, doCommandBy: #selector(NSResponder.moveLeft(_:))))
        // A cold presentation must accept input before SwiftUI's deferred focus
        // update. Reopening the active editor must preserve Chinese marked text.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 60),
                              styleMask: .titled, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        guard let native = window.initialFirstResponder as? NSTextField else { preconditionFailure("Search field did not register with its window") }
        // An attributed placeholder needs an explicit font. AppKit otherwise
        // renders the hint at its default size beside a full-height insertion point.
        let prompt = native.placeholderAttributedString
        let promptFont = prompt?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        precondition(native.font?.pointSize == 25 && promptFont == native.font,
                     "Placeholder and search field must use the same 25-point font")
        state.query = ""
        LauncherSearchField.focusOnOpen(in: window)
        guard let editor = window.firstResponder as? NSTextView else { preconditionFailure("No editor on the opening event") }
        // The active editor is transparent. Compare only the area beyond
        // the first character to exclude the blinking caret and IME marks.
        func hintPixels() -> Data {
            host.layoutSubtreeIfNeeded()
            var region = host.bounds
            region.origin.x += 64
            region.size.width -= 64
            guard region.width > 80, let bitmap = host.bitmapImageRepForCachingDisplay(in: region) else {
                preconditionFailure("Missing search field drawing surface")
            }
            host.cacheDisplay(in: region, to: bitmap)
            return bitmap.representation(using: .png, properties: [:])!
        }
        var apps = view
        apps.placeholder = "搜尋應用程式…"
        let generalHint = hintPixels()
        host.rootView = apps
        let appsHint = hintPixels()
        precondition(appsHint != generalHint && native.accessibilityPlaceholderValue() == apps.placeholder)
        host.rootView = view
        precondition(hintPixels() == generalHint && native.accessibilityPlaceholderValue() == view.placeholder)
        editor.insertText("7", replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(state.query == "7" && editor === native.currentEditor())
        let filled = hintPixels()
        precondition(filled != generalHint && filled != appsHint, "A hint must disappear when typing")
        let typedFont = editor.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        precondition(typedFont == promptFont, "Typing must keep the placeholder's size")

        editor.setMarkedText("ㄅ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let marked = editor.markedRange()
        let caret = editor.selectedRange()
        let composing = editor.string
        for mode in [apps, view, apps, view] {
            host.rootView = mode
            host.layoutSubtreeIfNeeded()
            precondition(native.placeholderAttributedString?.string == mode.placeholder)
            precondition(native.accessibilityPlaceholderValue() == mode.placeholder)
            precondition(hintPixels() == filled, "A mode change must not draw a hint over the marked text")
            precondition(editor === window.firstResponder && editor.hasMarkedText())
            precondition(editor.string == composing && editor.markedRange() == marked && editor.selectedRange() == caret)
        }
        LauncherSearchField.focusOnOpen(in: window)
        precondition(editor.hasMarkedText() && editor === window.firstResponder)
        state.query = ""
        LauncherSearchField.focusOnOpen(in: window)
        precondition(state.query.isEmpty && editor.string.isEmpty && native.stringValue.isEmpty && !editor.hasMarkedText())
        precondition(editor === window.firstResponder && hintPixels() == generalHint)
        window.orderOut(nil)
        print("PASS: empty edit replaces stale committed query, Chinese/English edits, mode placeholder changes, marked-text preservation, explicit reset, focus and command routing; synthetic text only")
    }
}
