import AppKit
import HanSearchCore

extension SearchStore {
    func loadCatalog() async {
        let roots = catalogRoots, cache = catalogCacheURL
        guard !roots.isEmpty else { catalogStatus = "首次請在設定選擇搜尋資料夾"; return }
        let cached = await Task.detached(priority: .utility) { () -> CatalogSnapshot? in
            guard let snapshot = FileCatalog.load(from: cache),
                  Set(snapshot.roots) == Set(roots.map(\.path)) else { return nil }
            return snapshot
        }.value
        guard roots == catalogRoots, !catalogRefreshing else { return }
        if let cached {
            entries = cached.entries; catalogCount = entries.count
            sourceHealth[.names] = SourceHealth(phase: .ready, lastSuccess: cached.updated, invalidated: cached.unreadable > 0 || cached.capped)
            catalogStatus = "已載入 \(entries.count) 筆檔名，正在更新"; refreshSearchResults()
        }
        refreshCatalog()
    }

    func configureCatalogWatcher() {
        let roots = autoRefreshEnabled ? catalogRoots : []
        guard roots != watchedCatalogRoots else { return }
        watchedCatalogRoots = roots
        catalogChangeTask?.cancel(); catalogChangeTask = nil
        catalogChanges.removeAll(); catalogResetPending = false
        guard !roots.isEmpty else { catalogWatcher.stop(); return }
        catalogWatcher.startChanges(roots: roots, excluded: catalogCacheURL.deletingLastPathComponent(),
                                    reconcile: false, includeSelf: true) { [weak self] paths in
            Task { @MainActor in
                guard let self, self.watchedCatalogRoots == roots else { return }
                if let paths, paths.count + self.catalogChanges.count <= 256 {
                    self.catalogChanges.formUnion(paths)
                } else { self.catalogResetPending = true }
                self.scheduleCatalogChanges()
            }
        }
    }
    private func scheduleCatalogChanges() {
        guard !catalogRefreshing, catalogChangeTask == nil,
              catalogResetPending || !catalogChanges.isEmpty else { return }
        catalogChangeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard let self else { return }
            self.catalogChangeTask = nil
            guard !self.catalogRefreshing, self.autoRefreshEnabled else { return }
            let full = self.catalogResetPending || self.sourceHealth[.names]?.phase == .incomplete
            self.refreshCatalog(changed: full ? nil : self.catalogChanges)
        }
    }
    func refreshIfNeeded() {
        appLibrary.refresh()
        if autoRefreshEnabled && Date().timeIntervalSince(lastFullCatalogScan) > 3600 { refreshCatalog() }
        refreshAuthorizedSources()
    }
    func refreshCatalog(changed: Set<String>? = nil) {
        guard !catalogRefreshing else { return }
        guard !catalogRoots.isEmpty else { catalogStatus = "首次請在設定選擇搜尋資料夾"; return }
        configureCatalogWatcher()
        catalogChanges.removeAll(); catalogResetPending = false
        catalogChangeTask?.cancel(); catalogChangeTask = nil
        catalogRefreshing = true
        sourceHealth[.names, default: SourceHealth()].phase = .loading
        sourceHealth[.names, default: SourceHealth()].lastAttempt = Date()
        let roots = catalogRoots, cache = catalogCacheURL, current = entries
        catalogStatus = "正在掃描檔名（不讀取影片內容）…"
        Task {
            let snapshot = await Task.detached(priority: .utility) {
                if let changed { return FileCatalog.updating(current, roots: roots, changed: changed) }
                return FileCatalog.scan(roots: roots) { count in
                    Task { @MainActor in
                        if self.catalogRefreshing { self.catalogStatus = "已掃描 \(count) 筆檔名…" }
                    }
                }
            }.value
            guard roots == catalogRoots else { catalogRefreshing = false; refreshCatalog(); return }
            entries = snapshot.entries; catalogCount = entries.count
            if changed == nil { lastFullCatalogScan = snapshot.updated }
            catalogStatus = "\(entries.count.formatted()) 筆檔名 · " + snapshot.updated.formatted(date: .omitted, time: .shortened)
                + (snapshot.unreadable > 0 ? " · \(snapshot.unreadable) 個位置無法讀取" : "")
                + (snapshot.capped ? " · 已達 500,000 筆上限" : "")
            refreshSearchResults()
            // Incremental updates stay in memory until the next checkpoint. Rewriting
            // the entire JSON file for each save event would saturate large catalogs.
            var saveError = false
            if changed == nil {
                saveError = await Task.detached(priority: .utility) {
                    do { try FileCatalog.save(snapshot, to: cache); return false } catch { return true }
                }.value
            }
            if snapshot.unreadable > 0 || snapshot.capped || saveError {
                sourceHealth[.names, default: SourceHealth()].phase = .incomplete
                sourceHealth[.names, default: SourceHealth()].partialUpdate = snapshot.updated
                sourceHealth[.names, default: SourceHealth()].lastAttempt = Date()
            } else { sourceHealth[.names, default: SourceHealth()].succeeded(at: snapshot.updated) }
            if saveError { catalogStatus += " · 無法儲存快取" }
            catalogRefreshing = false; scheduleCatalogChanges()
        }
    }
    func chooseCatalogFolder() {
        guard !catalogRefreshing else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.prompt = L.text("允許搜尋"); panel.message = L.text("可按住 ⌘ 一次選擇多個資料夾；選擇使用者資料夾會涵蓋下載、桌面、影片、音樂、圖片、文件六處，不掃描 Library。App 會記住選擇。")
        guard panel.runModal() == .OK else { return }
        do {
            try fileAccess.add(panel.urls)
            let recovered = fileAccess.restoreIndexRoots(unavailableCatalogRoots.map(\.path))
            unavailableCatalogRoots = recovered.unavailable
            for root in recovered.available where !catalogRoots.contains(where: { $0.path == root.path }) { catalogRoots.append(root) }
            for url in panel.urls {
                let roots = url.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL ? FileCatalog.defaultRoots : [url]
                for root in roots where FileManager.default.fileExists(atPath: root.path) && !catalogRoots.contains(where: { $0.path == root.path }) { catalogRoots.append(root) }
            }
            saveCatalogRoots(); refreshCatalog()
        } catch { catalogStatus = "無法記住資料夾授權：" + error.localizedDescription }
    }
    func addAuthorizedCatalogRoots(_ roots: [URL]) {
        for root in roots {
            let root = root.standardizedFileURL.resolvingSymlinksInPath()
            if !catalogRoots.contains(where: { root.path == $0.path || root.path.hasPrefix($0.path + "/") }) {
                catalogRoots.removeAll { $0.path.hasPrefix(root.path + "/") }; catalogRoots.append(root)
            }
        }
        saveCatalogRoots(); refreshCatalog()
    }
    func saveCatalogRoots() {
        taskPreferences.set(Array(Set((catalogRoots + unavailableCatalogRoots).map(\.path))).sorted(), forKey: "indexRootPaths.v2")
        configureCatalogWatcher()
    }
    func removeRoot(_ url: URL) {
        guard !catalogRefreshing else { return }
        catalogRoots.removeAll { $0.path == url.path }
        unavailableCatalogRoots.removeAll { $0.path == url.path }
        saveCatalogRoots()
        try? FileManager.default.removeItem(at: catalogCacheURL)
        entries.removeAll { entry in !catalogRoots.contains { entry.path.hasPrefix($0.path + "/") } }
        if catalogRoots.isEmpty { sourceHealth[.names] = nil }
        catalogCount = entries.count; clearScopeResults(); refreshCatalog()
    }
    func forgetFolders() {
        guard !catalogRefreshing, !indexing else { return }
        entries = []
        clearDocumentScopes()
        fileAccess.clear(); catalogRoots = []; unavailableCatalogRoots = []; entries = []; documentIssues = []; documentIndexCapped = false; folder = nil; catalogCount = 0
        sourceHealth[.names] = nil; sourceHealth[.contents] = nil
        saveCatalogRoots(); try? FileManager.default.removeItem(at: catalogCacheURL)
        catalogStatus = "已忘記資料夾；可重新選擇搜尋範圍"; search()
    }
}
