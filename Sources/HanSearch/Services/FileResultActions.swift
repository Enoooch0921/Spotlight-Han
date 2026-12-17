import AppKit
import UniformTypeIdentifiers
import HanSearchCore

extension SearchStore {
    var actionFile: SearchItem? {
        guard diagnosticURL == nil else { return nil }
        return selectedPreviewItem
    }

    func setLowered(_ lower: Bool, fileID: String) {
        habits.setLowered(lower, query: query, fileID: fileID)
        rankingUndo = lower ? fileID : nil
    }

    func inspectFile(_ url: URL) {
        guard url.isFileURL, composerMode == nil else { return }
        dismissFilePreview?()
        diagnosticURL = url.standardizedFileURL
        onLayoutChanged?()
    }

    func chooseDiagnosticFile() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.prompt = L.text("檢查這個檔案")
        if picker.runModal() == .OK, let url = picker.url { inspectFile(url) }
    }
}

struct ResultCommand: Identifiable {
    let title: String
    let symbol: String
    let run: @MainActor () -> Void
    var id: String { title }
    init(_ title: String, _ symbol: String, run: @escaping @MainActor () -> Void) {
        self.title = title; self.symbol = symbol; self.run = run
    }
}

extension SearchStore {
    var selectedCommands: [ResultCommand] {
        guard diagnosticURL == nil, composerMode == nil, details == nil else { return [] }
        if isAppBrowser, let app = appLibrary.selected(query: query) { return commands(for: app.searchItem) }
        guard let id = selection else { return [] }
        if let file = snapshot.files[id] { return commands(for: file) }
        if let quick = snapshot.quick[id] { return commands(for: quick) }
        return []
    }
    func commands(for quick: QuickResult) -> [ResultCommand] {
        var actions = [ResultCommand("開啟", "arrow.up.forward.app") {
            guard self.snapshot.quick[quick.id] == quick else { return }
            self.selection = quick.id; self.openSelection()
        }]
        if let candidate = habitCandidate(quick) {
            actions.append(ResultCommand("自訂搜尋縮寫…", "textformat") {
                guard self.snapshot.quick[quick.id] == quick else { return }
                self.editAliases(identity: candidate.identity, title: quick.title)
            })
        }
        return actions
    }
    func excerpt(for item: SearchItem) -> String {
        if case let .match(text) = documentPreviews[item.id], item.excerpt.isEmpty { return text }
        return item.excerpt
    }
    func commands(for item: SearchItem) -> [ResultCommand] {
        let url = item.url
        var actions: [ResultCommand] = []
        func add(_ key: String, _ symbol: String, run: @escaping @MainActor () -> Void) {
            let originalQuery = query
            actions.append(ResultCommand(key, symbol) {
                // A menu may outlive a result during an index refresh.
                guard self.query == originalQuery else { return }
                if self.isAppBrowser {
                    guard item.isApplication, self.appLibrary.applications.contains(where: { $0.url == url }) else { return }
                } else {
                    guard self.snapshot.files[item.id] == item else { return }
                }
                run()
            })
        }
        add("開啟", "arrow.up.forward.app") {
            if self.isAppBrowser, let app = self.appLibrary.applications.first(where: { $0.url == url }) {
                if self.appLibrary.open(app, query: self.query) { self.hideLauncher?() }
            } else { self.selection = item.id; self.openSelection() }
        }
        if case .subtitle(_, .some) = item.location {
            add("從命中時間播放影片", "play.circle") { self.playSubtitle(item) }
        }
        if !item.isApplication {
            add("使用其他 App 開啟…", "macwindow") {
                let panel = NSOpenPanel()
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.allowedContentTypes = [.applicationBundle]
                guard panel.runModal() == .OK, let app = panel.url else { return }
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, error in
                    if let error { Task { @MainActor in self.notice = error.localizedDescription } }
                }
            }
            add("快速預覽", "eye") { self.previewFile(item) }
        }
        add("在 Finder 顯示", "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        add("複製檔案", "doc.on.doc") {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.writeObjects([url as NSURL]) { self.notice = "已複製" }
        }
        add("複製路徑", "link") { self.copyText(url.path) }
        add("複製檔名", "doc.text") { self.copyText(url.lastPathComponent) }
        let text = excerpt(for: item)
        if !text.isEmpty { add("複製命中段落", "text.quote") { self.copyText(text) } }
        if !item.isApplication {
            if !url.hasDirectoryPath {
                add("重新命名…", "pencil") { self.changeFile(url, rename: true) }
                add("移動至資料夾…", "folder.badge.plus") { self.changeFile(url, rename: false) }
            }
            let saved = favorites.contains(item.id)
            add(saved ? "移除收藏" : "加入收藏", saved ? "star.slash" : "star") {
                if saved { self.favorites.remove(item.id) } else { self.favorites.insert(item.id) }
                self.notice = saved ? "已移除收藏" : "已加入收藏"
            }
            add("檢查這個檔案", "info.circle") { self.inspectFile(url) }
            let lowered = habits.history.loweredFiles(query: query, ids: [item.id]).contains(item.id)
            add(lowered ? "恢復這筆的搜尋順位" : "只在這個搜尋詞降低順位", "arrow.down") {
                self.setLowered(!lowered, fileID: item.id)
            }
        } else if let app = appLibrary.applications.first(where: { $0.url == url }) {
            add(appLibrary.isPinned(app) ? "取消釘選" : "釘選 App", "pin") { self.appLibrary.togglePin(app) }
        }
        add("自訂搜尋縮寫…", "textformat") { self.editAliases(identity: self.habitCandidate(item).identity, title: item.name) }
        return actions
    }
    private func copyText(_ value: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(value, forType: .string) { notice = "已複製" }
    }
    private func changeFile(_ url: URL, rename: Bool) {
        do {
            let move = try SafeFileMove(url)
            var folder = url.deletingLastPathComponent(), name = url.lastPathComponent
            if rename {
                let alert = NSAlert()
                alert.messageText = L.text("重新命名…"); alert.informativeText = url.path
                let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
                field.stringValue = name; alert.accessoryView = field; alert.window.initialFirstResponder = field
                alert.addButton(withTitle: L.text("重新命名")); alert.addButton(withTitle: L.text("取消"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                name = field.stringValue
            } else {
                let picker = NSOpenPanel()
                picker.canChooseFiles = false; picker.canChooseDirectories = true
                picker.directoryURL = folder; picker.message = L.format("移動「%@」至其他資料夾", name)
                picker.prompt = L.text("移動")
                guard picker.runModal() == .OK, let chosen = picker.url else { return }
                folder = chosen
            }
            let target = try move.perform(in: folder, name: name)
            guard target != url else { return }
            if favorites.remove(url.path) != nil { favorites.insert(target.path) }
            let oldKey = "file:" + url.path, newKey = "file:" + target.path
            let existing = aliases.aliases(for: oldKey)
            if !existing.isEmpty, aliases.aliases(for: newKey).isEmpty, aliases.set(existing, for: newKey) {
                aliases.set([], for: oldKey)
            }
            entries.removeAll { $0.path == url.path }
            clearScopeResults()
            if !catalogRoots.isEmpty { refreshCatalog(changed: [url.path, target.path]) }
            if !documentIndexRoots.isEmpty { scheduleDocumentUpdate() }
            notice = L.format("已移至「%@」", target.path)
        } catch {
            let alert = NSAlert()
            alert.messageText = L.text("無法更改檔案")
            alert.informativeText = L.text("僅支援同一磁碟內的普通檔案，且不會覆寫同名項目。") + "\n" + error.localizedDescription
            alert.runModal()
        }
    }
}

@MainActor final class FileResultActions: NSObject {
    private let actions: [ResultCommand]
    private init(actions: [ResultCommand]) { self.actions = actions }
    static func show(for store: SearchStore, in window: NSWindow) {
        guard let view = window.contentView else { return }
        let target = FileResultActions(actions: store.selectedCommands)
        guard !target.actions.isEmpty else { return }
        let menu = NSMenu()
        for (i, command) in target.actions.enumerated() {
            let item = menu.addItem(withTitle: L.text(command.title), action: #selector(invoke(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
            item.target = target; item.tag = i
        }
        let anchor = NSPoint(x: max(24, view.bounds.maxX - 240), y: min(view.bounds.midY, 72))
        _ = withExtendedLifetime(target) { menu.popUp(positioning: menu.items.first, at: anchor, in: view) }
    }
    @objc private func invoke(_ item: NSMenuItem) { actions[item.tag].run() }
}
