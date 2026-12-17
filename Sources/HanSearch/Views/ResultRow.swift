import SwiftUI
import AppKit
import HanSearchCore

struct ResultRow: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.query == rhs.query && lhs.item == rhs.item && lhs.preview == rhs.preview
    }
    let item: SearchItem
    let query: String
    var preview: DocumentPreview? = nil
    private var needsPreview: Bool { item.excerpt.isEmpty && item.source == "文件・系統索引" }
    private var indexOnlyMatch: Bool { needsPreview && preview == .noLiteralMatch }
    private var matchingQuery: String { item.supplement?.query ?? query }
    private func sourceLabel(_ filenameMatches: Bool) -> String {
        if needsPreview, case .match = preview { return "文件・內文命中" }
        if needsPreview, filenameMatches { return "文件・檔名命中" }
        return item.source
    }
    private var filenameMatches: Bool { ModelSearch.matches(item.name, query: matchingQuery) }
    private var contentMatches: Bool {
        let snippet: String
        if !item.excerpt.isEmpty { snippet = item.excerpt }
        else if case let .match(text) = preview { snippet = text }
        else { return false }
        return !SearchHighlight.ranges(in: snippet, query: matchingQuery).isEmpty
    }
    private func informationHeading(_ filenameMatches: Bool, _ contentMatches: Bool) -> String {
        if contentMatches { return filenameMatches ? "檔名與內文符合" : "已確認內文命中" }
        if filenameMatches { return "已確認檔名符合" }
        if needsPreview { return preview == nil ? "正在讀取內文片段" : "內文尚未確認" }
        return "搜尋結果資訊"
    }
    private func informationDetails(_ filenameMatches: Bool, _ contentMatches: Bool) -> String {
        if contentMatches { return L.text("結果片段已標示符合搜尋詞的文字。") }
        if needsPreview {
            if preview == .noLiteralMatch {
                return L.text(filenameMatches ? "檔名符合搜尋詞；尚未找到可凸顯的內文片段。"
                    : "系統索引提供此結果，可能來自檔名、屬性或分詞；Han 尚未確認內文命中。")
            }
            return L.text(previewStatus)
        }
        return L.text(filenameMatches ? "檔名符合搜尋詞，可在下方查看完整位置。" : "可在下方查看結果來源與完整位置。")
    }
    var body: some View {
        if item.catalogName != nil && item.supplement == nil && item.excerpt.isEmpty &&
            item.matchPages.isEmpty && !item.isOCR && item.location == nil {
            HStack(alignment: .top, spacing: 8) {
                PlainFileLabel(item: item, query: matchingQuery)
                    .frame(maxWidth: .infinity).frame(height: 35)
                    .help(item.name + "\n" + item.id)
                sourceHint
            }.padding(.vertical, 2)
        } else { detailedRow }
    }
    private var sourceHint: some View {
        let inName = filenameMatches, inBody = contentMatches
        return ResultSourceHint(source: L.text(sourceLabel(inName)), explanation: informationDetails(inName, inBody),
                                heading: L.text(informationHeading(inName, inBody)), url: item.url,
                                pages: item.matchPages, isOCR: item.isOCR)
    }
    private var detailedRow: some View {
        HStack(alignment: .top, spacing: 12) {
            WorkspaceIcon(path: item.url.path, isApp: item.isApplication)
                .frame(width: LauncherTheme.iconSide, height: LauncherTheme.iconSide)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    HighlightedText(text: item.name, query: matchingQuery).font(LauncherTheme.rowTitle).lineLimit(1).truncationMode(.middle).help(item.name)
                    Spacer(minLength: 4)
                    sourceHint
                }
                HStack(spacing: 6) {
                    Text(item.url.deletingLastPathComponent().path)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(item.url.path)
                    if !item.isApplication { ResultCreationDate(url: item.url) }
                }
                if let location = item.location { DocumentLocationLabel(location: location) }
                if item.supplement != nil || !item.matchPages.isEmpty || item.isOCR {
                    HStack(spacing: 8) {
                        if let match = item.supplement { SearchSupplementLabel(match: match) }
                        if !item.matchPages.isEmpty {
                            Text(L.format("命中第 %@ 頁", item.matchPages.map(String.init).joined(separator: "、")) + (item.isOCR ? " · " + L.text("OCR 辨識") : ""))
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        } else if item.isOCR {
                            Text(L.text("OCR 辨識")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                if !item.excerpt.isEmpty {
                    HighlightedText(text: item.excerpt, query: matchingQuery).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                } else if needsPreview && !indexOnlyMatch {
                    if case let .match(snippet) = preview {
                        HighlightedText(text: snippet, query: query).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    } else {
                        Text(L.text(previewStatus)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }.padding(.vertical, 2)
    }
    private var previewStatus: String {
        guard let preview else { return "正在準備命中段落…" }
        switch preview {
        case .noLiteralMatch: return "系統索引命中；未找到可凸顯的內文片段"
        case .unavailable(let reason): return L.format("無法取得內文摘要：%@", L.text(reason.title))
        case .limited: return "已達摘要讀取上限；可開啟文件查看"
        case .cancelled: return "內文摘要已取消"
        case .match: return ""
        }
    }
}

/// A date arrival must not re-highlight the whole filename, rebuild the
/// popover, or disturb selection during key repeat.
private struct ResultCreationDate: View {
    let url: URL
    @State private var value: (URL, Date?)?
    var body: some View {
        HStack(spacing: 6) {
            if let value, value.0 == url {
                Text("·").font(.caption2).foregroundStyle(.tertiary)
                Text(value.1.map { $0.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(L.language.locale)) } ?? L.text("建立日期無法取得"))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
        }
        .task(id: url) {
            let date = await FileCreationDateStore.shared.date(for: url)
            guard !Task.isCancelled else { return }
            value = (url, date)
        }
    }
}


/// Preserve the tile and its drag target while the native icon is coming in.
/// An old task may finish after SwiftUI has reused its row for a different URL.
struct WorkspaceIcon: View {
    let path: String
    var isApp = false
    @State private var loaded: (String, NSImage)?

    var body: some View {
        let icon = loaded?.0 == path ? loaded?.1 : AppIconCache.shared.cached(path)
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: isApp ? "app" : "doc").resizable().scaledToFit().foregroundStyle(.secondary)
                    .task(id: path) {
                        if let image = await AppIconCache.shared.resolve(path), !Task.isCancelled {
                            loaded = (path, image)
                        }
                    }
            }
        }.accessibilityHidden(true)
    }
}

/// Plain catalog rows share a single drawing surface for icon, highlighted
/// title, folder and date. Supplementary matches and previews use the rich row.
private struct PlainFileLabel: NSViewRepresentable {
    let item: SearchItem
    let query: String
    func makeNSView(context: Context) -> Caption { Caption() }
    func updateNSView(_ v: Caption, context: Context) { v.configure(item: item, query: query) }
    static func dismantleNSView(_ v: Caption, coordinator: ()) { v.reader?.cancel() }
    final class Caption: NSView {
        var reader: Task<Void, Never>?
        private var item: SearchItem?
        private var query = ""
        private var icon: NSImage?
        private var path = ""
        private var date = ""
        private var emphasized = [NSRange]()
        // SwiftUI owns selection, gestures, dragging and the contextual menu.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func configure(item: SearchItem, query: String) {
            guard self.item != item || self.query != query else { return }
            let changed = self.item?.id != item.id || self.item?.name != item.name
            self.item = item
            self.query = query
            emphasized = SearchHighlight.ranges(in: item.name, query: query)
            needsDisplay = true
            guard changed else { return }
            reader?.cancel()
            date = ""
            path = item.url.deletingLastPathComponent().path
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityValue(item.name + ", " + path)
            icon = AppIconCache.shared.cached(item.id)
            reader = Task { [weak self] in
                if self?.icon == nil, let icon = await AppIconCache.shared.resolve(item.id), !Task.isCancelled,
                    self?.item?.id == item.id
                {
                    self?.icon = icon
                    self?.needsDisplay = true
                }
                guard !item.isApplication, !Task.isCancelled else { return }
                let created = await FileCreationDateStore.shared.date(for: item.url)
                guard !Task.isCancelled, let self, self.item?.id == item.id else { return }
                date =
                    created?.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(L.language.locale))
                    ?? L.text("建立日期無法取得")
                setAccessibilityValue(item.name + ", " + path + ", " + date)
                needsDisplay = true
            }
        }
        override func draw(_ dirtyRect: NSRect) {
            guard let item else { return }
            (icon ?? NSImage(systemSymbolName: item.isApplication ? "app" : "doc", accessibilityDescription: nil))?
                .draw(in: NSRect(x: 0, y: 3, width: LauncherTheme.iconSide, height: LauncherTheme.iconSide))
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingMiddle
            let width = max(0, bounds.width - 42)
            guard width > 0 else { return }
            let title = NSMutableAttributedString(
                string: item.name,
                attributes: [
                    .paragraphStyle: style,
                    .font: NSFont.systemFont(ofSize: LauncherTheme.titleSize, weight: .medium),
                    .foregroundColor: NSColor.labelColor,
                ])
            let tint = NSColor.controlAccentColor.withAlphaComponent(
                effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.32 : 0.20)
            for r in emphasized {
                title.addAttributes(
                    [
                        .font: NSFont.systemFont(ofSize: LauncherTheme.titleSize, weight: .bold),
                        .backgroundColor: tint,
                    ], range: r)
            }
            title.draw(in: NSRect(x: 42, y: 16, width: width, height: 19))
            let attrs: [NSAttributedString.Key: Any] = [
                .paragraphStyle: style, .font: NSFont.systemFont(ofSize: 10),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
            let dateLabel = date.isEmpty ? "" : " · " + date
            let dateWidth = min(width * 0.52, ceil((dateLabel as NSString).size(withAttributes: attrs).width))
            (path as NSString).draw(
                in: NSRect(x: 42, y: 0, width: width - dateWidth, height: 14), withAttributes: attrs)
            (dateLabel as NSString).draw(
                in: NSRect(x: bounds.width - dateWidth, y: 0, width: dateWidth, height: 14), withAttributes: attrs)
        }
    }
}
