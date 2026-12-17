import SwiftUI

private struct LauncherMotionEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var launcherMotionEnabled: Bool {
        get { self[LauncherMotionEnabledKey.self] }
        set { self[LauncherMotionEnabledKey.self] = newValue }
    }
}

/// Also accepts the press owned by the AppKit drag overlay. No gesture is added
/// here: buttons retain their activation, cancellation and keyboard semantics.
struct LauncherButtonStyle: ButtonStyle {
    var externalPressed = false
    var prominentPress = false
    var shape = AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    @Environment(\.launcherMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isEnabled && (configuration.isPressed || externalPressed)
        let canTravel = motionEnabled && !reduceMotion
        let pressAnimation = prominentPress && !pressed && canTravel ? LauncherMotion.categoryRelease : LauncherMotion.feedback(enabled: motionEnabled, pressed: pressed)
        configuration.label
            .scaleEffect(pressed && canTravel ? (prominentPress ? 0.94 : 0.97) : 1)
            .animation(pressAnimation, value: pressed)
            .overlay {
                shape.fill(.primary.opacity(pressed ? 0.08 : 0))
                    .animation(pressed ? nil : LauncherMotion.feedback(enabled: motionEnabled, pressed: false), value: pressed)
                    .allowsHitTesting(false)
            }
            // The visual press must not shrink the interaction region and
            // cancel a click near the original circle/row edge.
            .contentShape(.interaction, shape)
    }
}

private struct LauncherSelectionAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct LauncherSelectionBackground: ViewModifier {
    let selection: String?
    let cornerRadius: CGFloat
    let immediate: Bool
    @Environment(\.launcherMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(LauncherSelectionAnchors.self) { anchors in
            GeometryReader { geometry in
                if let selection, let anchor = anchors[selection] {
                    let rect = geometry[anchor]
                    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    shape
                        .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.09))
                        .overlay(shape.strokeBorder(.primary.opacity(colorScheme == .dark ? 0.12 : 0.07), lineWidth: 0.5))
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        // The moving shape is independent of the labels and results.
                        .animation(immediate ? nil : LauncherMotion.selection(enabled: motionEnabled, reduceMotion: reduceMotion), value: rect)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

extension View {
    func launcherSelectionAnchor(_ id: String, active: Bool = true) -> some View {
        anchorPreference(key: LauncherSelectionAnchors.self, value: .bounds) { active ? [id: $0] : [:] }
    }
    func launcherSelectionBackground(_ selection: String?, cornerRadius: CGFloat, immediate: Bool = false) -> some View {
        modifier(LauncherSelectionBackground(selection: selection, cornerRadius: cornerRadius, immediate: immediate))
    }
    @ViewBuilder func launcherGlassIdentity(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26, *) {
            // Keep the material live. Only the content inside it crossfades;
            // a group opacity transition can flatten the sampled backdrop.
            self.glassEffectID(id, in: namespace).glassEffectTransition(.identity)
        } else { self }
    }
}
