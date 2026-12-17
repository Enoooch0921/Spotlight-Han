import AppKit
import HanSearchCore

@main struct ResultDragChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        for source in SystemSourceApp.allCases {
            // Some OS installations omit optional apps. Notes is a required fixture on macOS CI.
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.rawValue)
            if installed != nil || source == .notes {
                let icon = await AppIconCache.shared.resolve(for: source)
                precondition(icon?.isValid == true && icon === AppIconCache.shared.cached(for: source))
            }
        }
        precondition(SystemSettingsCatalog.results(query: "wifi").first?.sourceApp == .settings)
        let title = "../會議:紀錄"
        let body = "第一段 🗒️\n" + String(repeating: "背景資訊\n", count: 90) + "软体测试\n決議留在最後一行。"
        var scan = NotesReadState(identifiers: ["a", "b", "c"])
        scan.receive(id: "a", title: title, text: body, isTruncated: false)
        scan.receive(id: "b", title: "只有標題", text: "", isTruncated: true)
        scan.skip(id: "c", protected: true)
        for mode in [SearchMode.all, .notes] {
            let result = try PersonalRecord.search(scan.records, query: "軟體", mode: mode).first!
            precondition(result.subtitle != body && result.sourceApp == .notes)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let provider = SearchResultDrag(result)!.draggingItem().item as! NSFilePromiseProvider
            precondition(board.writeObjects([provider]))
            precondition(board.string(forType: .string) == body)
            precondition(board.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil))
            let delegate = provider.delegate!
            let filename = delegate.filePromiseProvider(provider, fileNameForType: provider.fileType)
            precondition(filename == "會議 紀錄.txt")
            let dest = directory.appendingPathComponent(filename)
            if mode == .all {
                try await write(provider, to: dest)
                let stored = try Data(contentsOf: dest)
                precondition(stored == Data(body.utf8))
            } else {
                do { try await write(provider, to: dest); preconditionFailure("overwrote existing file") }
                catch { let stored = try Data(contentsOf: dest); precondition(stored == Data(body.utf8)) }
            }
        }
        let partial = try PersonalRecord.search(scan.records, query: "只有標題", mode: .notes).first!
        guard case let .text(_, value, _, .notes) = SearchResultDrag(partial) else { preconditionFailure() }
        precondition(value == "只有標題" && scan.records.count == 2)
        let calculator = QuickProvider.results(query: "24+18").first { $0.id == "quick:calculator" }!
        guard case let .text(_, answer, _, nil) = SearchResultDrag(calculator) else { preconditionFailure() }
        precondition(answer == "42")

        let screens = [
            NSRect(x: 0, y: 82, width: 2560, height: 1328),
            NSRect(x: 0, y: 24, width: 1728, height: 1033),
            NSRect(x: -1920, y: -120, width: 1920, height: 1056),
            NSRect(x: 1728, y: -720, width: 1365, height: 744),
            NSRect(x: -690, y: 1120, width: 640, height: 900)
        ]
        for screen in screens {
            for scale: CGFloat in [1, 2] {
                let small = LauncherPlacement.frame(visible: screen, scale: scale, anchor: nil, desiredHeight: 104)
                precondition(screen.contains(small) && abs(screen.midX - small.midX) <= 0.5)
                precondition((small.minX * scale).rounded() == small.minX * scale)
                precondition(small.minX == floor(small.minX) && small.minY == floor(small.minY))
                for size: CGFloat in [104, 252, 416, 585, 630, 738] {
                    let frame = LauncherPlacement.frame(visible: screen, scale: scale, anchor: small, desiredHeight: size)
                    precondition(screen.contains(frame) && frame.maxY == small.maxY && frame.minX == small.minX)
                    precondition(frame.minY >= screen.minY + 16 && frame.height <= size)
                }
                for dx: CGFloat in [-4000, 4000] {
                    for dy: CGFloat in [-4000, 4000] {
                        let last = small.offsetBy(dx: dx, dy: dy)
                        let restored = LauncherPlacement.frame(visible: screen, scale: scale, anchor: last, desiredHeight: 630)
                        precondition(screen.contains(restored) && restored.height >= 104)
                    }
                }
            }
        }
        print("PASS: launcher geometry on five simulated displays, two scales, integral initial origin, stable top, offscreen recovery")

        let cache = AppIconCache()
        let path = directory.appendingPathComponent("synthetic.txt").path
        let resolved = await cache.resolve(path)
        precondition(resolved?.isValid == true && resolved === cache.cached(path))
        let obsolete = Task { @MainActor in await cache.resolve(path + ".cancelled") }
        obsolete.cancel()
        let cancelled = await obsolete.value
        precondition(cancelled == nil && cache.cached(path + ".cancelled") == nil)
        print("PASS: background icon lookup, reuse and cancellation")

        let panel = LauncherPanel(contentRect: NSRect(x: 50, y: 150, width: 350, height: 140),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        precondition(!panel.isMovable && !panel.isMovableByWindowBackground)
        precondition(!panel.isOutsideClick(in: panel, at: NSPoint(x: 100, y: 60)))
        for margin in [NSPoint(x: 10, y: 60), NSPoint(x: 340, y: 60),
                       NSPoint(x: 100, y: 10), NSPoint(x: 100, y: 130)] {
            precondition(panel.isOutsideClick(in: panel, at: margin))
        }
        let other = NSWindow(contentRect: panel.frame, styleMask: .titled, backing: .buffered, defer: false)
        let preview = NSPanel(contentRect: panel.frame, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        // AppKit's canBecomeMain is false until a titled window is ordered in.
        other.alphaValue = 0
        other.orderFrontRegardless()
        precondition(panel.isOutsideClick(in: other, at: .zero))
        other.orderOut(nil)
        precondition(!panel.isOutsideClick(in: preview, at: .zero))
        precondition(!panel.isOutsideClick(in: nil, at: .zero))
        print("PASS: launcher content, shadow margins, independent window, preview and menu events")
        let root = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        panel.contentView = root
        let top = ResultDragRegion.Region(frame: NSRect(x: 10, y: 80, width: 300, height: 44))
        let bottom = ResultDragRegion.Region(frame: NSRect(x: 10, y: 20, width: 300, height: 44))
        root.addSubview(top); root.addSubview(bottom)
        precondition(ResultDragRegion.Region.at(NSPoint(x: 150, y: 98), in: panel) === top)
        precondition(ResultDragRegion.Region.at(NSPoint(x: 255, y: 30), in: panel) === bottom)
        precondition(ResultDragRegion.Region.at(NSPoint(x: 255, y: 70), in: panel) == nil)
        let origin = NSPoint(x: 150, y: 98)
        let initial = ResultDragRegion(payload: .url(URL(fileURLWithPath: path)), isCurrent: { true })
        top.source = initial
        precondition(top.accepts(initial, at: origin, in: panel))
        precondition(!top.accepts(initial, at: origin, in: other))
        precondition(!top.accepts(initial, at: NSPoint(x: 150, y: 30), in: panel))
        top.isHidden = true
        precondition(!top.accepts(initial, at: origin, in: panel))
        top.isHidden = false
        let staleSource = ResultDragRegion(payload: initial.payload, isCurrent: { false })
        precondition(!top.accepts(staleSource, at: origin, in: panel))
        top.source = staleSource
        precondition(!top.accepts(initial, at: origin, in: panel))
        let note = ResultDragRegion(payload: SearchResultDrag(partial)!, isCurrent: { true })
        top.source = note
        precondition(!top.accepts(initial, at: origin, in: panel))
        precondition(top.accepts(note, at: origin, in: panel))
        top.removeFromSuperview()
        precondition(!top.accepts(note, at: origin, in: panel))
        print("PASS: drag rejects stale, replaced, hidden, detached and moved results before publishing a payload")
        print("PASS: All/Notes full text, external text and file-promise types, UTF-8 contents, safe filenames, collision, title-only/locked notes, copyable results, stationary panel and row hit boundaries")
    }

    private static func write(_ provider: NSFilePromiseProvider, to url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            provider.delegate!.filePromiseProvider(provider, writePromiseTo: url) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }
}
