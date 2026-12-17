import SwiftUI

/// The welcome page plays a short, looping demo so new users see what Han does
/// before reading anything. Picking an example stops the loop.
struct OnboardingWelcomePage: View {
    @Environment(\.launcherMotionEnabled) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var example = 0
    @State private var typed = 0
    @State private var autoplay = true
    @State private var appeared = false

    private struct Example {
        let chip: String
        let query: String
        let title: String
        let detail: String
        let symbol: String
    }
    private let examples = [
        Example(chip: "繁簡互通", query: "會議記錄", title: "会议记录.docx", detail: "輸入繁體，也能找到簡體檔名。", symbol: "doc.text"),
        Example(chip: "文件內文", query: "台北出差", title: "出差計畫.docx", detail: "下週到台北出差，記得預訂車票與住宿。", symbol: "doc.text.magnifyingglass"),
        Example(chip: "拼音縮寫", query: "jsj", title: "計算機", detail: "輸入拼音首字母就能開啟 App。", symbol: "plus.forwardslash.minus"),
        Example(chip: "注音縮寫", query: "ㄐㄙㄐ", title: "計算機", detail: "注音首符號也可以。", symbol: "plus.forwardslash.minus")
    ]
    private var moves: Bool { HanControlMotion.allowed(motion, reduceMotion) }
    private var current: Example { examples[example] }
    private var shownQuery: String { String(current.query.prefix(typed)) }
    private var resultVisible: Bool { typed >= current.query.count }

    var body: some View {
        VStack(spacing: 28) {
            Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
                .resizable().frame(width: 84, height: 84)
                .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
                .scaleEffect(appeared || !moves ? 1 : 0.85)
                .opacity(appeared || !moves ? 1 : 0)
                .padding(.top, 8)
                .padding(.bottom, -12)
            VStack(spacing: 8) {
                Text(L.text(OnboardingStep.welcome.heading)).font(.system(size: 30, weight: .semibold))
                Text(L.text(OnboardingStep.welcome.subtitle)).font(.title3).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            demo
            HStack(spacing: 8) {
                ForEach(examples.indices, id: \.self) { index in
                    Button { pick(index) } label: {
                        Text(L.text(examples[index].chip)).font(.callout.weight(.medium))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                    }
                    .buttonStyle(HanTileButtonStyle(selected: index == example, cornerRadius: 16))
                }
            }
        }
        .onAppear { withAnimation(moves ? .spring(response: 0.5, dampingFraction: 0.7) : nil) { appeared = true } }
        .task(id: example) { await play() }
    }

    private var demo: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.title3).foregroundStyle(.secondary)
                HStack(spacing: 1) {
                    Text(shownQuery.isEmpty ? " " : shownQuery).font(.system(size: 22, weight: .medium))
                    Rectangle().fill(Color.accentColor).frame(width: 2, height: 24)
                        .opacity(resultVisible ? 0 : 1)
                }
                Spacer()
            }
            .padding(.horizontal, 20).frame(height: 62)
            Divider().padding(.horizontal, 16).opacity(resultVisible ? 1 : 0)
            HStack(spacing: 14) {
                Image(systemName: current.symbol)
                    .font(.system(size: 22, weight: .regular)).foregroundStyle(Color.accentColor)
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HighlightedText(text: current.title, query: current.query).font(.headline)
                    if example == 1 {
                        HighlightedText(text: current.detail, query: current.query).font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text(L.text(current.detail)).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "return").foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(8)
            .opacity(resultVisible ? 1 : 0)
            .offset(y: resultVisible || !moves ? 0 : 6)
        }
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.08), radius: 20, y: 10)
        .animation(moves ? HanControlMotion.content : nil, value: resultVisible)
        .animation(moves ? HanControlMotion.content : nil, value: example)
        .accessibilityElement(children: .combine)
    }

    private func pick(_ index: Int) {
        autoplay = false
        if index == example { typed = current.query.count; return }
        example = index
    }

    /// Types the query, shows the result, then moves to the next example while autoplay is on.
    private func play() async {
        guard moves else { typed = current.query.count; return }
        typed = 0
        try? await Task.sleep(for: .milliseconds(250))
        for count in 1...current.query.count {
            guard !Task.isCancelled else { return }
            typed = count
            try? await Task.sleep(for: .milliseconds(current.query.count > 3 ? 110 : 150))
        }
        guard autoplay else { return }
        try? await Task.sleep(for: .seconds(2.4))
        guard autoplay, !Task.isCancelled else { return }
        example = (example + 1) % examples.count
    }
}
