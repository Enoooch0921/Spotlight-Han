import Foundation
import HanSearchCore

extension ChineseSearchTests {
    func testFileWorkflows() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9))!
        func parse(_ text: String) -> FileQueryFilter { FileQueryFilter(text, now: now, calendar: cal) }
        let lastYear = parse("去年的主日講章")
        precondition(lastYear.text == "主日講章" && cal.component(.year, from: lastYear.interval!.start) == 2025)
        let slides = parse("今年三月的教會簡報")
        precondition(slides.extensions.contains("pptx") && slides.text == "教會" && cal.component(.month, from: slides.interval!.start) == 3)
        let recent = parse("最近三天下載的 PDF")
        precondition(recent.folder == .downloads && recent.created && recent.interval!.duration == 259200 && recent.text.isEmpty)
        let word = parse("上個月修改的 Word 文件")
        precondition(word.text.isEmpty && word.extensions.contains("docx") && cal.component(.month, from: word.interval!.start) == 10)
        precondition(parse("桌面上的影片").folder == .desktop && parse("桌面上的影片").extensions.contains("mov"))
        precondition(parse("超過 1GB 的影片").sizeBytes == 1000000000 && parse("超過 1GB 的影片").larger)
        precondition(parse("小於 10MB 的圖片").extensions.contains("png") && parse("小於 10MB 的圖片").sizeBytes == 10000000)
        precondition(parse("最近一週建立的簡報").created && parse("最近一週建立的簡報").interval!.duration == 604800)
        precondition(parse("下載資料夾中的 Excel").extensions.contains("xlsx") && parse("下載資料夾中的 Excel").folder == .downloads)
        let excludedPDF = parse("包含信心但排除 PDF")
        precondition(excludedPDF.text == "信心" && excludedPDF.excludedExtensions == ["pdf"] && excludedPDF.removing(.excluded) == "信心")
        let videos = parse("2025 年 12 月的主日崇拜影片")
        precondition(videos.text == "主日崇拜" && videos.extensions.contains("mp4") && cal.component(.month, from: videos.interval!.start) == 12)
        precondition(parse("昨天修改的 PPT").extensions.contains("pptx") && parse("昨天修改的 PPT").interval!.end == cal.startOfDay(for: now))
        precondition(parse("上週拍攝的照片").dateField == .captured && parse("上週拍攝的照片").extensions.contains("jpg"))
        for name in ["去年報告", "今天的報告.pdf", "PDF", "上週報告", "影片剪輯", "去年12月報表", "超過10GB.mp4", "2026年13月的簡報"] {
            precondition(!parse(name).active, "Literal title must remain unchanged: " + name)
        }
        let combined = parse("桌面上的 上個月修改的 超過 1MB 的 PDF 信心 但排除 草稿")
        precondition(combined.chips.count == 5 && combined.text == "信心" && combined.excludedKeyword == "草稿")
        precondition(parse(combined.replacing(.type, with: "Word")).extensions.contains("docx"))
        precondition(parse(combined.removing(.date)).chips.count == 4)
        let filter = FileQueryFilter("上週修改的 PDF 報價單", now: now, calendar: cal)
        precondition(filter.chips.count == 2 && filter.extensions == ["pdf"] && filter.text == "報價單")
        precondition(filter.removing(.date) == "PDF 報價單" && filter.removing(.type) == "上週修改的 報價單")
        precondition(FileQueryFilter("上周修改的 PDF 报价单").text == "报价单")
        precondition(!FileQueryFilter("上週報告").active && FileQueryFilter("上週報告").suggestedWeek != nil)
        precondition(!FileQueryFilter("PDF報價單.pdf").active && !FileQueryFilter("Logic Pro").active)
        for input in ["下載資料夾裡的 DL32", "下载文件夹里的 DL32"] {
            let scope = FileQueryFilter(input)
            precondition(scope.folder == .downloads && scope.text == "DL32")
            precondition(scope.accepts(CommonSearchFolder.downloads.url.appendingPathComponent("DL32.pdf")))
            precondition(!scope.accepts(CommonSearchFolder.desktop.url.appendingPathComponent("DL32.pdf")))
        }
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Use FileManager enumeration so this covers bridged paths, including
        // combining marks. A storage optimization cannot change the URL bytes.
        let sharedName = "主日講章 Cafe\u{301} 🎵.txt"
        let scanned = root.appendingPathComponent("路徑測試")
        for parent in ["分類甲", "分類乙"] {
            let directory = scanned.appendingPathComponent(parent)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data().write(to: directory.appendingPathComponent(sharedName))
        }
        let candidates = FileCatalog.scan(roots: [scanned]).entries.filter { !$0.directory }
        let hits = FileCatalog.search(candidates, query: "主日講章", mode: .names)
        precondition(hits.count == 2 && Set(hits.map(\.id)).count == 2)
        for hit in hits {
            precondition(hit.id.isContiguousUTF8 && candidates.contains { $0.path.utf8.elementsEqual(hit.id.utf8) })
            precondition(hit.url.path.utf8.elementsEqual(hit.id.utf8))
        }
        let link = scanned.appendingPathComponent("講章捷徑.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: hits[0].url)
        let linked = SearchItem(url: link, source: "檔名")
        precondition(linked.id.isContiguousUTF8 && linked.id.utf8.elementsEqual(hits[0].id.utf8))
        let start = filter.interval!.start, end = filter.interval!.end
        precondition(cal.component(.weekday, from: start) == 2 && cal.component(.day, from: start) == 16)
        let pdf = folder.appendingPathComponent("报价单.pdf")
        try Data("example".utf8).write(to: pdf)
        try FileManager.default.setAttributes([.modificationDate: end], ofItemAtPath: pdf.path)
        precondition(!filter.accepts(pdf))
        try FileManager.default.setAttributes([.modificationDate: start], ofItemAtPath: pdf.path)
        precondition(parse("超過 6B 的 PDF").accepts(pdf))
        precondition(!parse("超過 7B 的 PDF").accepts(pdf) && !parse("小於 7B 的 PDF").accepts(pdf))
        precondition(!excludedPDF.accepts(pdf))
        let entries = [CatalogEntry(url: pdf), CatalogEntry(url: folder.appendingPathComponent("報價單.txt"))]
        precondition(FileCatalog.search(entries, query: filter.text, mode: .all, filter: filter).map(\.url) == [pdf])
        let file = folder.appendingPathComponent("z報價單.txt")
        try "保固".write(to: file, atomically: true, encoding: .utf8)
        let index = PersistentDocumentIndex(databaseURL: root.appendingPathComponent("index/docs.sqlite"))
        let before = try index.status(of: file, roots: [folder])
        precondition(before == .missing)
        _ = try index.synchronize(roots: [folder])
        let recorded = try index.status(of: file, roots: [folder])
        guard case .recorded(true, nil, _, false) = recorded else { preconditionFailure("Expected indexed text") }
        let outside = try index.status(of: file, roots: [])
        let excluded = try index.status(of: folder.appendingPathComponent("Caches/test.txt"), roots: [folder])
        let unsupported = try index.status(of: folder.appendingPathComponent("test.mp4"), roots: [folder])
        precondition(outside == .outside && excluded == .excluded && unsupported == .unsupported)
        let onlyPDF = FileQueryFilter("PDF 報價單")
        let filtered = try index.search(query: onlyPDF.text, roots: [folder], limit: 1, filter: onlyPDF)
        precondition(filtered.items.map(\.url) == [pdf])
        let dated = FileQueryFilter("上週修改的 PDF", now: now, calendar: cal)
        let browsed = try index.search(query: dated.text, roots: [folder], filter: dated)
        precondition(browsed.items.map(\.url) == [pdf])
        try "已更新".write(to: file, atomically: true, encoding: .utf8)
        guard case .recorded(_, _, _, true) = try index.status(of: file, roots: [folder]) else { preconditionFailure("Expected changed file") }

        var history = SearchHabitHistory(salt: "fixture")
        history.setLowered(true, query: "報價", fileID: file.path)
        let bytes = try JSONEncoder().encode(history)
        precondition(!String(decoding: bytes, as: UTF8.self).contains(file.path))
        var loaded = try JSONDecoder().decode(SearchHabitHistory.self, from: bytes)
        precondition(loaded.loweredFiles(query: "报价", ids: [file.path, pdf.path]) == [file.path])
        precondition(loaded.loweredFiles(query: "報價單", ids: [file.path]).isEmpty)
        loaded.setLowered(false, query: "報價", fileID: file.path)
        precondition(!loaded.hasCorrections)
        print("PASS: file filters, calendar boundaries, exact folder scope, script variants, filter chips, index diagnosis, metadata-only queries and reversible private ranking corrections")
    }
}
