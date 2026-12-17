import HanSearchCore

/// The list, keyboard navigation and AppKit sizing all consume the same order.
/// No entry here depends on focus, selection or pointer state.
struct ResultSnapshot {
    let ids: [String]
    let visible: [String]
    let previewIDs: [String]
    let files: [String: SearchItem]
    let quick: [String: QuickResult]
    let headings: [String: String]

    init(ids: [String], files: [SearchItem], quick: [QuickResult], translation: String?) {
        var seen = Set<String>()
        self.ids = ids.filter { seen.insert($0).inserted }
        visible = self.ids.filter { $0 != translation }
        self.files = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fileMap = self.files
        previewIDs = visible.filter { id in
            guard let file = fileMap[id] else { return false }
            return !file.isApplication && file.url.isFileURL
        }
        self.quick = Dictionary(quick.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var labels = [String: String]()
        var previous = ""
        for (position, id) in visible.enumerated() {
            let title: String
            if position == 0 { title = "最佳結果" }
            else if let item = self.files[id] { title = item.isApplication ? "應用程式" : "檔案" }
            else if let quick = self.quick[id] { title = quick.sourceApp?.title ?? "快速結果" }
            else { continue }
            if title != previous && visible.count > 1 { labels[id] = title }
            previous = title
        }
        headings = labels
    }
}
