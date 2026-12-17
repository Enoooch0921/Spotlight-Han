import Foundation

extension FileCatalog {
    /// A missing path removes its old subtree. For a directory rename FSEvents
    /// supplies both ends, so only the new subtree needs directory enumeration.
    public static func updating(_ previous: [CatalogEntry], roots: [URL], changed: Set<String>,
                                limit: Int = 500_000) -> CatalogSnapshot {
        let paths = roots.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
        guard changed.count <= 256, previous.count < limit, !paths.contains(where: changed.contains) else {
            return scan(roots: roots, limit: limit)
        }
        var removed: Set<String> = []
        var directories: [String] = []
        var additions: [CatalogEntry] = []
        var failures = 0
        var capped = false
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isHiddenKey, .isPackageKey, .isSymbolicLinkKey]
        for path in changed.sorted() {
            guard let root = paths.first(where: { path.hasPrefix($0 + "/") }),
                  !directories.contains(where: path.hasPrefix) else { continue }
            let pieces = path.dropFirst(root.count+1).split(separator: "/")
            guard !pieces.isEmpty, !pieces.contains(where: { $0.hasPrefix(".") }),
                  !pieces.dropLast().contains(where: { excludedDirectoryNames.contains(String($0)) }) else { continue }
            removed.insert(path)
            let url = URL(fileURLWithPath: path, isDirectory: false)
            guard FileManager.default.fileExists(atPath: path) else { directories.append(path + "/"); continue }
            // A direct event under a package or a symbolic link must never expand the scan scope.
            guard url.standardizedFileURL.resolvingSymlinksInPath().path == path else { continue }
            var parent = URL(fileURLWithPath: root, isDirectory: true)
            var excluded = false
            for part in pieces.dropLast() {
                parent.appendPathComponent(String(part), isDirectory: true)
                guard let values = try? parent.resourceValues(forKeys: keys),
                      values.isPackage != true, values.isHidden != true else { excluded = true; break }
            }
            guard !excluded else { continue }
            guard let values = try? url.resourceValues(forKeys: keys) else { failures += 1; continue }
            guard values.isHidden != true, values.isSymbolicLink != true,
                  values.isDirectory == true || values.isRegularFile == true else { continue }
            additions.append(CatalogEntry(url: url, directory: values.isDirectory == true))
            if values.isDirectory == true {
                directories.append(path + "/")
                if !excludedDirectoryNames.contains(url.lastPathComponent), values.isPackage != true {
                    let subtree = scan(roots: [URL(fileURLWithPath: path, isDirectory: true)], limit: max(0, limit - additions.count))
                    additions += subtree.entries
                    failures += subtree.unreadable
                    capped = capped || subtree.capped
                }
            }
        }
        var entries = previous.filter { entry in
            !removed.contains(entry.path) && !directories.contains(where: entry.path.hasPrefix)
        }
        if entries.count + additions.count > limit { capped = true }
        entries.append(contentsOf: additions.prefix(max(0, limit - entries.count)))
        return CatalogSnapshot(roots: paths, entries: entries, updated: Date(), unreadable: failures, capped: capped)
    }
}
