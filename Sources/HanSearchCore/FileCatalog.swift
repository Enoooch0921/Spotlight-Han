import Foundation
import Darwin

/// Compare canonical path bytes for equal scores. Paths can share a long
/// directory prefix, so compare the contiguous buffers in one operation.
/// This key is temporary and never replaces the original filesystem path.
struct SearchPathKey {
    private let path: String

    init(_ original: String) {
        var key = original.precomposedStringWithCanonicalMapping
        key.makeContiguousUTF8()
        path = key
    }

    func precedes(_ other: Self) -> Bool {
        var left = path, right = other.path
        return left.withUTF8 { a in
            right.withUTF8 { b in
                let n = min(a.count, b.count)
                let order = n == 0 ? 0 : memcmp(a.baseAddress!, b.baseAddress!, n)
                return order == 0 ? a.count < b.count : order < 0
            }
        }
    }
}

public struct CatalogEntry: Codable, Sendable {
    public let path: String
    public let name: String
    public let foldedName: String
    public let ext: String
    public let directory: Bool
    public let phonetics: PhoneticSearch

    public init(url: URL, directory: Bool = false) {
        var scannedPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        scannedPath.makeContiguousUTF8()
        path = scannedPath
        name = url.lastPathComponent
        foldedName = ChineseSearch.normalized(name)
        ext = url.pathExtension.lowercased()
        self.directory = directory
        phonetics = PhoneticSearch(name)
    }
    private enum CodingKeys: String, CodingKey { case path, name, foldedName, ext, directory, phonetics }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path); name = try c.decode(String.self, forKey: .name)
        foldedName = try c.decode(String.self, forKey: .foldedName); ext = try c.decode(String.self, forKey: .ext)
        directory = try c.decode(Bool.self, forKey: .directory)
        phonetics = try c.decodeIfPresent(PhoneticSearch.self, forKey: .phonetics) ?? PhoneticSearch(name)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(path, forKey: .path); try c.encode(name, forKey: .name); try c.encode(foldedName, forKey: .foldedName)
        try c.encode(ext, forKey: .ext); try c.encode(directory, forKey: .directory)
        if !phonetics.pinyin.isEmpty { try c.encode(phonetics, forKey: .phonetics) }
    }
}

public struct CatalogSnapshot: Codable, Sendable {
    public let roots: [String]
    public let entries: [CatalogEntry]
    public let updated: Date
    public let unreadable: Int
    public let capped: Bool
}

