import AVKit
import QuartzCore
import HanSearchCore

@MainActor final class Probe: NSObject {
    nonisolated static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HAN_PROBE"]!)
    nonisolated static let reduced = ProcessInfo.processInfo.environment["HAN_REDUCED"] == "1"
    nonisolated static let gridVisuals = ProcessInfo.processInfo.environment["HAN_GRID_VISUALS"] == "1"
    nonisolated static let apps = (0..<500).map { i in
        let name = gridVisuals && i == 108 ? "合成音訊工作室與影片後製工具 Han Studio 試用版 108" : "Han Studio \(i)"
        return InstalledApplication(url: root.appendingPathComponent("App \(i).app"), name: name, bundleID: "test.fixture.\(i)")
    }
    static func openFixture(_ url: URL) -> Bool {
        guard apps.contains(where: { $0.url == url }) else { return false }
        try? url.lastPathComponent.write(to: root.appendingPathComponent("pressed"), atomically: true, encoding: .utf8)
        // Keep the panel open for the next accessibility check.
        return false
    }
    static var pointer: NSPoint?
    var ticks = [Double]()
    var last: CFTimeInterval?
    var phase = ""
    var inspectFrame: (() -> Void)?
    @objc func tick(_ link: CADisplayLink) {
        let time = CACurrentMediaTime()
        if let last { ticks.append((time - last) * 1000) }
        last = time
        inspectFrame?()
    }
    func phase(_ value: String) {
        if !ticks.isEmpty { report(phase, ticks); ticks.removeAll() }
        phase = value; last = nil
    }
    func report(_ name: String, _ entries: [Double]) {
        let a = entries.sorted()
        guard !a.isEmpty else { print(name, "no samples"); return }
        print(name, "n", a.count, "median/p95/max ms", String(format:"%.2f %.2f %.2f", a[(a.count-1)/2], a[Int(ceil(Double(a.count)*0.95))-1], a.last!), "over25", a.filter { $0 > 25 }.count)
    }
    func capture(_ window: NSWindow, _ name: String) {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: Self.root.appendingPathComponent(name + ".png"))
    }
}

