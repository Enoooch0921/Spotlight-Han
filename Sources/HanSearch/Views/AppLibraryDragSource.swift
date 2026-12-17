import AppKit
import SwiftUI

/// Local drag controls for the borderless launcher. SwiftUI owns the categories;
/// AppKit tracks the pointer without starting a cross-application file drag.
struct AppLibraryDragSource: NSViewRepresentable {
    enum IconPlacement { case category, grid, list }
    let payload: String
    let symbol: String?
    let click: () -> Void
    var acceptsDrop: (([String]) -> Bool)? = nil
    var drop: (([String]) -> Bool)? = nil
    var targeted: ((Bool) -> Void)? = nil
    var pressChanged: ((Bool) -> Void)? = nil
    var dragging: ((Bool) -> Void)? = nil
    var iconPlacement: IconPlacement = .grid
    struct Tile: Equatable {
        let name: String
        let path: String
        let pinned: Bool
        let showsReturn: Bool
    }
    var tile: Tile? = nil
    @Environment(\.launcherMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeNSView(context: Context) -> SourceView { SourceView() }
    func updateNSView(_ view: SourceView, context: Context) {
        view.payload = payload; view.symbol = symbol; view.click = click
        view.acceptsDrop = acceptsDrop; view.drop = drop; view.targeted = targeted
        view.pressChanged = pressChanged; view.dragging = dragging
        view.registerDestination()
        view.configure(tile, placement: iconPlacement)
        view.motionEnabled = motionEnabled; view.reduceMotion = reduceMotion
    }
    static func dismantleNSView(_ view: SourceView, coordinator: ()) { view.clearDrag(); view.configure(nil, placement: .category) }
    final class SourceView: NSView {
        private var item: Tile?
        private var iconTask: Task<Void, Never>?
        private var icon: NSImage?
        func configure(_ tile: Tile?, placement: IconPlacement) {
            guard item != tile || iconPlacement != placement else { return }
            iconPlacement = placement
            let previous = item
            item = tile
            needsDisplay = true
            if previous?.path != tile?.path {
                iconTask?.cancel()
                guard let tile else { icon = nil; return }
                icon = AppIconCache.shared.cached(tile.path)
                if icon == nil {
                    iconTask = Task { [weak self] in
                        if let image = await AppIconCache.shared.resolve(tile.path), !Task.isCancelled, self?.item?.path == tile.path {
                            self?.icon = image
                            self?.needsDisplay = true
                        }
                    }
                }
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let item else { return }
            let list = iconPlacement == .list
            let rect = iconFrame(in: self)
            let image = icon ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            image?.draw(in: rect)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = list ? .natural : .center
            paragraph.lineBreakMode = list ? .byTruncatingTail : .byWordWrapping
            let name = list ? NSRect(x: 52, y: 13, width: max(0, bounds.width - 62 - (item.showsReturn ? 24 : 0) - (item.pinned ? 24 : 0)), height: 18)
                            : NSRect(x: 4, y: bounds.height - 89, width: max(0, bounds.width - 8), height: 29)
            (item.name as NSString).draw(with: name, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [.font: NSFont.systemFont(ofSize: list ? 13 : 11),
                             .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
            if item.pinned {
                let pin = NSImage(systemSymbolName: list ? "pin.fill" : "pin.circle.fill", accessibilityDescription: nil)
                let colors: [NSColor] = list ? [.secondaryLabelColor] : [.secondaryLabelColor, .windowBackgroundColor]
                let symbol = pin?.withSymbolConfiguration(.init(paletteColors: colors))
                symbol?.draw(in: list ? NSRect(x: bounds.width - (item.showsReturn ? 48 : 24), y: 15, width: 14, height: 14)
                          : NSRect(x: rect.maxX - 14, y: rect.minY, width: 14, height: 14))
            }
            if list && item.showsReturn {
                NSImage(systemSymbolName: "return", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor]))?
                    .draw(in: NSRect(x: bounds.width - 24, y: 15, width: 14, height: 14))
            }
        }
        var payload = ""
        var symbol: String?
        var click: (() -> Void)?
        var acceptsDrop: (([String]) -> Bool)?
        var drop: (([String]) -> Bool)?
        var targeted: ((Bool) -> Void)?
        var pressChanged: ((Bool) -> Void)?
        var iconPlacement: IconPlacement = .grid
        var motionEnabled = true
        var reduceMotion = false
        var dragging: ((Bool) -> Void)?
        private static let targets = NSHashTable<SourceView>.weakObjects()
        func registerDestination() {
            if drop != nil { Self.targets.add(self) } else { Self.targets.remove(self) }
        }
        private var pressed = false
        private var origin: NSPoint?
        private var dragged = false
        private weak var hoveredTarget: SourceView?
        private var ghost: DragPreview?
        private var cancellation: NSObjectProtocol?
        private var keyMonitor: Any?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            clearDrag(); origin = event.locationInWindow; setPressed(true)
            // Losing the key window must cancel even a click that has not yet
            // crossed the drag threshold (for example switching apps mid-press).
            if let window {
                cancellation = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.clearDrag() }
                }
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.dragged, event.keyCode == 53 else { return event }
                self.finishDrag(commit: false)
                return nil
            }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let origin else { return }
            if !dragged, hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) < 4 {
                setPressed(bounds.contains(convert(event.locationInWindow, from: nil)))
                return
            }
            setPressed(false)
            if !dragged { dragging?(true) }
            dragged = true
            updateTarget(event.locationInWindow)
            if let root = window?.contentView {
                let point = root.convert(event.locationInWindow, from: nil)
                if ghost == nil {
                    let image = DragPreview()
                    if let symbol {
                        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                            ?? NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                    } else {
                        image.image = AppIconCache.shared.cached(String(payload.dropFirst("han-app:".count)))
                            ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)
                    }
                    image.imageScaling = .scaleProportionallyUpOrDown
                    image.alphaValue = 0.88; image.wantsLayer = true
                    image.layer?.shadowOpacity = 0.22; image.layer?.shadowRadius = 5; image.layer?.shadowOffset = CGSize(width: 0, height: -3)
                     image.setAccessibilityElement(false)
                    root.addSubview(image); ghost = image
                }
                ghost?.frame = NSRect(x: point.x + 8, y: point.y - 22, width: 44, height: 44)
            }
        }
        override func mouseUp(with event: NSEvent) {
            guard origin != nil else { return }
            setPressed(false)
            if dragged {
                updateTarget(event.locationInWindow)
                finishDrag(commit: true)
            } else {
                let activate = bounds.contains(convert(event.locationInWindow, from: nil))
                clearDrag()
                if activate { click?() }
            }
        }
        private func iconFrame(in root: NSView) -> NSRect {
            let side: CGFloat = iconPlacement == .category ? 17 : iconPlacement == .list ? 30 : 44
            let x: CGFloat = iconPlacement == .grid ? (bounds.width - side) / 2 : 10
            let y: CGFloat = iconPlacement == .grid ? (isFlipped ? 9 : bounds.height - 9 - side) : (bounds.height - side) / 2
            return convert(NSRect(x: x, y: y, width: side, height: side), to: root)
        }
        private func finishDrag(commit: Bool) {
            guard let root = ghost?.superview, let image = ghost else { clearDrag(); return }
            let target = hoveredTarget
            let home = iconFrame(in: root)
            let destination = target?.iconFrame(in: root)
            let payload = payload
            let animate = motionEnabled, reduced = reduceMotion
            // Transfer the preview before updating SwiftUI. A successful move
            // can remove this source view; its dismantle must not kill landing.
            ghost = nil
            clearDrag()
            let accepted = commit && (target?.drop?([payload]) == true)
            guard animate, root.window?.isVisible == true else { image.removeFromSuperview(); return }
            let end = accepted ? (destination ?? home) : home
            LauncherMotion.perform(duration: reduced ? LauncherMotion.pressDuration : LauncherMotion.landingDuration, changes: {
                if !reduced { image.animator().frame = end }
                image.animator().alphaValue = 0
            }) { image.removeFromSuperview() }
        }
        private func updateTarget(_ point: NSPoint) {
            func contains(_ target: SourceView) -> Bool {
                guard target !== self, target.window === window, !target.isHiddenOrHasHiddenAncestor else { return false }
                let local = target.convert(point, from: nil)
                return target.bounds.contains(local) && target.visibleRect.contains(local)
            }
            if let hoveredTarget, contains(hoveredTarget) { return }
            let destination = Self.targets.allObjects.first { contains($0) && $0.acceptsDrop?([payload]) == true }
            if hoveredTarget !== destination { hoveredTarget?.targeted?(false); hoveredTarget = destination; destination?.targeted?(true) }
        }
        func clearDrag() {
            setPressed(false)
            if dragged { dragging?(false) }
            hoveredTarget?.targeted?(false); hoveredTarget = nil
            ghost?.removeFromSuperview(); ghost = nil; origin = nil; dragged = false
            if let cancellation { NotificationCenter.default.removeObserver(cancellation); self.cancellation = nil }
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        }
        private func setPressed(_ value: Bool) {
            guard pressed != value else { return }
            pressed = value; pressChanged?(value)
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { clearDrag() } }
    }
    private final class DragPreview: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
