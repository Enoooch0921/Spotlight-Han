import SwiftUI
import HanSearchCore

struct HighlightedText: View {
    let text: String
    let query: String
    @Environment(\.colorScheme) private var colorScheme
    private var attributed: AttributedString {
        var result = AttributedString(text)
        let tintOpacity = colorScheme == .dark ? 0.32 : 0.20
        for match in SearchHighlight.ranges(in: text, query: query) {
            guard let source = Range(match, in: text),
                  let start = AttributedString.Index(source.lowerBound, within: result),
                  let end = AttributedString.Index(source.upperBound, within: result) else { continue }
            // Inherit the adaptive foreground while tuning highlight tint for dark/light frosted surfaces.
            result[start..<end].backgroundColor = Color.accentColor.opacity(tintOpacity)
            result[start..<end].inlinePresentationIntent = .stronglyEmphasized
        }
        return result
    }
    var body: some View {
        query.isEmpty ? Text(verbatim: text) : Text(attributed)
    }
}
