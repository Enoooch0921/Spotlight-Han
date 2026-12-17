import AppKit
import HanSearchCore

@main struct FileWorkflowChecks {
    @MainActor static func main() async throws {
        let suite = "HanFileWorkflows." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(suite)
        let docs = root.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let file = docs.appendingPathComponent("fixture-报价单.pdf")
        let other = docs.appendingPathComponent("fixture-报价单.txt")
        try Data().write(to: file)
        try "报价单".write(to: other, atomically: true, encoding: .utf8)
        let dbURL = root.appendingPathComponent("index/db.sqlite")
        let index = PersistentDocumentIndex(databaseURL: dbURL, ocrEnabled: false)
        _ = try index.synchronize(roots: [docs])
        let store = SearchStore(loadSources: false, fileAccess: FileAccessBookmarks(defaults: defaults), taskPreferences: defaults,
                                sourcePreferences: defaults, contentSearcher: { _, _ in
                                    SearchResponse(items: [SearchItem(url: other, source: "文件・系統索引")])
                                }, documentIndexURL: dbURL)
        store.folder = docs
        store.spotlightSupplement = true
        store.fullTextInAll = true
        store.query = "PDF 報價單"
        store.search()
        func wait() async throws {
            for _ in 0..<300 { if !store.searching { return }; try await Task.sleep(for: .milliseconds(20)) }
            preconditionFailure("Search did not settle")
        }
        try await wait()
        precondition(store.matchText == "報價單" && store.results.map(\.url) == [file] && store.quickResults.isEmpty)
        store.inspectFile(file); precondition(store.diagnosticURL == file && store.actionFile == nil)
        store.escapeLauncherLayer(); precondition(store.diagnosticURL == nil && store.actionFile?.url == file)
        store.query = store.parsedFileQuery.removing(.type); store.search(); try await wait()
        precondition(Set(store.results.map(\.url)) == [file, other])
        let original = store.primaryResultIDs
        store.setLowered(true, fileID: original[0])
        precondition(store.primaryResultIDs.last == original[0])
        store.setLowered(false, fileID: original[0])
        precondition(store.primaryResultIDs == original)
        let drag = SearchResultDrag.url(file).draggingItem()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        precondition(pasteboard.writeObjects([drag.item as! NSPasteboardWriting]))
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        precondition(urls?.map(\.standardizedFileURL) == [file.standardizedFileURL])
        store.favorites.insert(original[1])
        precondition(store.primaryResultIDs.first == original[1])
        store.favorites.removeAll()
        precondition(store.primaryResultIDs == original)
        let commands = Set(store.commands(for: SearchItem(url: file, source: "test", excerpt: "測試")).map(\.title))
        precondition(commands.isSuperset(of: ["開啟","使用其他 App 開啟…","在 Finder 顯示","快速預覽","複製檔案","複製路徑","複製檔名","複製命中段落","重新命名…","移動至資料夾…","加入收藏","自訂搜尋縮寫…","只在這個搜尋詞降低順位","檢查這個檔案"]))
        let firstRow = store.cursor.row(original[0]), secondRow = store.cursor.row(original[1])
        store.selection = original[0]
        precondition(firstRow.selected && !secondRow.selected)
        store.moveSelection(1, isRepeat: true)
        precondition(!firstRow.selected && secondRow.selected && store.repeatingSelection)
        let savedCommand = store.selectedCommands.first { $0.title == "加入收藏" }!
        savedCommand.run()
        precondition(store.favorites.contains(original[1]))
        store.favorites.removeAll()
        store.results = []
        savedCommand.run()
        precondition(store.favorites.isEmpty, "Removed items cannot be acted on through an old menu")
        let mover = try SafeFileMove(other)
        for name in [file.lastPathComponent, "..", "../oops", ".hidden", "folder/name", "one:two", " "] {
            do { _ = try mover.perform(in: docs, name: name); preconditionFailure("unsafe move") } catch {}
        }
        let intact = try String(contentsOf: other, encoding: .utf8), untouched = try Data(contentsOf: file)
        precondition(intact == "报价单" && untouched.isEmpty)
        let link = root.appendingPathComponent("symlink")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        precondition((try? SafeFileMove(link)) == nil)
        let moved = try mover.perform(in: root, name: "renamed.txt")
        let content = try String(contentsOf: moved, encoding: .utf8)
        precondition(content == "报价单" && !FileManager.default.fileExists(atPath: other.path))
        try "replacement".write(to: other, atomically: true, encoding: .utf8)
        do { _ = try mover.perform(in: docs, name: "bad.txt"); preconditionFailure("changed identity") } catch {}
        for item in ["123456", "密碼：dummy", "password=fixture", "-----BEGIN PRIVATE KEY-----", "sk-dummy00000000000000"] {
            precondition(!ClipboardHistory.permits(item))
        }
        precondition(ClipboardHistory.permits("開會日期 2026-01-01"))
        print("PASS: 14 commands, favorites, atomic no-replace move, invalid paths, replaced source, symlink and synthetic clipboard secrets")
        print("PASS: filtered All search, action selection, inspection/return, filter removal, re-ranking/undo and native file URL drag payload")
    }
}
