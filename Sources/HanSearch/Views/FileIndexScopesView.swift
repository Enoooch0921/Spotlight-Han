import SwiftUI
import HanSearchCore

/// One page for both indexes: each section shows its status, its folders and how to add more.
struct FileIndexScopesView: View {
    @ObservedObject var store: SearchStore
    @State private var commonExpanded = false
    private var hasScopes: Bool { !store.catalogRoots.isEmpty || !store.documentIndexRoots.isEmpty }

    var body: some View {
        Form {
            Section {
                IndexStatusRow(title: "檔名與影片", symbol: "folder", count: store.catalogCount,
                               hasScope: !store.catalogRoots.isEmpty, health: store.sourceHealth[.names])
                if store.catalogRefreshing { ProgressView(L.text(store.catalogStatus)).controlSize(.small) }
                if store.sourceHealth[.names]?.phase == .failed { Text(L.text(store.catalogStatus)).font(.callout).foregroundStyle(.red) }
                ForEach(store.catalogRoots, id: \.path) { root in
                    IndexScopeFolderRow(url: root, unavailable: false) { store.removeRoot(root) }.disabled(store.catalogRefreshing)
                }
                ForEach(store.unavailableCatalogRoots, id: \.path) { root in
                    IndexScopeFolderRow(url: root, unavailable: true) { store.removeRoot(root) }.disabled(store.catalogRefreshing)
                }
                Button(L.text("選擇檔名搜尋範圍…")) { store.chooseCatalogFolder() }.disabled(store.catalogRefreshing)
            }
            Section {
                IndexStatusRow(title: "文件與圖片內容", symbol: "doc.text.magnifyingglass", count: store.indexSnapshot.searchable,
                               hasScope: !store.documentIndexRoots.isEmpty, health: store.sourceHealth[.contents])
                if store.indexing { OCRFileProgressView(store: store) }
                if store.sourceHealth[.contents]?.phase == .failed { Text(L.text(store.indexNotice)).font(.callout).foregroundStyle(.red) }
                ForEach(store.documentRoots, id: \.path) { root in
                    IndexScopeFolderRow(url: root, unavailable: false) { store.removeDocumentRoot(root) }.disabled(store.indexing)
                }
                ForEach(store.unavailableDocumentRoots, id: \.path) { root in
                    IndexScopeFolderRow(url: root, unavailable: true) { store.removeDocumentRoot(root) }.disabled(store.indexing)
                }
                Button(L.text("加入文件資料夾…")) { store.chooseFolder() }.disabled(store.indexing)
            }
            Section {
                DisclosureGroup(L.text("加入常用資料夾與 iCloud"), isExpanded: $commonExpanded) {
                    CommonSearchFoldersView(store: store, compact: true).padding(.vertical, 4)
                }
            }
            if hasScopes {
                Section {
                    HStack {
                        Button(L.text("更新搜尋索引")) {
                            if !store.catalogRoots.isEmpty { store.refreshCatalog() }
                            if !store.documentIndexRoots.isEmpty { store.rebuildIndex() }
                        }.disabled(store.indexing || store.catalogRefreshing)
                        Spacer()
                        if !store.documentIndexRoots.isEmpty {
                            Button(L.text(store.indexPaused ? "繼續文件索引" : "暫停文件索引")) {
                                if store.indexPaused { store.rebuildIndex() } else { store.pauseDocumentIndex() }
                            }.disabled(store.indexPaused && store.indexing)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .hanFormAnimation(store.motionEnabled, value: store.catalogRoots.count + store.documentRoots.count)
        .hanFormAnimation(store.motionEnabled, value: store.indexing)
        .hanFormAnimation(store.motionEnabled, value: commonExpanded)
    }
}

private struct IndexStatusRow: View {
    let title: String
    let symbol: String
    let count: Int
    let hasScope: Bool
    let health: SourceHealth?
    var body: some View {
        HStack(spacing: 12) {
            HanIconBadge(symbol: symbol, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(L.text(title)).font(.headline)
                Text(hasScope ? L.format("已收錄 %@ 筆可搜尋資料", String(count)) : L.text("尚未選擇搜尋範圍"))
                    .font(.callout).foregroundStyle(.secondary).contentTransition(.numericText())
            }
            Spacer(minLength: 12)
            if hasScope {
                TimelineView(.periodic(from: Date(), by: 30)) { context in SourceHealthView(health: health, now: context.date, compact: true) }
            }
        }.padding(.vertical, 2)
    }
}

private struct IndexScopeFolderRow: View {
    let url: URL
    let unavailable: Bool
    let remove: (() -> Void)?
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: unavailable ? "folder.badge.questionmark" : "folder").foregroundStyle(unavailable ? Color.orange : Color.secondary)
                .frame(width: 30)
            Text(url.lastPathComponent)
            if unavailable { Text(L.text("需要重新授權")).font(.callout).foregroundStyle(.orange) }
            Spacer()
            if let remove {
                Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    .help(L.text("移除搜尋範圍只會清除 Han 的索引，不會刪除原始檔案。"))
                    .accessibilityLabel(L.format("移除範圍：%@", url.lastPathComponent))
            }
        }
        .help(url.path)
    }
}

struct OCRFileProgressView: View {
    @ObservedObject var store: SearchStore
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 3) {
                Text(L.text(store.indexRecognizing ? "正在辨識圖片文字…" : "正在讀取文件文字…")).font(.callout)
                if !store.indexCurrentFile.isEmpty { Text(store.indexCurrentFile).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            Spacer()
            if store.indexTotalPages > 0 {
                Text(L.format("目前第 %@／%@ 頁", String(store.indexCurrentPage), String(store.indexTotalPages))).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
