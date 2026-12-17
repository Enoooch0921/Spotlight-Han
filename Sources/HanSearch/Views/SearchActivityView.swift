import SwiftUI

/// Shares the status line's existing height so a slower query doesn't resize the results.
struct SearchActivityView: View {
    @ObservedObject var store: SearchStore
    private var phase: String {
        if store.verifyingDocumentContents {
            return L.format("核對內文 %@／%@ 份", String(store.documentVerificationCompleted), String(store.documentVerificationTotal))
        }
        return L.text(store.searchPhase.isEmpty ? "正在搜尋…" : store.searchPhase)
    }
    var body: some View {
        HStack(spacing: 6) {
            if store.verifyingDocumentContents {
                ProgressView(value: Double(store.documentVerificationCompleted), total: Double(max(1, store.documentVerificationTotal)))
                    .progressViewStyle(.linear).frame(width: 40)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(phase).font(.system(size: 11)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .help(phase)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.text("正在搜尋…"))
        .accessibilityValue(phase)
    }
}
