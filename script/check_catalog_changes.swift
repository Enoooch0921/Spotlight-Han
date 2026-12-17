import Foundation
import HanSearchCore

@main struct CatalogChangeChecks {
    @MainActor static func main() async throws {
        let suite = "HanCatalogFixture." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(suite)
        let root = base.appendingPathComponent("search")
        let cache = base.appendingPathComponent("cache/files.json")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: base) }
        let store = SearchStore(loadSources: false, fileAccess: FileAccessBookmarks(defaults: defaults),
                                taskPreferences: defaults, sourcePreferences: defaults,
                                catalogCacheURL: cache, documentIndexURL: base.appendingPathComponent("index/db.sqlite"))
        func wait(_ message: String, until check: () -> Bool) async throws {
            for _ in 0..<200 {
                if check() { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            preconditionFailure(message)
        }
        let existing = root.appendingPathComponent("existing.txt")
        try Data().write(to: existing)
        store.addAuthorizedCatalogRoots([root])
        try await wait("initial scan") { !store.catalogRefreshing && store.entries.count == 1 }
        let full = store.lastFullCatalogScan
        let file = root.appendingPathComponent("会议.txt")
        let moved = root.appendingPathComponent("改名.txt")
        try Data().write(to: file)
        try await wait("file creation") { store.entries.contains { $0.path == file.path } }
        try fm.moveItem(at: file, to: moved)
        try await wait("file rename") { store.entries.count == 2 && store.entries.contains { $0.path == moved.path } }
        try fm.removeItem(at: moved)
        try await wait("file removal") { store.entries.map(\.path) == [existing.path] }
        precondition(store.lastFullCatalogScan == full, "File events must not enumerate the whole root")
        let dir = root.appendingPathComponent("資料")
        let other = root.appendingPathComponent("other")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("中文.txt"))
        let before = FileCatalog.scan(roots: [root])
        try fm.moveItem(at: dir, to: other)
        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: base)
        let dependency = root.appendingPathComponent("node_modules/skip.txt")
        try fm.createDirectory(at: dependency.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: dependency)
        let changed: Set<String> = [dir.path, other.path, other.appendingPathComponent("中文.txt").path, link.path, link.appendingPathComponent("cache/files.json").path, dependency.path, cache.path]
        let after = FileCatalog.updating(before.entries, roots: [root], changed: changed)
        precondition(after.entries.count == 3 && Set(after.entries.map(\.name)) == ["existing.txt", "other", "中文.txt"])
        try await wait("settled") { !store.catalogRefreshing }
        store.removeRoot(root)
        precondition(store.entries.isEmpty && !fm.fileExists(atPath: cache.path))
        try await Task.sleep(for: .seconds(1))
        precondition(store.entries.isEmpty && store.catalogRoots.isEmpty && !store.spotlightSupplement)
        print("PASS: live FSEvents create/rename/delete, subtree moves, package exclusions, external symlinks and cache removal")
    }
}
