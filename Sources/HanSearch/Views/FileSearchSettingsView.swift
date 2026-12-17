import SwiftUI

private enum FileSettingsTab: String, CaseIterable, Identifiable {
    case folders = "資料夾", recognition = "文字辨識", advanced = "進階"
    var id: String { rawValue }
}

struct FileSearchSettingsView: View {
    @ObservedObject var store: SearchStore
    @State private var tab: FileSettingsTab = .folders
    var body: some View {
        VStack(spacing: 0) {
            Picker(L.text("檔案與索引設定分類"), selection: $tab) {
                ForEach(FileSettingsTab.allCases) { item in Text(L.text(item.rawValue)).tag(item) }
            }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("file-index-settings-tabs")
                .frame(maxWidth: 360)
                .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 4)
            Group {
                switch tab {
                case .folders: FileIndexScopesView(store: store)
                case .recognition: OCRIndexStatusView(store: store)
                case .advanced: DocumentIndexSettingsView(store: store)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