public enum FileCatalog {
    public static let excludedDirectoryNames: Set<String> = ["node_modules", "Pods", "DerivedData", "venv", "__pycache__"]
    public static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "m2ts", "mpg", "mpeg", "wmv", "flv", "3gp", "ts", "mxf"]
    public static var defaultRoots: [URL] {
        CommonSearchFolder.defaultURLs
    }
    public static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.hansearch.mac/Filenames-v1.json")
    }

    public static func load(from url: URL = cacheURL) -> CatalogSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CatalogSnapshot.self, from: data)
    }

    public static func save(_ snapshot: CatalogSnapshot, to url: URL = cacheURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }

    public static func scan(roots: [URL], limit: Int = 500_000, progress: @Sendable (Int) -> Void = { _ in }) -> CatalogSnapshot {
        var entries: [CatalogEntry] = []
        var seen = Set<String>()
        var failures = 0
        var capped = false
        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else { failures += 1; continue }
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in failures += 1; return true }) else { failures += 1; continue }
            for case let url as URL in files {
                if Task<Never, Never>.isCancelled { break }
                if entries.count >= limit { capped = true; break }
                guard seen.insert(url.path).inserted else { continue }
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey]) else { failures += 1; continue }
                if values.isDirectory == true && excludedDirectoryNames.contains(url.lastPathComponent) { files.skipDescendants() }
                if values.isRegularFile == true || values.isDirectory == true {
                    entries.append(CatalogEntry(url: url, directory: values.isDirectory == true))
                    if entries.count % 1000 == 0 { progress(entries.count) }
                }
            }
            if capped { break }
        }
        return CatalogSnapshot(roots: roots.map(\.path), entries: entries, updated: Date(), unreadable: failures, capped: capped)
    }

    public static func search(_ entries: [CatalogEntry], query: String, mode: SearchMode, folder: URL? = nil, aliasPaths: Set<String> = [], filter: FileQueryFilter? = nil) -> [SearchItem] {
        guard !Task<Never, Never>.isCancelled else { return [] }
        var corrections: [SearchItem] = []
        let correction = SearchLexicon.TitleQuery(query)
        var items = searchLiteral(entries, query: query, mode: mode, folder: folder, aliasPaths: aliasPaths, filter: filter, correction: correction, corrections: &corrections)
        var seen = Set(items.map(\.id))
        for alternative in SearchLexicon.current.alternatives(for: query) where items.count < 2000 {
            guard !Task<Never, Never>.isCancelled else { return [] }
            for item in searchLiteral(entries, query: alternative.query, mode: mode, folder: folder, aliasPaths: [], filter: filter, correction: nil, corrections: &corrections) where seen.insert(item.id).inserted {
                items.append(item.supplemented(by: alternative))
                if items.count == 2000 { break }
            }
        }
        for item in corrections where items.count < 2000 && seen.insert(item.id).inserted { items.append(item) }
        return items
    }
    private static func searchLiteral(_ entries: [CatalogEntry], query: String, mode: SearchMode, folder: URL?, aliasPaths: Set<String>, filter: FileQueryFilter?, correction: SearchLexicon.TitleQuery?, corrections: inout [SearchItem]) -> [SearchItem] {
        let needle = ChineseSearch.normalized(query)
        let terms = ChineseSearch.matchingTerms(needle)
        guard !terms.isEmpty || filter != nil else { return [] }
        let prefix = folder.map { $0.path + "/" }
        let phoneticQuery = PhoneticSearch.Query(query)
        let identifier = ModelSearch.Query(query)
        // Both strings use the same compatibility normalization. A byte search avoids
        // bridging every cached name to NSString. Keep Unicode comparison for other scripts.
        let bytes = terms.map { Array($0.utf8) }
        let fast = terms.allSatisfy { $0.unicodeScalars.allSatisfy { $0.isASCII || (0x3400...0x9fff).contains($0.value) } }
        func literal(_ entry: CatalogEntry) -> Bool {
            if identifier.isIdentifier { return identifier.matches(entry.name) }
            if fast, let result = entry.foldedName.utf8.withContiguousStorageIfAvailable({ data in
                bytes.allSatisfy { term in
                    guard data.count >= term.count else { return false }
                    return term.withUnsafeBufferPointer { memmem(data.baseAddress!, data.count, $0.baseAddress!, $0.count) != nil }
                }
            }) { return result }
            return terms.allSatisfy { entry.foldedName.contains($0) }
        }
        typealias Hit = (index: Int, score: Int, path: SearchPathKey)
        var hits: [Hit] = []
        func precedes(_ a: Hit, _ b: Hit) -> Bool {
            a.score == b.score ? a.path.precedes(b.path) : a.score > b.score
        }
        let cap = 2000
        // Keep the weakest candidate at the root once the cap is reached.
        // Broad one-character queries can otherwise re-sort the same 2,000
        // long Chinese paths hundreds of times.
        func consider(_ hit: Hit) {
            if hits.count < cap {
                hits.append(hit)
                if hits.count == cap { hits.sort { precedes($1, $0) } }
                return
            }
            guard precedes(hit, hits[0]) else { return }
            var parent = 0
            while 2 * parent + 1 < hits.count {
                var child = 2 * parent + 1
                if child + 1 < hits.count, precedes(hits[child], hits[child + 1]) { child += 1 }
                if !precedes(hit, hits[child]) { break }
                hits[parent] = hits[child]
                parent = child
            }
            hits[parent] = hit
        }
        for (index, entry) in entries.enumerated() {
            if index.isMultiple(of: 64), Task.isCancelled { return [] }
            if let prefix, !entry.path.hasPrefix(prefix) { continue }
            if mode == .videos && (entry.directory || !videoExtensions.contains(entry.ext)) { continue }
            if literal(entry) || entry.phonetics.matches(phoneticQuery, allowInitials: false) ||
                (!aliasPaths.isEmpty && aliasPaths.contains(entry.path)) {
                if let filter, entry.directory || !filter.accepts(URL(fileURLWithPath: entry.path, isDirectory: false)) { continue }
                let score = entry.name == query ? 130 : entry.foldedName == needle ? 120 : entry.foldedName.hasPrefix(needle) ? 20 : 0
                if hits.count == cap && score < hits[0].score { continue }
                consider((index, score, SearchPathKey(entry.path)))
            } else if corrections.count < 50, let correction,
                      let reason = correction.correction(for: entry.name, phonetics: entry.phonetics) {
                if let filter, entry.directory || !filter.accepts(URL(fileURLWithPath: entry.path, isDirectory: false)) { continue }
                corrections.append(SearchItem(entry: entry, source: mode == .videos ? "影片" : "檔名").supplemented(by: reason))
            }
        }
        hits.sort(by: precedes)
        let source = mode == .videos ? "影片" : "檔名"
        return hits.prefix(cap).map { SearchItem(entry: entries[$0.index], source: source) }
    }
}
