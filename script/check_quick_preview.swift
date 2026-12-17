import Foundation
import AppKit
import HanSearchCore

@main struct QuickPreviewChecks {
    @MainActor static func main() async throws {
        let suite = "HanQuickPreviewChecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func local(_ name: String, _ data: Data, cancelled: Bool = false) throws -> PlainTextPreview? {
            let url = root.appendingPathComponent(name)
            try data.write(to: url)
            let token = ProcessCancellation()
            if cancelled { token.cancel() }
            return try PlainTextPreview.read(FilePreviewRequest(item: SearchItem(url: url, source: "檔名"), query: "軟體"), cancellation: token)
        }
        let text = "歡迎🙂\n软件"
        let decoded = try local("demo.txt", Data(text.utf8))
        precondition(decoded?.text == text && decoded?.highlights == [(text as NSString).range(of: "软件")])
        let cue = try local("demo.srt", text.data(using: .utf16)!)
        precondition(cue?.text == text)
        let binary = try local("binary.txt", Data([0, 1, 2]))
        let large = try local("large.log", Data(repeating: 65, count: PlainTextPreview.byteLimit + 1))
        let unknown = try local("demo.png", Data(text.utf8))
        precondition(binary == nil && large == nil && unknown == nil)
        do { _ = try local("cancelled.txt", Data(text.utf8), cancelled: true); preconditionFailure() }
        catch is CancellationError {}
        print("PASS: bounded Unicode preview, original hit offsets, subtitle BOM, cancellation and Quick Look fallback")
        let store = SearchStore(loadSources: false, fileAccess: FileAccessBookmarks(defaults: defaults), taskPreferences: defaults,
                                sourcePreferences: defaults, documentIndexURL: root.appendingPathComponent("Documents.sqlite"))
        let first = SearchItem(url: root.appendingPathComponent("preview-a.pdf"), source: "Han 索引・內文", excerpt: "preview")
        let app = SearchItem(url: root.appendingPathComponent("preview.app"), source: "App")
        let second = SearchItem(url: root.appendingPathComponent("preview-b.png"), source: "檔名")
        store.mode = .names; store.query = "preview"; store.results = [first, app, second]
        store.selection = first.id
        precondition(store.selectedPreviewItem == first && !store.previewSelectionArmed, "Automatic selection must not consume typing spaces")
        var opened = 0, dismissed = 0
        store.toggleFilePreview = { opened += 1 }; store.dismissFilePreview = { dismissed += 1 }
        store.previewFile(first)
        precondition(opened == 1 && store.previewSelectionArmed)
        store.query = "preview phrase"
        precondition(!store.previewSelectionArmed && dismissed == 1, "Editing resets preview intent and dismisses stale content")
        precondition(store.results.isEmpty && store.selection == nil, "Do not open or preview results from the previous query")
        store.results = [first, app, second]; store.selection = first.id
        store.movePreviewSelection(1)
        precondition(store.selection == second.id && store.previewSelectionArmed, "Preview navigation must skip apps")
        store.movePreviewSelection(-1); precondition(store.selection == first.id)
        store.selection = app.id; precondition(store.selectedPreviewItem == nil)
        store.selection = first.id; store.mode = .apps
        precondition(store.selectedPreviewItem == nil && !store.previewSelectionArmed)
        store.mode = .contents; store.query = "unconfirmed"; store.results = [SearchItem(url: first.url, source: "文件・系統索引")]
        store.selection = first.id
        precondition(store.selectedPreviewItem == nil, "Collapsed unconfirmed results cannot be previewed accidentally")
        store.showOtherIndexedResults = true; precondition(store.selectedPreviewItem != nil)
        store.editQuery("下一個搜尋")
        precondition(store.keepsFileControls && store.selectedPreviewItem == nil && store.selection == nil && store.results.isEmpty)
        store.editQuery("下一個搜尋詞")
        precondition(store.keepsFileControls && store.selectedCommands.isEmpty)
        store.showSearchActivity = true
        precondition(!store.keepsFileControls)
        store.editQuery("")
        precondition(!store.keepsFileControls && store.selectedCommands.isEmpty)
        print("PASS: file controls hold their layout during edits without retaining an actionable selection")
        print("PASS: explicit result preview intent, normal query spaces, stale-query dismissal, app filtering, file navigation and hidden-result boundaries; isolated store/preferences only")
        try await rapidTextChanges(root: root, store: store)
    }

    @MainActor static func rapidTextChanges(root: URL, store: SearchStore) async throws {
        _ = NSApplication.shared
        let preview = FileQuickPreviewController()
        let panel = preview.window!
        // Keep the real text view and asynchronous reader, without activating
        // a window or allowing a click elsewhere to dismiss the fixture.
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.orderBack(nil)
        precondition(preview.isPresented)
        func displayedText(_ view: NSView) -> String? {
            if let field = view as? NSTextView, !field.isFieldEditor { return field.string }
            for child in view.subviews {
                if let text = displayedText(child) { return text }
            }
            return nil
        }
        store.mode = .names
        store.query = "fixture"
        store.results = try (0...10).map { i in
            let url = root.appendingPathComponent("fixture-\(i).txt")
            try "fixture \(i) · 測試".write(to: url, atomically: true, encoding: .utf8)
            return SearchItem(url: url, source: "檔名")
        }
        let ids = store.snapshot.previewIDs
        precondition(ids.count == 11)
        store.previewSelectionChanged = { [weak store] in
            guard let item = store?.selectedPreviewItem else { return }
            preview.present(FilePreviewRequest(item: item, query: "fixture"), relativeTo: nil)
        }
        for i in 0..<12 {
            preview.motionEnabled = { i.isMultiple(of: 2) }
            let forward = (i / 2).isMultiple(of: 2)
            store.selection = forward ? ids.first : ids.last
            for _ in 0..<10 {
                store.movePreviewSelection(forward ? 1 : -1)
                try await Task.sleep(for: .milliseconds(i < 4 ? 70 : 2))
            }
            try await Task.sleep(for: .milliseconds(280))
            let target = store.selectedPreviewItem!
            let expected = try String(contentsOf: target.url, encoding: .utf8)
            precondition(target.id == (forward ? ids.last : ids.first))
            precondition(preview.request?.url == target.url && displayedText(panel.contentView!) == expected)
        }
        store.movePreviewSelection(1)
        precondition(preview.request?.url == store.selectedPreviewItem?.url)
        preview.dismiss(restoreFocus: false)
        try await Task.sleep(for: .milliseconds(280))
        precondition(preview.request == nil && displayedText(panel.contentView!) == nil)
        print("PASS: 120 rapid preview moves, latest text and close during a pending read")
    }
}
