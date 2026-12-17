import SwiftUI

/// A row with a status mark, used where onboarding reports what is set up.
struct OnboardingStatusMark: View {
    let done: Bool
    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(done ? Color.green : Color.secondary.opacity(0.6))
            .contentTransition(.symbolEffect(.replace))
    }
}

/// A short, quiet hint line. Use at most one per page.
struct OnboardingHint: View {
    let text: String
    var symbol = "lock"
    var body: some View {
        Label(L.text(text), systemImage: symbol)
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A rounded panel matching the onboarding tiles.
struct OnboardingPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
    }
}