extension AppDelegate {
    @MainActor func runMotionProbe() async {
        guard let panel else { fatalError() }
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        let probe = Probe()
        let folder = Probe.root.appendingPathComponent("Preview")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<240 {
            let file = folder.appendingPathComponent("主日講章 \(i) · 信心與盼望.txt")
            try! "主日講章，信心與盼望 \(i)".write(to: file, atomically: true, encoding: .utf8)
        }
        store.entries = FileCatalog.scan(roots: [folder]).entries
        store.catalogRoots = [folder]
        store.catalogStatus = "檔名清單"
        panel.appearance = NSAppearance(named: .aqua); store.splitPreview = false; store.translationEnabled = false; store.spotlightSupplement = false
        store.onboarding.finish()
        store.appLibrary.refresh()
        store.motionEnabled = !Probe.reduced
        await wait(300)
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main!
        print("screen", screen.maximumFramesPerSecond, screen.backingScaleFactor, NSScreen.screens.count, "motion", store.motionEnabled)
        let link = screen.displayLink(target: probe, selector: #selector(Probe.tick(_:)))
        link.add(to: .main, forMode: .common)
        // Activation can complete after makeKeyAndOrderFront returns. Record
        // that interval, rather than timing only the synchronous call.
        func acceptsInput() -> Bool {
            guard let field = panel.initialFirstResponder as? NSTextField, field.isEnabled,
                  let editor = field.currentEditor(), editor === panel.firstResponder else { return false }
            return panel.isKeyWindow && panel.isVisible && !panel.ignoresMouseEvents
        }
        func timeUntilReady(_ start: CFTimeInterval) async -> Double {
            while !acceptsInput() && CACurrentMediaTime() - start < 0.7 { await wait(1) }
            return (CACurrentMediaTime()-start)*1000
        }
        if ProcessInfo.processInfo.environment["HAN_DISPLAY_PROBE"] == "1" {
            let displays = NSScreen.screens
            var valid = !displays.isEmpty
            for (i, display) in displays.enumerated() {
                Probe.pointer = NSPoint(x: display.visibleFrame.midX, y: display.visibleFrame.midY)
                store.mode = .all
                showSearch(continuingFlow: true)
                await wait(240)
                let top = panel.frame.maxY
                for mode in [SearchMode.all, .names, .apps, .all] {
                    store.mode = mode
                    await wait(mode == .apps ? 820 : 350)
                    let placed = panel.screen == display && display.visibleFrame.contains(panel.frame)
                    let steady = abs(panel.frame.maxY - top) < 1 && abs(panel.frame.midX - display.visibleFrame.midX) < 1
                    let sized = (mode == .all ? panel.frame.height == 104 : panel.frame.height > 104) && panel.frame == layoutTarget
                    if !sized { print("display mismatch", panel.frame, "target", layoutTarget as Any) }
                    print("display", i, display.maximumFramesPerSecond, display.backingScaleFactor, mode, panel.frame, placed, steady, sized, acceptsInput())
                    valid = valid && placed && steady && sized && acceptsInput()
                }
                hideSearch()
            }
            // Reverse the last fade on the first display, without moving the user's pointer.
            if let first = displays.first {
                Probe.pointer = NSPoint(x: first.visibleFrame.midX, y: first.visibleFrame.midY)
                showSearch(continuingFlow: true)
                await wait(300)
                valid = valid && panel.screen == first && first.visibleFrame.contains(panel.frame) && acceptsInput()
            }
            print("display reversal and focus", valid)
            fflush(stdout)
            exit(valid ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["HAN_FOCUS_PROBE"] == "1" {
            let binding = ShortcutBinding(keyCode: 40, modifiers: 256 | 512 | 2048 | 4096, keyLabel: "K")
            hotkey.action = { [weak self] in self?.toggleSearch() }
            guard HotKey.systemConflict(binding) == nil, hotkey.register(binding) else { exit(2) }
            let ready = Probe.root.appendingPathComponent("ready")
            try! String(ProcessInfo.processInfo.processIdentifier).write(to: ready, atomically: true, encoding: .utf8)
            var sessions = 0
            let expectedSessions = ProcessInfo.processInfo.environment["HAN_OUTSIDE_PROBE"] == "1" ? 3 : 2
            var inSession = false
            for _ in 0..<1500 {
                if !presentation.isPresented { inSession = false }
                if !inSession, acceptsInput(), sessions < expectedSessions {
                    inSession = true
                    sessions += 1
                    try! "ok".write(to: Probe.root.appendingPathComponent("editor-\(sessions)"), atomically: true, encoding: .utf8)
                }
                if sessions == expectedSessions && !panel.isVisible { exit(0) }
                await wait(10)
            }
            exit(3)
        }
        let start = CACurrentMediaTime()
        showSearch()
        let cold = (CACurrentMediaTime()-start)*1000
        print("cold show ms", cold, "immediate key",panel.isKeyWindow,"editor",panel.firstResponder is NSTextView)
        let coldReady = await timeUntilReady(start)
        let hasEditor = acceptsInput()
        print("cold input ms", coldReady, "ready", hasEditor)
        await wait(450)
        if Probe.gridVisuals || ProcessInfo.processInfo.environment["HAN_GRID_PROBE"] == "1" {
            guard let root = panel.contentView, hasEditor, store.appLibrary.applications.count == Probe.apps.count else { exit(2) }
            let library = store.appLibrary
            library.listView = false
            store.mode = .apps
            await wait(900)
            let apps = library.items(query: "")
            guard apps.count >= 110 else { exit(2) }
            typealias Source = AppLibraryDragSource.SourceView
            func target(_ payload: String, in view: NSView) -> Source? {
                if view.isHiddenOrHasHiddenAncestor { return nil }
                if let tile = view as? Source, tile.payload == payload, tile.click != nil {
                    let center = NSPoint(x: tile.bounds.midX, y: tile.bounds.midY)
                    if tile.visibleRect.contains(center),
                       root.hitTest(tile.convert(center, to: root.superview)) === tile { return tile }
                }
                for child in view.subviews {
                    if let match = target(payload, in: child) { return match }
                }
                return nil
            }
            func down(_ repeatKey: Bool) async {
                let text = String(UnicodeScalar(NSDownArrowFunctionKey)!)
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, characters: text, charactersIgnoringModifiers: text,
                    isARepeat: repeatKey, keyCode: 125)!
                NSApp.postEvent(event, atStart: false)
                await wait(55)
            }
            func check(_ index: Int, _ name: String) -> Bool {
                let selected = library.selection == apps[index].id
                let ready = target("han-app:" + apps[index].id, in: root) != nil
                print("grid", name, "index", index, "selection", selected, "hittable", ready)
                return selected && ready
            }
            var valid = acceptsInput() && target("han-app:" + apps[100].id, in: root) == nil
            await down(false)
            await wait(180)
            valid = check(0, "entry") && valid
            func begin(_ name: String) {
                probe.phase(name)
                // Include any stall before the very first display-link callback.
                probe.last = CACurrentMediaTime()
            }
            begin("held-grid")
            for i in 1...20 { await down(i != 1) }
            await wait(360)
            valid = check(100, "down") && valid
            begin("to-list")
            library.listView = true
            await wait(480)
            valid = check(100, "to-list") && valid
            await wait(100)
            begin("held-list")
            for i in 1...8 { await down(i != 1) }
            await wait(320)
            valid = check(108, "list-down") && valid
            begin("to-grid")
            library.listView = false
            await wait(480)
            valid = check(108, "to-grid") && valid
            await wait(100)
            // Switching to Files must neither keep hidden drop targets live
            // nor reset a scrolled grid to its first row on re-entry.
            let payload = "han-app:" + apps[108].id
            func browserAncestor(_ tile: NSView?) -> NSView? {
                var view = tile
                while let candidate = view {
                    if candidate is NSHostingView<AppBrowserView> { return candidate }
                    view = candidate.superview
                }
                return nil
            }
            weak var previousGrid = browserAncestor(target(payload, in: root))
            begin("grid-to-files")
            store.chooseCategory(.names)
            await wait(420)
            let hidden = previousGrid != nil && previousGrid?.window == nil &&
                target(payload, in: root) == nil && acceptsInput() && panel.frame == layoutTarget
            begin("files-to-grid")
            store.chooseCategory(.apps)
            await wait(420)
            let sameGrid = previousGrid != nil && previousGrid === browserAncestor(target(payload, in: root))
            print("grid hidden in files, reused on return", hidden, sameGrid)
            valid = check(108, "returned") && hidden && sameGrid && acceptsInput() && valid
            begin("grid-drag")
            let app = apps[108]
            let wasPinned = library.isPinned(app)
            if wasPinned { library.togglePin(app) }
            await wait(200)
            func event(_ type: NSEvent.EventType, _ view: NSView) -> NSEvent {
                let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            for cancel in [true, false] {
                guard let source = target("han-app:" + app.id, in: root),
                      let destination = target("han-category:" + ApplicationGroup.pinned.rawValue, in: root)
                else { print("grid missing drag endpoint"); fflush(stdout); exit(1) }
                source.mouseDown(with: event(.leftMouseDown, source))
                source.mouseDragged(with: event(.leftMouseDragged, destination))
                await wait(180)
                if cancel { source.clearDrag() } else { source.mouseUp(with: event(.leftMouseUp, destination)) }
                await wait(260)
                let correct = library.isPinned(app) == !cancel
                print("grid pin", cancel ? "cancel" : "commit", correct)
                valid = valid && correct
            }
            probe.phase("done")
            if Probe.gridVisuals {
                for dark in [false, true] {
                    panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    for list in [false, true] {
                        library.listView = list
                        await wait(750)
                        let layout = list ? "list" : "grid"
                        valid = check(108, layout) && valid
                        probe.capture(panel, layout + (dark ? "-dark" : "-light"))
                    }
                }
                library.listView = false
                await wait(650)
                if let tile = target("han-app:" + app.id, in: root) {
                    let marker = Probe.root.appendingPathComponent("pressed")
                    try? FileManager.default.removeItem(at: marker)
                    tile.mouseDown(with: event(.leftMouseDown, tile))
                    tile.mouseUp(with: event(.leftMouseUp, tile))
                    let clicked = (try? String(contentsOf: marker, encoding: .utf8)) == app.url.lastPathComponent
                    print("pointer opened selected fixture", clicked)
                    valid = valid && clicked
                } else { valid = false }
            }
            if wasPinned != library.isPinned(app) { library.togglePin(app) }
            link.invalidate()
            fflush(stdout)
            exit(valid ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["HAN_AX_PROBE"] == "1" {
            guard hasEditor, store.appLibrary.applications.count == Probe.apps.count else { exit(1) }
            store.appLibrary.listView = false
            let sessions = Probe.root.appendingPathComponent("accessibility")
            try! "ready".write(to: sessions, atomically: true, encoding: .utf8)
            for _ in 0..<300 {
                guard presentation.isPresented else { exit(2) }
                let request = try? String(contentsOf: sessions, encoding: .utf8)
                if request == "results", store.query.isEmpty {
                    store.editQuery("主日講章")
                } else if request == "clear", !store.query.isEmpty {
                    store.editQuery("")
                } else if request == "compose", store.query.isEmpty, let editor = panel.firstResponder as? NSTextView {
                    editor.insertText("7", replacementRange: editor.selectedRange())
                    editor.setMarkedText("ㄅ", selectedRange: NSRange(location: 1, length: 0),
                                         replacementRange: editor.selectedRange())
                    guard editor.hasMarkedText(), editor.string == "7ㄅ" else { exit(1) }
                    try! "marked".write(to: sessions, atomically: true, encoding: .utf8)
                } else if request == "done" {
                    guard let editor = panel.firstResponder as? NSTextView else { exit(1) }
                    let ok = store.mode == .all && panel.frame.height == 104 && acceptsInput() &&
                        store.query.isEmpty && editor.string.isEmpty && !editor.hasMarkedText()
                    print("accessibility return to input", ok)
                    exit(ok ? 0 : 1)
                }
                await wait(50)
            }
            exit(3)
        }
        let firstOpen = ProcessInfo.processInfo.environment["HAN_OPEN_PROBE"]
        let useClicks = ProcessInfo.processInfo.environment["HAN_CLICK_PROBE"] == "1" || firstOpen != nil
        if useClicks || ProcessInfo.processInfo.environment["HAN_CATEGORY_PROBE"] == "1" {
            // Feed only the probe application's event queue. Exercise the real
            // circular buttons without moving the pointer or posting system events.
            func switchCategory(_ next: SearchMode) {
                guard useClicks else { store.mode = next; return }
                let button = next == .all ? store.mode : next
                precondition(button == .apps || button == .names)
                let center = NSPoint(x: panel.frame.width - LauncherPanel.horizontalMargin - 28 - (button == .apps ? 198 : 132),
                                     y: panel.frame.height - LauncherPanel.topMargin - 28)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = NSEvent.mouseEvent(with: type, location: center, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                                  clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
                    NSApp.postEvent(event, atStart: false)
                }
            }
            print("category driver", useClicks ? "local mouse events" : "mode changes")
            let top = panel.frame.maxY
            if let firstOpen {
                guard ["first", "switch", "hide", "type", "split", "results"].contains(firstOpen),
                      let root = panel.contentView, hasEditor, store.appLibrary.applications.count == Probe.apps.count else { exit(2) }
                let fromResults = firstOpen == "split" || firstOpen == "results"
                func browser(in view: NSView) -> AppBrowserHost.Container? {
                    if let container = view as? AppBrowserHost.Container { return container }
                    for subview in view.subviews {
                        if let container = browser(in: subview) { return container }
                    }
                    return nil
                }
                if fromResults {
                    store.splitPreview = firstOpen == "split"
                    panel.appearance = NSAppearance(named: .darkAqua)
                    guard let editor = panel.firstResponder as? NSTextView else { exit(2) }
                    editor.insertText("主日講章", replacementRange: editor.selectedRange())
                    await wait(750)
                    guard store.primaryResultIDs.count == 200, acceptsInput(), panel.frame == layoutTarget else { exit(2) }
                }
                // Test the actual hit target at the middle of a visible item.
                // A constructed but hidden or occluded drag source is not ready.
                func hittable(_ view: NSView, _ prefix: String) -> Bool {
                    guard !view.isHiddenOrHasHiddenAncestor else { return false }
                    if let tile = view as? AppLibraryDragSource.SourceView, tile.payload.hasPrefix(prefix),
                       !tile.visibleRect.isEmpty, tile.click != nil {
                        let point = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: root.superview)
                        return root.hitTest(point) === tile
                    }
                    return view.subviews.contains { hittable($0, prefix) }
                }
                var frameTime: Double?, tileTime: Double?, sideTime: Double?
                probe.last = nil
                probe.ticks.removeAll(keepingCapacity: true)
                let began = CACurrentMediaTime()
                probe.last = began
                probe.inspectFrame = {
                    guard panel.isVisible, panel.frame.height > 104, self.store.mode == .apps else { return }
                    let time = (CACurrentMediaTime() - began) * 1000
                    if frameTime == nil && (!fromResults || panel.frame == self.layoutTarget) { frameTime = time }
                    if tileTime == nil && hittable(root, "han-app:") { tileTime = time }
                    if sideTime == nil && hittable(root, "han-category:") { sideTime = time }
                }
                if fromResults {
                    guard let editor = panel.firstResponder as? NSTextView else { exit(2) }
                    editor.insertText("", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                }
                switchCategory(.apps)
                var ok = true
                if fromResults {
                    await wait(400)
                    ok = store.query.isEmpty && store.primaryResultIDs.isEmpty && store.mode == .apps &&
                        acceptsInput() && panel.frame == layoutTarget
                } else if firstOpen != "first" {
                    while store.mode != .apps && CACurrentMediaTime() - began < 0.6 { await wait(1) }
                    ok = store.mode == .apps
                    if firstOpen == "switch" {
                        switchCategory(.names)
                        await wait(350)
                        ok = ok && store.mode == .names && acceptsInput() && !hittable(root, "han-app:") &&
                            browser(in: root)?.isPreparing != true
                        switchCategory(.apps)
                    } else if firstOpen == "hide" {
                        hideSearch()
                        await wait(240)
                        ok = ok && !panel.isVisible && browser(in: root)?.isPreparing != true
                        showSearch(continuingFlow: true)
                    } else {
                        store.query = "Han Studio 17"
                    }
                }
                await wait(fromResults ? 350 : 750)
                probe.inspectFrame = nil
                link.invalidate()
                let stopped = browser(in: root)?.isPreparing == false
                print("browser display link stopped", stopped)
                ok = ok && stopped
                let tilesReady = hittable(root, "han-app:") && hittable(root, "han-category:")
                func appTargets(_ view: NSView) -> [AppLibraryDragSource.SourceView] {
                    guard !view.isHiddenOrHasHiddenAncestor else { return [] }
                    if let tile = view as? AppLibraryDragSource.SourceView, tile.payload.hasPrefix("han-app:") {
                        return [tile]
                    }
                    return view.subviews.flatMap { appTargets($0) }
                }
                let targets = appTargets(root)
                let onScreen = targets.filter { $0.bounds.intersects($0.visibleRect) && hittable($0, "han-app:") }
                let unique = Set(onScreen.map(\.payload)).count
                print("App targets created, unique, hit-testable, unique hit-testable", targets.count,
                      Set(targets.map(\.payload)).count, onScreen.count, unique)
                ok = ok && unique > 0 && unique == onScreen.count
                let sizeOK = panel.frame.height > 104 && panel.frame == layoutTarget && abs(panel.frame.maxY - top) < 1
                let filtered = firstOpen != "type" || (store.query == "Han Studio 17" &&
                    hittable(root, "han-app:" + Probe.apps[17].id) && !hittable(root, "han-app:" + Probe.apps[0].id))
                var elapsed = 0.0
                for gap in probe.ticks {
                    if gap > 16.7 { print("open gap start/length ms", elapsed, gap) }
                    elapsed += gap
                }
                print("first-open", firstOpen, "frame, tile, sidebar, peak ms", frameTime ?? -1, tileTime ?? -1,
                      sideTime ?? -1, probe.ticks.max() ?? -1)
                print("interruption, targets, size, focus, query", ok, tilesReady, sizeOK, acceptsInput(), filtered)
                fflush(stdout)
                exit(ok && tilesReady && sizeOK && acceptsInput() && filtered && store.mode == .apps &&
                    frameTime != nil && tileTime != nil && sideTime != nil ? 0 : 1)
            }
            var gaps: [String: [Double]] = [:], peaks: [String: [Double]] = [:]
            var valid = hasEditor && store.appLibrary.applications.count == Probe.apps.count
            let routes: [(String, SearchMode)] = [
                ("apps", .apps), ("apps-close", .all), ("names", .names), ("names-close", .all),
                ("apps", .apps), ("apps-names", .names), ("names-apps", .apps), ("apps-close", .all)
            ]
            // Keep the mode change, the first display callback and the final
            // window size separate. The latter includes the intentional fade.
            // The host timestamp also permits matching an isolated window trace.
            var changedAt: Double?
            let changes = store.$mode.dropFirst().sink { _ in
                if changedAt == nil { changedAt = CACurrentMediaTime() }
            }
            for cycle in 0..<5 {
                for (name, mode) in routes {
                    probe.ticks.removeAll(keepingCapacity: true)
                    changedAt = nil
                    let start = CACurrentMediaTime()
                    probe.last = start
                    var modeTime: Double?, targetTime: Double?
                    probe.inspectFrame = {
                        guard targetTime == nil, self.store.mode == mode else { return }
                        let elapsed = (CACurrentMediaTime() - start) * 1000
                        if modeTime == nil { modeTime = elapsed }
                        if panel.frame == self.layoutTarget { targetTime = elapsed }
                    }
                    switchCategory(mode)
                    await wait(cycle == 0 ? 750 : 340)
                    probe.inspectFrame = nil
                    let peak = probe.ticks.max() ?? 0
                    print("route", cycle, name, "peak ms", String(format: "%.1f", peak), "height", panel.frame.height)
                    print("response", cycle, name, "host_s mode_ms callback_ms target_ms",
                          String(format: "%.6f %.2f %.2f %.2f", start, changedAt.map { ($0 - start) * 1000 } ?? -1,
                                 modeTime ?? -1, targetTime ?? -1))
                    // Separate the gap before a new frame from one later in
                    // the idle portion of the observation window.
                    if let index = probe.ticks.firstIndex(of: peak) {
                        let gapStart = probe.ticks.prefix(index).reduce(0, +)
                        print("timing", cycle, name, "start/end/target ms",
                              String(format: "%.2f %.2f %.2f", gapStart, gapStart + peak, targetTime ?? -1))
                    }
                    fflush(stdout)
                    if cycle > 0 {
                        gaps[name, default: []].append(contentsOf: probe.ticks)
                        peaks[name, default: []].append(peak)
                    }
                    let ok = changedAt != nil && modeTime != nil && targetTime != nil &&
                        store.mode == mode && acceptsInput() && abs(panel.frame.maxY - top) < 1 &&
                        panel.frame == layoutTarget && peak > 0
                    if !ok { print("unsettled", name, store.mode, "keyboard", acceptsInput(), "top", panel.frame.maxY - top, "target", layoutTarget as Any) }
                    if !presentation.isPresented { print("Interrupted by external dismissal"); fflush(stdout); exit(2) }
                    if useClicks && store.mode != mode { fflush(stdout); exit(1) }
                    valid = valid && ok
                }
            }
            changes.cancel()
            for name in gaps.keys.sorted() {
                probe.report(name, gaps[name]!)
                probe.report(name + " peak", peaks[name]!)
            }
            for mode in [SearchMode.apps, .names, .all, .names, .apps, .all] {
                switchCategory(mode)
                await wait(65)
                if useClicks && store.mode != mode {
                    print("missed rapid click", mode, store.mode)
                    fflush(stdout)
                    exit(1)
                }
            }
            await wait(400)
            valid = valid && panel.frame.height == 104 && abs(panel.frame.maxY - top) < 1 && acceptsInput()
            link.invalidate()
            print("category transitions: keyboard, top edge, size and rapid reversal", valid)
            store.mode = .apps
            await wait(480)
            func visibleTiles(_ view: NSView) -> Int {
                if view.isHiddenOrHasHiddenAncestor { return 0 }
                if let tile = view as? AppLibraryDragSource.SourceView, tile.payload.hasPrefix("han-app:"),
                   tile.bounds.intersects(tile.visibleRect) { return 1 }
                return view.subviews.reduce(0) { $0 + visibleTiles($1) }
            }
            let tiles = visibleTiles(panel.contentView!)
            print("visible App tiles", tiles)
            valid = valid && tiles > 0
            probe.capture(panel, "categories-apps")
            func arrow(_ key: UInt16, _ character: Int) async {
                let text = String(UnicodeScalar(character)!)
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                            context: nil, characters: text, charactersIgnoringModifiers: text,
                                            isARepeat: false, keyCode: key)!
                NSApp.sendEvent(event)
                await wait(180)
            }
            let apps = store.appLibrary.items(query: "")
            await arrow(125, NSDownArrowFunctionKey)
            await arrow(124, NSRightArrowFunctionKey)
            let moved = apps.count > 1 && store.appLibrary.selection == apps[1].id
            await arrow(126, NSUpArrowFunctionKey)
            print("category grid navigation and return to field", moved, acceptsInput())
            valid = valid && moved && acceptsInput()
            store.mode = .all
            await wait(350)
            let hidden = visibleTiles(panel.contentView!) == 0 && acceptsInput() && panel.frame.height == 104
            print("collapsed grid has no visible tiles", hidden)
            valid = valid && hidden
            store.mode = .apps
            await wait(350)
            valid = valid && visibleTiles(panel.contentView!) > 0 && acceptsInput()
            store.mode = .names
            await wait(380)
            probe.capture(panel, "categories-names")
            valid = valid && visibleTiles(panel.contentView!) == 0
            store.mode = .all
            await wait(380)
            probe.capture(panel, "categories-collapsed")
            valid = valid && acceptsInput() && panel.frame.height == 104
            // Reopen before either the body collapse or window fade completes.
            store.mode = .names
            await wait(400)
            store.mode = .all
            resizePanel()
            hideSearch()
            showSearch(continuingFlow: true)
            await wait(360)
            let restored = acceptsInput() && panel.frame.height == 104 && panel.frame == layoutTarget
            if !restored {
                print("reopen frame/target/input/key/visible", panel.frame, layoutTarget as Any,
                      acceptsInput(), panel.isKeyWindow, panel.isVisible)
            }
            print("interrupted collapse and immediate reopen", restored)
            valid = valid && restored
            if useClicks {
                func browserHost(_ view: NSView) -> NSView? {
                    if view is NSHostingView<AppBrowserView> { return view }
                    for child in view.subviews {
                        if let found = browserHost(child) { return found }
                    }
                    return nil
                }
                switchCategory(.apps)
                await wait(480)
                let originalHost = { [weak host = browserHost(panel.contentView!)] in host }
                switchCategory(.all)
                await wait(350)
                hideSearch()
                await wait(250)
                showSearch(continuingFlow: true)
                await wait(300)
                let inactive = originalHost()?.isHiddenOrHasHiddenAncestor == true &&
                    visibleTiles(panel.contentView!) == 0 && acceptsInput()
                switchCategory(.apps)
                await wait(480)
                let reused = originalHost() != nil && originalHost() === browserHost(panel.contentView!)
                let usable = visibleTiles(panel.contentView!) > 0 && acceptsInput()
                print("reopened grid, inactive, reused, usable", inactive, reused, usable)
                valid = valid && inactive && reused && usable
                switchCategory(.all)
                await wait(350)
                hideSearch()
                await wait(3300)
                let released = originalHost() == nil && browserHost(panel.contentView!) == nil
                print("released hidden grid", released)
                valid = valid && released
            }
            fflush(stdout)
            exit(valid ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["HAN_INTERRUPT_PROBE"] == "1" {
            // Clear while the native window is still expanding. A previous
            // resize must never overwrite the latest category or blank query.
            let top = panel.frame.maxY
            var failures = 0
            for mode in [SearchMode.all, .names, .apps] {
                for delay in [0, 8, 16, 25, 42, 65, 90, 130] {
                    guard acceptsInput(), let editor = panel.firstResponder as? NSTextView,
                          panel.frame.height == 104, store.query.isEmpty else { exit(2) }
                    editor.insertText("主日講章", replacementRange: editor.selectedRange())
                    let start = CACurrentMediaTime()
                    while (layoutTarget?.height ?? 0) < 220 && CACurrentMediaTime() - start < 1 { await wait(1) }
                    guard (layoutTarget?.height ?? 0) > 220 else { exit(3) }
                    if delay > 0 { await wait(delay) }
                    let height = panel.frame.height
                    editor.insertText("", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                    if mode != .all { store.chooseCategory(mode) }
                    await wait(480)
                    let ok = store.mode == mode && store.query.isEmpty && store.primaryResultIDs.isEmpty &&
                        acceptsInput() && panel.frame == layoutTarget && abs(panel.frame.maxY - top) < 1 &&
                        (mode == .all ? panel.frame.height == 104 : panel.frame.height > 104)
                    print("interrupt", mode, delay, "from", height, "final", panel.frame.height,
                          "wanted", layoutTarget?.height ?? 0, "focus", acceptsInput(), "ok", ok)
                    fflush(stdout)
                    if !ok { failures += 1 }
                    if mode != .all { store.chooseCategory(.all); await wait(300) }
                    if !ok { fitLauncherToScreen(); await wait(250) }
                }
            }
            print("interrupted expansion failures", failures)
            fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["HAN_TYPING_PROBE"] == "1" {
            guard acceptsInput(), let editor = panel.firstResponder as? NSTextView else { exit(2) }
            func type(_ term: String) {
                if term.count > editor.string.count {
                    editor.insertText(String(term.suffix(1)), replacementRange: editor.selectedRange())
                } else {
                    editor.deleteBackward(nil)
                }
            }
            // Prime the first layout. Include real publisher and display-link
            // timings separately, since data availability isn't a drawn frame.
            type("主")
            await wait(600)
            guard store.results.count == 200, acceptsInput() else { exit(2) }
            // Hold the first row as if the mouse were still down. Before the
            // next SwiftUI layout, an edit must already revoke the old drag.
            func selectedDrag() -> (ResultDragRegion.Region, ResultDragRegion, NSPoint)? {
                for region in ResultDragRegion.Region.visible.allObjects where region.window === panel {
                    guard let original = region.source, case .url(let url) = original.payload,
                          url.path == store.selection else { continue }
                    let origin = region.convert(NSPoint(x: region.bounds.midX, y: region.bounds.midY), to: nil)
                    if region.accepts(original, at: origin, in: panel) { return (region, original, origin) }
                }
                return nil
            }
            guard let (firstRegion, firstSource, firstOrigin) = selectedDrag() else { exit(2) }
            let top = panel.frame.maxY
            let fullHeight = panel.frame.height
            var minimum = fullHeight
            var maxDrift: CGFloat = 0
            var start: Double?
            var edits = [Double](), batches = [Double]()
            let subscription = store.$results.sink { results in
                if let began = start, !results.isEmpty {
                    batches.append(1000 * (CACurrentMediaTime() - began))
                    start = nil
                }
            }
            probe.inspectFrame = {
                minimum = min(minimum, panel.frame.height)
                maxDrift = max(maxDrift, abs(panel.frame.maxY - top))
            }
            probe.phase("rapid edits")
            var valid = true
            for _ in 0..<4 {
                for term in ["主日", "主日講", "主日講章", "主日講", "主日", "主", "", "主"] {
                    let began = CACurrentMediaTime()
                    start = term.isEmpty ? nil : began
                    type(term)
                    edits.append(1000 * (CACurrentMediaTime() - began))
                    if edits.count == 1 && firstRegion.accepts(firstSource, at: firstOrigin, in: panel) { valid = false }
                    if store.query != term || !acceptsInput() || !store.results.isEmpty || store.selection != nil { valid = false }
                    await wait(42)
                    if store.query != term || !acceptsInput() { valid = false }
                }
            }
            start = nil
            subscription.cancel()
            probe.inspectFrame = nil
            probe.phase("settle")
            probe.report("editor work", edits)
            probe.report("first file batch", batches)
            print("height full/min/drift", fullHeight, minimum, maxDrift)
            await wait(600)
            valid = valid && store.results.count == 200 && !batches.isEmpty && maxDrift < 1
            let refreshed = selectedDrag() != nil && !firstSource.isCurrent()
            print("original drag revoked and current selection draggable", refreshed)
            valid = valid && refreshed
            if store.motionEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                valid = valid && fullHeight - minimum < 1
            }
            type("")
            await wait(480)
            let collapsed = panel.frame.height == 104 && store.primaryResultIDs.isEmpty && acceptsInput()
            type("主")
            await wait(600)
            type("")
            await wait(35)
            store.chooseCategory(.apps)
            await wait(900)
            let switched = panel.frame == layoutTarget && panel.frame.height > 104 && store.isAppBrowser && acceptsInput()
            print("final height/target/mode/input", panel.frame.height, layoutTarget?.height ?? 0, store.isAppBrowser, acceptsInput())
            print("edits, cleared, interrupted shrink", valid, collapsed, switched)
            // A complete alias still produces a settings action alongside the
            // file. Even when the settings pane keeps its ID across edits,
            // a drag started before the edit must no longer be actionable.
            store.chooseCategory(.all)
            await wait(350)
            let named = folder.appendingPathComponent("主題配色.txt")
            store.entries.append(CatalogEntry(url: named))
            store.editQuery("主題")
            await wait(600)
            let paneID = "quick:system-settings:com.apple.Appearance-Settings.extension"
            guard store.selection == paneID, store.primaryResultIDs.contains(named.path),
                  let pane = ResultDragRegion.Region.visible.allObjects.first(where: { region in
                      guard region.window === panel, case let .url(url) = region.payload else { return false }
                      return url.scheme == "x-apple.systempreferences"
                  }), let original = pane.source else { exit(2) }
            let point = pane.convert(NSPoint(x: pane.bounds.midX, y: pane.bounds.midY), to: nil)
            let active = pane.accepts(original, at: point, in: panel)
            store.editQuery("外觀")
            let revoked = !pane.accepts(original, at: point, in: panel)
            await wait(600)
            let mixed = active && revoked && !original.isCurrent() && store.selection == paneID && acceptsInput()
            print("explicit settings alias, file and stale gesture", mixed)
            fflush(stdout)
            exit(valid && collapsed && switched && mixed ? 0 : 1)
        }
        probe.phase("open-close")
        var show = [Double](), ready = [Double](), misses = 0, asyncKeys = 0
        for i in 0..<24 {
            hideSearch()
            await wait(i % 2 == 0 ? 50 : 160)
            let t = CACurrentMediaTime()
            showSearch()
            show.append((CACurrentMediaTime()-t)*1000)
            if !(panel.firstResponder is NSTextView) { misses += 1 }
            if !acceptsInput() { asyncKeys += 1 }
            ready.append(await timeUntilReady(t))
            if !acceptsInput() { misses += 1 }
            await wait(i % 2 == 0 ? 120 : 215)
        }
        probe.report("warm show", show)
        probe.report("warm input", ready)
        print("focus misses", misses, "asynchronous key activations", asyncKeys)
        if !presentation.isPresented { showSearch(); await wait(300) }
        let y = panel.frame.maxY
        let editorProbe = ProcessInfo.processInfo.environment["HAN_EDITOR_PROBE"] == "1"
        var editingValid = true
        if editorProbe {
            guard acceptsInput(), let editor = panel.firstResponder as? NSTextView else { exit(1) }
            let current = NSRange(location: NSNotFound, length: 0)
            editor.setMarkedText("ㄓㄨ", selectedRange: NSRange(location: 2, length: 0), replacementRange: current)
            await wait(180)
            editingValid = editor.hasMarkedText() && editor.string == "ㄓㄨ" && acceptsInput()
            editor.insertText("主", replacementRange: editor.markedRange())
            await wait(100)
            editingValid = editingValid && !editor.hasMarkedText() && store.query == "主"
            editor.deleteBackward(nil)
            await wait(250)
            editingValid = editingValid && store.query.isEmpty && acceptsInput()
            print("editor composition and commit", editingValid)
            editor.insertText("7", replacementRange: current)
            editor.setMarkedText("ㄅ", selectedRange: NSRange(location: 1, length: 0), replacementRange: current)
            await wait(160)
            let marked = editor.hasMarkedText() && editor.string == "7ㄅ" && !store.query.isEmpty
            store.query = ""
            await wait(350)
            let reset = marked && store.query.isEmpty && editor.string.isEmpty && !editor.hasMarkedText() &&
                editor === panel.firstResponder && acceptsInput() && store.primaryResultIDs.isEmpty && panel.frame.height == 104
            print("editor reset during composition", reset)
            editingValid = editingValid && reset
        }
        probe.phase("typing")
        for _ in 0..<4 {
            for term in ["主","主日","主日講","主日講章","主日講","主日","主",""] {
                if editorProbe {
                    guard acceptsInput(), let editor = panel.firstResponder as? NSTextView else { exit(1) }
                    if term.count > editor.string.count {
                        editor.insertText(String(term.suffix(1)), replacementRange: editor.selectedRange())
                    } else {
                        editor.deleteBackward(nil)
                    }
                } else { store.query = term }
                await wait(42)
                if editorProbe && (store.query != term || !acceptsInput()) { editingValid = false }
            }
        }
        store.query = "主日講章"
        if !presentation.isPresented { showSearch(continuingFlow: true) }
        await wait(500)
        print("visible",store.primaryResultIDs.count,"top drift", panel.frame.maxY - y,"panel", panel.frame,"target",layoutTarget as Any,"screen",screen.visibleFrame)
        print("drag markers",ResultDragRegion.Region.visible.count, "shown", presentation.isPresented, panel.isKeyWindow)
        probe.phase("arrows")
        var moves = 0
        let resultOrder = store.primaryResultIDs
        for i in 0..<90 {
            let down = i < 60, repeating = i != 0 && i != 60
            if editorProbe {
                guard acceptsInput() else { exit(1) }
                let text = String(UnicodeScalar(down ? NSDownArrowFunctionKey : NSUpArrowFunctionKey)!)
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, characters: text, charactersIgnoringModifiers: text,
                    isARepeat: repeating, keyCode: down ? 125 : 126)!
                NSApp.postEvent(event, atStart: false)
            } else { store.moveSelection(down ? 1 : -1, isRepeat: repeating) }
            await wait(30)
            let index = down ? i + 1 : 119 - i
            if resultOrder.indices.contains(index), store.selection == resultOrder[index],
               store.repeatingSelection == repeating, acceptsInput() { moves += 1 }
        }
        print("correct moves and repeat state", moves, "editor events", editorProbe)
        await wait(300)
        probe.phase("capture")
        func selectionVisible() -> Bool {
            ResultDragRegion.Region.visible.allObjects.contains { region in
                guard case let .url(url) = region.payload, url.path == store.selection else { return false }
                return region.window === panel && region.visibleRect.contains(NSPoint(x: region.bounds.midX, y: region.bounds.midY))
            }
        }
        var passed = editingValid && moves == 90 && hasEditor && misses == 0 && store.primaryResultIDs.count == 200 && abs(panel.frame.maxY - y) < 1 && selectionVisible()
        print("selected visible",selectionVisible())
        probe.capture(panel,"results")
        panel.appearance = NSAppearance(named: .darkAqua)
        store.splitPreview = true
        await wait(600)
        passed = passed && selectionVisible()
        print("split visible",selectionVisible())
        probe.capture(panel,"split")
        probe.phase("preview")
        func displayedText(_ view: NSView?) -> String? {
            guard let view else { return nil }
            if let text = view as? NSTextView, !text.isFieldEditor { return text.string }
            return view.subviews.lazy.compactMap { displayedText($0) }.first
        }
        func hasCurrentText() -> Bool {
            guard let url = store.selectedPreviewItem?.url, quickPreview.request?.url == url,
                  let expected = try? String(contentsOf: url, encoding: .utf8) else { return false }
            return displayedText(quickPreview.window?.contentView) == expected
        }
        let previewStart = CACurrentMediaTime()
        probe.last = previewStart
        toggleFilePreview()
        let invocation = (CACurrentMediaTime()-previewStart)*1000
        for _ in 0..<80 {
            if hasCurrentText() { break }
            await wait(10)
        }
        print("preview invocation and ready ms", invocation, (CACurrentMediaTime()-previewStart)*1000)
        passed = passed && hasCurrentText()
        await wait(440)
        let switchStart = probe.ticks.count
        for _ in 0..<10 { store.movePreviewSelection(1); await wait(70) }
        await wait(280)
        let current = hasCurrentText()
        let dismissStart = probe.ticks.count
        quickPreview.dismiss(); await wait(300)
        let cleared = quickPreview.request == nil && displayedText(quickPreview.window?.contentView) == nil
        print("preview latest and cleared", current, cleared)
        passed = passed && current && cleared
        let appsStart = probe.ticks.count
        if !presentation.isPresented { showSearch(continuingFlow: true) }
        store.query = ""; store.mode = .apps
        await wait(550)
        // Keep the combined sample and also report the individual steps.
        // Building the Apps grid after dismissing a preview can dominate it.
        probe.report("preview-open", Array(probe.ticks[..<switchStart]))
        probe.report("preview-navigate", Array(probe.ticks[switchStart..<dismissStart]))
        probe.report("preview-dismiss", Array(probe.ticks[dismissStart..<appsStart]))
        probe.report("preview-to-apps", Array(probe.ticks[appsStart...]))
        probe.phase("app-browser")
        for _ in 0..<8 { store.appLibrary.listView.toggle(); await wait(220) }
        probe.phase("capture")
        probe.capture(panel, "apps")
        let library = store.appLibrary
        let order = library.orderedCategoryIDs
        func views(_ view: NSView) -> [AppLibraryDragSource.SourceView] {
            if let source = view as? AppLibraryDragSource.SourceView { return [source] }
            return view.subviews.flatMap { views($0) }
        }
        func event(_ type: NSEvent.EventType, _ view: NSView) -> NSEvent {
            let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        if !presentation.isPresented { showSearch(continuingFlow: true); await wait(350) }
        let sources = views(panel.contentView!)
        if let a = sources.first(where: { $0.payload == "han-category:" + order[0] }),
           let b = sources.first(where: { $0.payload == "han-category:" + order[2] }) {
            print("app frame",panel.frame,"target",layoutTarget as Any,"key",panel.isKeyWindow, "shown",presentation.isPresented)
            print("drop bounds",a.convert(a.bounds,to:nil),b.convert(b.bounds,to:nil), "visible", b.visibleRect)
            guard panel.isVisible, presentation.isPresented,
                  a.bounds.intersects(a.visibleRect), b.bounds.intersects(b.visibleRect) else {
                print("INVALID RUN: test interrupted or category not on screen")
                fflush(stdout); exit(2)
            }
            probe.phase("drag")
            for cancel in [true,false] {
                a.mouseDown(with: event(.leftMouseDown, a))
                a.mouseDragged(with: event(.leftMouseDragged,b)); await wait(250)
                if cancel { a.clearDrag() } else { a.mouseUp(with: event(.leftMouseUp,b)) }
                await wait(300)
                let correct = cancel ? library.orderedCategoryIDs == order : library.orderedCategoryIDs[2] == order[0]
                print("drag", cancel ? "cancel" : "commit", correct)
                passed = passed && correct
            }
        } else { passed = false; print("NO DRAG TARGETS", sources.count) }
        probe.phase("done")
        link.invalidate()
        hideSearch(animated:false)
        await wait(500)
        let clip = Probe.root.appendingPathComponent("Fixture.mp4")
        if FileManager.default.fileExists(atPath: clip.path) {
            var failed = false
            store.subtitlePlayback.play(clip, milliseconds: 1400) { failed = true }
            for _ in 0..<80 {
                if failed || NSApp.windows.contains(where: { $0.isVisible && $0.contentView is AVPlayerView }) { break }
                await wait(50)
            }
            let video = NSApp.windows.first { $0.isVisible && $0.contentView is AVPlayerView }
            let player = (video?.contentView as? AVPlayerView)?.player
            let t = player?.currentTime().seconds ?? -1
            for _ in 0..<50 {
                if (player?.currentTime().seconds ?? -1) > t + 0.1 { break }
                await wait(50)
            }
            print("playback rate",player?.rate ?? -1,"status",player?.timeControlStatus.rawValue ?? -1, player?.reasonForWaitingToPlay?.rawValue ?? "")
            let t2 = player?.currentTime().seconds ?? -1
            video?.close()
            let played = !failed && t >= 1.39 && t < 1.9 && t2 > t
            print("subtitle seek and play", played, t, t2)
            passed = passed && played
            store.subtitlePlayback.play(clip, milliseconds: 60000) { failed = true }
            await wait(400)
            print("invalid cue rejected",failed)
            passed = passed && failed
        }
        var before = rusage(), after = rusage()
        let seconds = max(5, Int(ProcessInfo.processInfo.environment["HAN_IDLE_SECONDS"] ?? "5") ?? 5)
        getrusage(RUSAGE_SELF, &before); await wait(seconds * 1000); getrusage(RUSAGE_SELF, &after)
        func use(_ r: rusage) -> Double { Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec)/1e6 }
        print("idle seconds", seconds, "cpu %", (use(after)-use(before))*100 / Double(seconds),"max RSS MiB",Double(after.ru_maxrss)/1048576)
        fflush(stdout)
        if !passed { exit(1) }
        NSApp.terminate(nil)
    }
}
