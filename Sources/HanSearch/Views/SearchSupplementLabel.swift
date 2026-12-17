import SwiftUI
import HanSearchCore

struct SearchSupplementLabel: View {
    let match: SearchSupplement
    private var reason: String {
        switch match.kind {
        case .zhuyinKeyboard: return "注音鍵位：%@"
        case .taiwanVocabulary: return "常用詞補充：%@"
        case .custom: return "自訂同義詞：%@"
        case .spelling: return "可能的拼寫：%@"
        case .homophone: return "同音字：%@"
        }
    }
    var body: some View {
        Label(L.format(reason, match.displayQuery), systemImage: match.kind == .zhuyinKeyboard ? "keyboard" : "character.book.closed")
            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
    }
}
