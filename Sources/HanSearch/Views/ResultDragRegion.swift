import SwiftUI
import AppKit

/// A row marker lets the panel begin a native drag without taking clicks,
/// contextual menus or accessibility focus away from the SwiftUI result.
struct ResultDragRegion: NSViewRepresentable {
    let payload: SearchResultDrag
    let isCurrent: @MainActor () -> Bool
    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) { view.source = self }
    static func dismantleNSView(_ view: Region, coordinator: ()) { view.source = nil }

    final class Region: NSView, NSDraggingSource {
        static let visible = NSHashTable<Region>.weakObjects()
        var source: ResultDragRegion?
        var payload: SearchResultDrag? { source?.payload }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { Self.visible.remove(self) } else { Self.visible.add(self) }
        }
        static func at(_ point: NSPoint, in window: NSWindow) -> Region? {
            visible.allObjects.first { $0.contains(point, in: window) }
        }
        private func contains(_ point: NSPoint, in window: NSWindow) -> Bool {
            guard self.window === window, !isHiddenOrHasHiddenAncestor else { return false }
            let local = convert(point, from: nil)
            return bounds.contains(local) && visibleRect.contains(local)
        }
        // The pointer can stay down across a query edit, a source disconnect
        // or a row being recycled. Check both the original and current row.
        func accepts(_ original: ResultDragRegion, at origin: NSPoint, in window: NSWindow) -> Bool {
            guard contains(origin, in: window), let source else { return false }
            return source.payload == original.payload && original.isCurrent() && source.isCurrent()
        }
        func beginDrag(_ payload: SearchResultDrag, with event: NSEvent) {
            let item = payload.draggingItem()
            let point = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(origin: point, size: NSSize(width: 40, height: 40)), contents: payload.icon)
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }
    }
}

/// Only the leading search icon acts as the launcher’s move handle.
struct LauncherMoveHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}

    final class Handle: NSView {
        private var grabOffset = NSPoint.zero
        private var dragging = false
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: dragging ? .closedHand : .openHand)
        }
        override func mouseDown(with event: NSEvent) {
            grabOffset = event.locationInWindow
            dragging = true
            NSCursor.closedHand.push()
        }
        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(NSPoint(x: pointer.x - grabOffset.x, y: pointer.y - grabOffset.y))
        }
        override func mouseUp(with event: NSEvent) {
            guard dragging else { return }
            dragging = false
            NSCursor.pop()
            (window as? LauncherPanel)?.didFinishMoving?()
        }
    }
}
