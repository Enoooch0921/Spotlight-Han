import SwiftUI
import AppKit
import QuartzCore

/// One small motion vocabulary for the launcher; text and numeric results remain immediate.
enum LauncherMotion {
    static let showDuration = 0.16
    static let hideDuration = 0.12
    static let reducedFadeDuration = 0.10
    static let unfold: Animation = .spring(duration: 0.20, bounce: 0.02)
    static let fold: Animation = .timingCurve(0.23, 1, 0.32, 1, duration: hideDuration)
    static let categoryTravel: Animation = .spring(duration: 0.20, bounce: 0.03)
    static let categoryRelease: Animation = .spring(duration: 0.20, bounce: 0.06)
    static let resizeDuration = 0.18
    static let collapseDuration = 0.10
    // The button, underline, content and window use the same exit beat.
    // Keep this independent of the input debounce and the full launcher fade.
    static let categoryDismissDuration = 0.09
    static let categoryDismiss = Animation.timingCurve(0.16, 0.82, 0.34, 1, duration: categoryDismissDuration)
    static let pressDuration = 0.08
    static let releaseDuration = 0.16
    static let selectionDuration = 0.12
    static let landingDuration = 0.22
    static let hover = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.09)
    static let results = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.12)
    static let landing = Animation.spring(duration: landingDuration, bounce: 0)
    static let headerScale: CGFloat = 0.985
    static let travel: CGFloat = 8
    static let hoverOpacity = 0.055
    static func feedback(enabled: Bool, pressed: Bool) -> Animation? {
        enabled ? .timingCurve(0.23, 1, 0.32, 1, duration: pressed ? pressDuration : releaseDuration) : nil
    }
    static func opacity(enabled: Bool, reduceMotion: Bool) -> Animation? {
        enabled ? .easeOut(duration: reduceMotion ? pressDuration : releaseDuration) : nil
    }
    static func selection(enabled: Bool, reduceMotion: Bool) -> Animation? {
        // An interrupted selection keeps its velocity toward the newest target.
        enabled && !reduceMotion ? .spring(duration: selectionDuration, bounce: 0) : nil
    }
    @MainActor static func structure(enabled: Bool) -> Animation? {
        enabled ? .timingCurve(0.23, 1, 0.32, 1, duration: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? pressDuration : resizeDuration) : nil
    }
    @MainActor static func collapseContent(enabled: Bool) -> Animation? {
        enabled ? .easeOut(duration: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.07 : collapseDuration) : nil
    }
    @MainActor static func collapseCategory(enabled: Bool) -> Animation? {
        guard enabled else { return nil }
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeOut(duration: 0.07) : categoryDismiss
    }
    @MainActor static func animation(enabled: Bool) -> Animation? {
        enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .timingCurve(0.23, 1, 0.32, 1, duration: showDuration) : nil
    }
    @MainActor static func perform(duration: Double, changes: () -> Void, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            changes()
        } completionHandler: { completion?() }
    }
}
