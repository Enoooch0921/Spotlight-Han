import AppKit
import ApplicationServices

/// Only inspect the synthetic child, never the system-wide focused application.
@main struct AccessibilityCheck {
    enum Failure: Error { case check(String) }

    @MainActor static func main() {
        do { try run() }
        catch { print("FAIL", error); exit(1) }
    }

    @MainActor static func run() throws {
        guard CommandLine.arguments.count == 2, AXIsProcessTrusted() else {
            print("SKIP: the synthetic AX check needs existing Accessibility permission")
            exit(2)
        }
        let bundle = URL(fileURLWithPath: CommandLine.arguments[1])
        guard Bundle(url: bundle)?.bundleIdentifier?.hasPrefix("local.hansearch.probe.") == true else { exit(2) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let child = Process()
        child.executableURL = bundle.appendingPathComponent("Contents/MacOS/HanSearch")
        let language = ProcessInfo.processInfo.environment["HAN_AX_LANGUAGE"] ?? "zh-Hant"
        guard ["zh-Hant", "zh-Hans", "en"].contains(language) else { exit(2) }
        child.arguments = ["-interfaceLanguage.v1", language]
        child.environment = ProcessInfo.processInfo.environment.merging([
            "HAN_GRID_PROBE": "0", "HAN_GRID_VISUALS": "0", "HAN_PROBE": dir.path,
            "HAN_FOCUS_PROBE": "0", "HAN_DISPLAY_PROBE": "0", "HAN_AX_PROBE": "1"
        ]) { _, new in new }
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let marker = dir.appendingPathComponent("accessibility")
        func waitUntil(_ label: String, _ check: () -> Bool) throws {
            let deadline = ProcessInfo.processInfo.systemUptime + 4
            while !check() {
                guard child.isRunning && ProcessInfo.processInfo.systemUptime < deadline else {
                    throw Failure.check(label)
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
            print("PASS", label)
        }
        try waitUntil("probe ready") { (try? String(contentsOf: marker, encoding: .utf8)) == "ready" }
        let app = AXUIElementCreateApplication(child.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
            return result
        }
        func label(_ element: AXUIElement) -> String {
            for key in [kAXDescriptionAttribute, kAXTitleAttribute] {
                if let value = attr(element, key) as? String, !value.isEmpty { return value }
            }
            return ""
        }
        func controls() -> [AXUIElement] {
            var found = [AXUIElement]()
            var pending = attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
            var visited = 0
            while let element = pending.popLast(), visited < 300 {
                visited += 1
                let role = attr(element, kAXRoleAttribute) as? String
                if role == kAXButtonRole || role == kAXTextFieldRole || role == kAXStaticTextRole || role == kAXRadioButtonRole {
                    found.append(element)
                    continue
                }
                pending += attr(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            }
            return found
        }
        func button(_ slot: Int) -> AXUIElement? {
            controls().first { label($0).hasSuffix("⌘" + String(slot)) && attr($0,kAXRoleAttribute) as? String == kAXButtonRole }
        }
        func tileVisible() -> Bool { controls().contains { label($0).hasPrefix("Han Studio ") } }
        func focusedSearch() -> Bool {
            guard let focused = attr(app, kAXFocusedUIElementAttribute),
                  CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
            return attr(focused as! AXUIElement, kAXIdentifierAttribute) as? String == "launcher-search-field"
        }
        func searchHint() -> String? {
            guard let field = controls().first(where: {
                attr($0, kAXIdentifierAttribute) as? String == "launcher-search-field"
            }) else { return nil }
            return attr(field, kAXPlaceholderValueAttribute) as? String
        }
        func panelHeight() -> CGFloat? {
            guard let windows = attr(app, kAXWindowsAttribute) as? [AXUIElement],
                  let panel = windows.first(where: { attr($0, kAXTitleAttribute) as? String == "Spotlight Han" }),
                  let value = attr(panel, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
            var size = CGSize.zero
            return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size.height : nil
        }
        func press(_ slot: Int) throws {
            guard child.isRunning, let target = button(slot),
                  AXUIElementPerformAction(target, kAXPressAction as CFString) == .success else {
                throw Failure.check("category activation")
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        try waitUntil("named text input and four category buttons") {
            let namedField = controls().contains {
                attr($0, kAXIdentifierAttribute) as? String == "launcher-search-field" && !label($0).isEmpty
            }
            return namedField && (1...4).allSatisfy { button($0) != nil }
        }
        try waitUntil("AX focus on search input") { focusedSearch() && panelHeight() == 104 }
        guard let originalHint = searchHint(), !originalHint.isEmpty else { throw Failure.check("initial search hint") }
        try press(1)
        try waitUntil("App buttons exposed") { tileVisible() && focusedSearch() }
        try waitUntil("App hint follows category") {
            guard let appHint = searchHint() else { return false }
            return !appHint.isEmpty && appHint != originalHint
        }
        let gridTitle = language == "en" ? "Grid" : language == "zh-Hans" ? "图示" : "圖示"
        let listTitle = language == "en" ? "List" : "列表"
        func segment(_ title: String) -> AXUIElement? {
            controls().first { attr($0, kAXRoleAttribute) as? String == kAXRadioButtonRole && label($0) == title }
        }
        for title in [listTitle, gridTitle] {
            guard let option = segment(title), attr(option, kAXValueAttribute) as? Int == 0,
                  AXUIElementPerformAction(option, kAXPressAction as CFString) == .success else {
                throw Failure.check("change Apps layout")
            }
            // Check the rendered first item too. Highlighting the segment alone
            // would still pass with a disconnected binding.
            try waitUntil("Apps layout " + title) {
                guard let selected = segment(title), attr(selected, kAXValueAttribute) as? Int == 1,
                      let item = controls().first(where: { label($0) == "Han Studio 0" }),
                      let value = attr(item, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return false }
                var size = CGSize.zero
                return AXValueGetValue(value as! AXValue, .cgSize, &size) && focusedSearch() &&
                    (title == gridTitle ? size.height > 70 : (30...60).contains(size.height))
            }
        }
        guard let first = controls().first(where: { label($0) == "Han Studio 0" }),
              AXUIElementPerformAction(first, kAXPressAction as CFString) == .success else {
            throw Failure.check("activate App tile")
        }
        try waitUntil("AX press activates the named fixture") {
            (try? String(contentsOf: dir.appendingPathComponent("pressed"), encoding: .utf8)) == "App 0.app"
        }
        let appsHeight = panelHeight() ?? 0
        try press(2)
        try waitUntil("App buttons hidden in Files") {
            guard let height = panelHeight(), height > 104 && height < appsHeight else { return false }
            return focusedSearch() && !tileVisible()
        }
        try press(2)
        try waitUntil("App buttons hidden after collapse") { panelHeight() == 104 && focusedSearch() && !tileVisible() }
        try waitUntil("original search hint restored") { searchHint() == originalHint }
        func hasFilename() -> Bool {
            controls().contains { element in
                guard attr(element, kAXRoleAttribute) as? String == kAXStaticTextRole,
                      let value = attr(element, kAXValueAttribute) as? String else { return false }
                return value.contains("主日講章") && value.contains("信心與盼望.txt") && value.contains("/Preview")
            }
        }
        try "results".write(to: marker, atomically: true, encoding: .utf8)
        try waitUntil("file caption includes title and folder") { focusedSearch() && hasFilename() }
        try "clear".write(to: marker, atomically: true, encoding: .utf8)
        do {
            try waitUntil("cleared captions are gone") {
                panelHeight() == 104 && focusedSearch() && !hasFilename()
            }
        } catch {
            // Record state only, without logging any accessibility strings.
            print("After clear, child running, panel height, field focused, caption present",
                  child.isRunning, panelHeight() ?? -1, focusedSearch(), hasFilename())
            throw error
        }
        func clearButton() -> AXUIElement? {
            controls().first {
                attr($0, kAXRoleAttribute) as? String == kAXButtonRole &&
                    ["清除搜尋", "清除搜寻", "Clear Search"].contains(label($0))
            }
        }
        try "compose".write(to: marker, atomically: true, encoding: .utf8)
        try waitUntil("clear button while composing") {
            (try? String(contentsOf: marker, encoding: .utf8)) == "marked" &&
                focusedSearch() && (panelHeight() ?? 0) > 104 && clearButton() != nil
        }
        guard let clear = clearButton(), AXUIElementPerformAction(clear, kAXPressAction as CFString) == .success else {
            throw Failure.check("clear marked query")
        }
        try waitUntil("clear removes marked query and retains focus") {
            panelHeight() == 104 && focusedSearch() && clearButton() == nil && searchHint() == originalHint
        }
        try "done".write(to: marker, atomically: true, encoding: .utf8)
        try waitUntil("probe completed") { !child.isRunning }
        guard child.terminationStatus == 0 else { throw Failure.check("focus or panel height") }
    }
}
