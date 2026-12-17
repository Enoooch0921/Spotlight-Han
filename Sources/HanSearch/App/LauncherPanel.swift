import AppKit

/// Coordinate calculations stay in AppKit points, including screens to the
/// left of or below the main display. Round only the final edges to pixels.
enum LauncherPlacement {
    static let width: CGFloat = 772
    static func frame(visible: CGRect, scale: CGFloat, anchor: CGRect?, desiredHeight: CGFloat) -> CGRect {
        let pixels = max(1, scale)
        func snap(_ value: CGFloat) -> CGFloat { (value * pixels).rounded() / pixels }
        let w = min(width, visible.width)
        // AppKit can round an offscreen window's origin down to whole points
        // when ordering it in, even on a 2x display. Start on that same grid
        // so the first resize uses the same anchor as the visible panel.
        let left = anchor.map { snap($0.minX) } ?? floor(visible.midX - w / 2)
        let x = min(visible.maxX - w, max(visible.minX, left))
        let bottom = visible.minY + min(16, max(0, visible.height - 104))
        let preferred = visible.maxY - visible.height * 0.24
        let top = min(visible.maxY, max(bottom + min(visible.height, 104), anchor.map { snap($0.maxY) } ?? floor(preferred)))
        let height = min(top - bottom, snap(desiredHeight))
        return CGRect(x: x, y: top - height, width: w, height: height)
    }
}

final class LauncherPanel: NSPanel {
    // Keep the transparent shadow margins out of the launcher's hit area.
    static let horizontalMargin: CGFloat = 24
    static let topMargin: CGFloat = 18
    static let bottomMargin: CGFloat = 26

    // A direct setFrame leaves an earlier animator() resize running. Retarget
    // the same property even if the new height matches this frame exactly.
    func setLauncherFrameImmediately(_ frame: NSRect, display: Bool = false) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().setFrame(frame, display: display)
        }
    }

    func isOutsideClick(in target: NSWindow?, at point: NSPoint) -> Bool {
        if target === self {
            let bounds = NSRect(origin: .zero, size: frame.size)
            let content = NSRect(x: Self.horizontalMargin, y: Self.bottomMargin,
                                 width: bounds.width - 2 * Self.horizontalMargin,
                                 height: bounds.height - Self.topMargin - Self.bottomMargin)
            return !content.contains(point)
        }
        // Keep menus, popovers, child windows, sheets and Quick Preview interactive.
        guard let target, target.parent == nil, !target.isSheet, !(target is NSPanel) else { return false }
        return target.canBecomeMain
    }

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        // AppKit can start a server-side window move before a result row
        // crosses the system drag threshold. Only the search icon may move us.
        isMovableByWindowBackground = false
        isMovable = false
    }

    var didFinishMoving: (() -> Void)?
    var command: ((String) -> Bool)?
    var dismiss: (() -> Void)?
    private weak var dragRegion: ResultDragRegion.Region?
    private var dragSource: ResultDragRegion?
    private var dragOrigin = NSPoint.zero

    func cancelPendingResultDrag() {
        dragRegion = nil
        dragSource = nil
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            dragOrigin = event.locationInWindow
            dragRegion = ResultDragRegion.Region.at(dragOrigin, in: self)
            dragSource = dragRegion?.source
        case .leftMouseDragged:
            if let original = dragSource, hypot(event.locationInWindow.x - dragOrigin.x, event.locationInWindow.y - dragOrigin.y) >= 4 {
                let region = dragRegion
                cancelPendingResultDrag()
                guard let region, region.accepts(original, at: dragOrigin, in: self) else { return }
                region.beginDrag(original.payload, with: event)
                return
            }
        case .leftMouseUp:
            cancelPendingResultDrag()
        default: break
        }
        super.sendEvent(event)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, let key = event.charactersIgnoringModifiers, command?(key) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func cancelOperation(_ sender: Any?) { if let dismiss { dismiss() } else { orderOut(nil) } }
}
