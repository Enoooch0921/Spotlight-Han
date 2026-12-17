import SwiftUI

struct OnboardingToolsPage: View {
    let settings: (SettingsPage) -> Void
    @Environment(\.launcherMotionEnabled) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    private struct Example: Identifiable {
        let id: Int
        let symbol: String
        let kind: String
        let query: String
        let result: String
    }
    private let examples = [
        Example(id: 0, symbol: "plus.forwardslash.minus", kind: "計算", query: "36 * 24", result: "864"),
        Example(id: 1, symbol: "ruler", kind: "單位", query: "10 cm in inch", result: "3.94 in"),
        Example(id: 2, symbol: "dollarsign.arrow.circlepath", kind: "匯率", query: "3000nt = 馬來西亞", result: "TWD → MYR"),
        Example(id: 3, symbol: "calendar.badge.plus", kind: "行程", query: "cal ⇥ 明天下午3點開會", result: "開會 · 明天 15:00"),
        Example(id: 4, symbol: "character.bubble", kind: "翻譯", query: "hello", result: "你好"),
        Example(id: 5, symbol: "app.badge", kind: "縮寫", query: "jsj／ㄐㄙㄐ", result: "計算機")
    ]

    var body: some View {
        VStack(spacing: 18) {
            OnboardingPanel {
                VStack(spacing: 0) {
                    ForEach(examples) { example in
                        row(example)
                            .opacity(example.id < shown ? 1 : 0)
                            .offset(y: example.id < shown || !moves ? 0 : 6)
                        if example.id != examples.last?.id { Divider().padding(.leading, 56) }
                    }
                }.padding(.vertical, 4)
            }
        }
        .task {
            guard moves else { shown = examples.count; return }
            for index in 1...examples.count {
                try? await Task.sleep(for: .milliseconds(index == 1 ? 120 : 60))
                withAnimation(HanControlMotion.content) { shown = index }
            }
        }
    }

    private var moves: Bool { HanControlMotion.allowed(motion, reduceMotion) }

    private func row(_ example: Example) -> some View {
        HStack(spacing: 14) {
            HanIconBadge(symbol: example.symbol, size: 26)
            Text(L.text(example.kind)).font(.callout).foregroundStyle(.secondary).frame(width: L.language.locale.identifier.hasPrefix("zh") ? 44 : 96, alignment: .leading)
            Text(example.query)
                .font(.system(.body, design: .monospaced).weight(.medium))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .textSelection(.enabled)
            Spacer(minLength: 8)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
            Text(example.result).font(.body.weight(.semibold))
                .frame(minWidth: 110, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
    }
}
