import SwiftUI

/// Shared motion for onboarding and settings controls.
/// Press is quick and firm; release settles with a light spring so taps feel responsive
/// without lagging behind the pointer. All motion turns off with the app's motion
/// setting or the system's Reduce Motion preference.
enum HanControlMotion {
    static let press = Animation.easeOut(duration: 0.08)
    static let release = Animation.spring(response: 0.32, dampingFraction: 0.62)
    static let hover = Animation.easeOut(duration: 0.14)
    static let content = Animation.spring(response: 0.36, dampingFraction: 0.86)
    static let page = Animation.spring(response: 0.42, dampingFraction: 0.88)

    static func allowed(_ enabled: Bool, _ reduceMotion: Bool) -> Bool { enabled && !reduceMotion }
}

enum HanButtonKind { case primary, secondary, quiet }

struct HanButtonStyle: ButtonStyle {
    var kind: HanButtonKind = .secondary
    var fullWidth = false
    func makeBody(configuration: Configuration) -> some View {
        HanButtonBody(configuration: configuration, kind: kind, fullWidth: fullWidth)
    }
}

private struct HanButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: HanButtonKind
    let fullWidth: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.launcherMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var large: Bool { controlSize == .large || controlSize == .extraLarge }
    private var height: CGFloat { large ? 34 : (controlSize == .small ? 24 : 28) }

    var body: some View {
        let pressed = configuration.isPressed && isEnabled
        let hot = hovering && isEnabled
        let shape = RoundedRectangle(cornerRadius: large ? 9 : 7, style: .continuous)
        let moves = HanControlMotion.allowed(motionEnabled, reduceMotion)
        configuration.label
            .font(large ? .body.weight(.medium) : .callout.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, large ? 18 : 12)
            .frame(minHeight: height)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .foregroundStyle(foreground(hot))
            .background(shape.fill(base))
            .overlay(shape.fill(overlay(hot: hot, pressed: pressed)))
            .overlay(shape.strokeBorder(stroke, lineWidth: 0.5))
            .shadow(color: kind == .primary && isEnabled ? Color.accentColor.opacity(hot ? 0.32 : 0.18) : .clear,
                    radius: hot ? 7 : 4, y: hot ? 3 : 1.5)
            .contentShape(.interaction, shape)
            .scaleEffect(pressed && moves ? 0.965 : 1)
            .opacity(isEnabled ? 1 : 0.42)
            .animation(motionEnabled ? (pressed ? HanControlMotion.press : HanControlMotion.release) : nil, value: pressed)
            .animation(motionEnabled ? HanControlMotion.hover : nil, value: hot)
            .onHover { hovering = $0 }
    }

    private var base: Color {
        switch kind {
        case .primary: return .accentColor
        case .secondary: return Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)
        case .quiet: return .clear
        }
    }
    private func overlay(hot: Bool, pressed: Bool) -> Color {
        switch kind {
        case .primary: return pressed ? Color.black.opacity(0.16) : (hot ? Color.white.opacity(0.10) : .clear)
        case .secondary, .quiet: return Color.primary.opacity(pressed ? 0.10 : (hot ? 0.05 : 0))
        }
    }
    private var stroke: Color {
        switch kind {
        case .primary: return Color.white.opacity(0.14)
        case .secondary: return Color.primary.opacity(0.08)
        case .quiet: return .clear
        }
    }
    private func foreground(_ hot: Bool) -> Color {
        switch kind {
        case .primary: return .white
        case .secondary: return .primary
        case .quiet: return hot ? .primary : .secondary
        }
    }
}

extension ButtonStyle where Self == HanButtonStyle {
    static var hanPrimary: HanButtonStyle { HanButtonStyle(kind: .primary) }
    static var hanSecondary: HanButtonStyle { HanButtonStyle(kind: .secondary) }
    static var hanQuiet: HanButtonStyle { HanButtonStyle(kind: .quiet) }
}

/// A large selectable surface: source tiles, folder chips and checklist rows.
struct HanTileButtonStyle: ButtonStyle {
    var selected = false
    var cornerRadius: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        HanTileBody(configuration: configuration, selected: selected, cornerRadius: cornerRadius)
    }
}

private struct HanTileBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let cornerRadius: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.launcherMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let pressed = configuration.isPressed && isEnabled
        let hot = hovering && isEnabled
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let moves = HanControlMotion.allowed(motionEnabled, reduceMotion)
        configuration.label
            .background(shape.fill(fill(hot: hot, pressed: pressed)))
            .overlay(shape.strokeBorder(selected ? Color.accentColor.opacity(0.75) : Color.primary.opacity(hot ? 0.14 : 0.08),
                                        lineWidth: selected ? 1.5 : 0.5))
            .contentShape(.interaction, shape)
            .focusEffectDisabled()
            .scaleEffect(pressed && moves ? 0.975 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(motionEnabled ? (pressed ? HanControlMotion.press : HanControlMotion.release) : nil, value: pressed)
            .animation(motionEnabled ? HanControlMotion.hover : nil, value: hot)
            .animation(motionEnabled ? HanControlMotion.content : nil, value: selected)
            .onHover { hovering = $0 }
    }

    private func fill(hot: Bool, pressed: Bool) -> Color {
        if selected { return Color.accentColor.opacity(pressed ? 0.20 : (hot ? 0.16 : 0.12)) }
        let base = colorScheme == .dark ? 0.06 : 0.035
        return Color.primary.opacity(base + (pressed ? 0.06 : (hot ? 0.03 : 0)))
    }
}

/// Renders a shortcut such as "⌃⌥Space" as individual keycaps.
struct HanKeycaps: View {
    let text: String
    var size: CGFloat = 15
    private static let modifiers: Set<Character> = ["⌃", "⌥", "⇧", "⌘", "⇥"]
    private var keys: [String] {
        var result: [String] = []
        var rest = ""
        for character in text where !character.isWhitespace || !rest.isEmpty {
            if Self.modifiers.contains(character) && rest.isEmpty { result.append(String(character)) } else { rest.append(character) }
        }
        if !rest.isEmpty { result.append(rest.trimmingCharacters(in: .whitespaces)) }
        return result
    }
    var body: some View {
        HStack(spacing: size * 0.35) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key).font(.system(size: size, weight: .medium, design: .rounded))
                    .frame(minWidth: size * 2.1, minHeight: size * 2.1)
                    .padding(.horizontal, key.count > 1 ? size * 0.55 : 0)
                    .background(.background, in: RoundedRectangle(cornerRadius: size * 0.45, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.45, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                    .shadow(color: .black.opacity(0.10), radius: 0, y: size * 0.1)
                    .shadow(color: .black.opacity(0.06), radius: size * 0.3, y: size * 0.15)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}

/// Small tinted circle with a symbol, used for page and row headers.
struct HanIconBadge: View {
    let symbol: String
    var tint: Color = .accentColor
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

extension View {
    /// Animates rows that appear or disappear inside a settings form.
    func hanFormAnimation<V: Equatable>(_ enabled: Bool, value: V) -> some View {
        animation(enabled ? HanControlMotion.content : nil, value: value)
    }
}
