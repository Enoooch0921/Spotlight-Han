import AppKit
import Foundation

// Run only against the private, synthetic launcher built by check_launcher_motion.sh.
// No text is posted to another process. Check foreground ownership before every key.
@main struct LiveFocusCheck {
    @MainActor static func main() {
        do { try run() } catch { print("FAIL", error); exit(1) }
    }
    @MainActor static func run() throws {
        guard CommandLine.arguments.count == 2, CGPreflightPostEventAccess() else {
            print("SKIP: synthetic focus check requires local event-posting access")
            exit(2)
        }
        let bundle = URL(fileURLWithPath: CommandLine.arguments[1])
        guard Bundle(url: bundle)?.bundleIdentifier?.hasPrefix("local.hansearch.probe.") == true else { exit(2) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        let window = NSWindow(contentRect: NSRect(x: 30, y: 120, width: 300, height: 90),
                              styleMask: .titled, backing: .buffered, defer: false)
        let field = NSTextField(string: "Spotlight Han · Focus test")
        window.contentView = field
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        window.makeFirstResponder(field)

        enum CheckError: Error { case failed(String) }
        func require(_ label: String, _ predicate: () -> Bool) throws {
            let end = ProcessInfo.processInfo.systemUptime + 4
            while !predicate() {
                guard ProcessInfo.processInfo.systemUptime < end else { throw CheckError.failed(label) }
                let until = Date().addingTimeInterval(0.01)
                if let event = app.nextEvent(matching: .any, until: until, inMode: .default, dequeue: true) {
                    app.sendEvent(event)
                }
            }
            print("PASS", label)
        }
        let child = Process()
        child.executableURL = bundle.appendingPathComponent("Contents/MacOS/HanSearch")
        child.environment = ProcessInfo.processInfo.environment.merging([
            "HAN_PROBE":folder.path, "HAN_FOCUS_PROBE":"1", "HAN_DISPLAY_PROBE":"0", "HAN_CATEGORY_PROBE":"0"
        ]) { _, new in new }
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        func received(_ file: String, _ expected: String) -> Bool {
            (try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)) == expected
        }
        try require("synthetic hotkey registered") { received("ready",String(child.processIdentifier)) }
        func foreground(_ pid: pid_t) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        let me = ProcessInfo.processInfo.processIdentifier
        try require("test application active") { foreground(me) && window.isKeyWindow }
        guard let editor = field.currentEditor() else { throw CheckError.failed("fixture editor") }
        let original = field.stringValue
        let caret = NSRange(location: 5, length: 0)
        editor.selectedRange = caret
        func press(_ key: CGKeyCode, pid: pid_t) throws {
            // A nonactivating NSPanel can be key while the origin stays frontmost.
            let activeFixture = foreground(me) || foreground(child.processIdentifier)
            let targetReady = pid == me ? foreground(me) && window.isKeyWindow : !window.isKeyWindow && activeFixture
            guard targetReady, child.isRunning, NSEvent.pressedMouseButtons == 0 else {
                throw CheckError.failed("foreground interrupted")
            }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { throw CheckError.failed("event") }
                event.flags = key == 53 ? [] : [.maskControl,.maskAlternate,.maskShift,.maskCommand]
                if key == 53 { event.postToPid(pid) } else { event.post(tap: .cghidEventTap) }
            }
        }
        for session in 1...2 {
            try press(40, pid: me)
            try require("hotkey opened editor \(session)") { received("editor-\(session)", "ok") && !window.isKeyWindow && (foreground(me) || foreground(child.processIdentifier)) }
            // Distinct physical presses must be outside the Carbon/local
            // duplicate-delivery window (40 ms).
            let settle = Date().addingTimeInterval(0.08)
            while Date() < settle {
                if let event = app.nextEvent(matching: .any, until: settle, inMode: .default, dequeue: true) { app.sendEvent(event) }
            }
            try press(session == 1 ? 53 : 40, pid: child.processIdentifier)
            try require("returned to original insertion point \(session)") {
                foreground(me) && window.isKeyWindow && window.firstResponder === editor &&
                editor.selectedRange == caret && editor.string == original
            }
            let end = Date().addingTimeInterval(0.2)
            while Date() < end {
                if let event = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { app.sendEvent(event) }
            }
        }
        if ProcessInfo.processInfo.environment["HAN_OUTSIDE_PROBE"] == "1" {
            guard AXIsProcessTrusted(), let start = CGEvent(source: nil)?.location,
                  let primary = NSScreen.screens.first else { throw CheckError.failed("outside click prerequisites") }
            try press(40, pid: me)
            try require("outside click editor") { received("editor-3", "ok") && !window.isKeyWindow }
            let point = NSPoint(x: window.frame.midX, y: primary.frame.maxY - window.frame.midY)
            var hit: AXUIElement?
            var owner: pid_t = 0
            guard child.isRunning, foreground(me) || foreground(child.processIdentifier),
                  NSEvent.pressedMouseButtons == 0,
                  AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
                  let hit, AXUIElementGetPid(hit, &owner) == .success, owner == me,
                  let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
            else { throw CheckError.failed("click would miss the test window") }
            // CGEvent can inherit Command from the synthetic hotkey, turning
            // a plain click into a background click that doesn't activate us.
            down.flags = []
            up.flags = []
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            defer {
                if let end = CGEvent(source: nil)?.location, hypot(end.x - point.x, end.y - point.y) < 2 {
                    CGWarpMouseCursorPosition(start)
                }
            }
            try require("outside click dismissed panel and focused the test editor") {
                !child.isRunning && foreground(me) && window.isKeyWindow &&
                window.firstResponder === editor && editor.string == original
            }
        }
        try require("probe finished") { !child.isRunning }
        guard child.terminationStatus == 0 else { throw CheckError.failed("probe exit") }
    }
}
