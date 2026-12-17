import Foundation

public struct SearchItem: Identifiable, Hashable, Sendable {
    public let id: String
    public internal(set) var catalogName: String?
    public let url: URL
    public let name: String
    public let source: String
    public let excerpt: String
    public let applicationIdentifier: String?
    public let applicationAliases: [String]
    public private(set) var supplement: SearchSupplement?
    public let matchPages: [Int]
    public let isOCR: Bool
    public let location: DocumentLocation?
    public let isApplication: Bool

    // Foundation can bridge a non-ASCII path as UTF-16. Keep one native
    // representation for repeated hashing during merging and lazy list layout.
    // Do not normalize the path itself or change the identity used by actions.
    private static func resultID(_ path: String) -> String {
        var id = path
        id.makeContiguousUTF8()
        return id
    }

    public init(url: URL, name: String? = nil, source: String, excerpt: String = "", applicationIdentifier: String? = nil, applicationAliases: [String] = [], supplement: SearchSupplement? = nil, matchPages: [Int] = [], isOCR: Bool = false, location: DocumentLocation? = nil) {
        self.url = url.isFileURL ? url.standardizedFileURL.resolvingSymlinksInPath() : url
        isApplication = self.url.pathExtension.lowercased() == "app"
        id = Self.resultID(self.url.path)
        catalogName = nil
        self.name = name ?? url.lastPathComponent
        self.source = source
        self.excerpt = excerpt
        self.applicationIdentifier = applicationIdentifier
        self.applicationAliases = applicationAliases
        self.supplement = supplement
        self.matchPages = matchPages; self.isOCR = isOCR; self.location = location
    }
    /// Scan already canonicalized the path and folded the title. No filesystem queries per hit.
    init(entry: CatalogEntry, source: String) {
        isApplication = entry.ext == "app"
        id = Self.resultID(entry.path)
        url = URL(fileURLWithPath: entry.path, isDirectory: entry.directory)
        name = entry.name
        catalogName = entry.foldedName
        self.source = source
        excerpt = ""; applicationIdentifier = nil; applicationAliases = []; supplement = nil
        matchPages = []; isOCR = false; location = nil
    }
    /// Installed apps already include curated and localized aliases. Ad hoc
    /// Spotlight/file results may only have a bundle name.
    public var rankingAliases: [String] {
        guard isApplication else { return [] }
        if catalogName != nil && applicationIdentifier != nil { return applicationAliases }
        return applicationAliases + ApplicationAliases.aliases(name: name, bundleID: applicationIdentifier)
    }
    public func supplemented(by match: SearchSupplement) -> SearchItem {
        var copy = self
        copy.supplement = match
        return copy
    }
}

public struct IndexedDocument: Sendable {
    public let url: URL
    public let name: String
    public let text: String
    public let normalizedName: String
    public let normalizedText: String

    public init(url: URL, text: String) {
        self.url = url.standardizedFileURL.resolvingSymlinksInPath()
        self.name = url.lastPathComponent
        self.text = text
        self.normalizedName = ChineseSearch.normalized(name)
        self.normalizedText = ChineseSearch.normalized(text)
    }

    public func match(query: String, mode: SearchMode, allowVocabulary: Bool = true) -> SearchItem? {
        if let item = literalMatch(query: query, mode: mode) { return item }
        if allowVocabulary {
            for alternative in SearchLexicon.current.alternatives(for: query) {
                if let item = literalMatch(query: alternative.query, mode: mode) { return item.supplemented(by: alternative) }
            }
        }
        return nil
    }
    private func literalMatch(query: String, mode: SearchMode) -> SearchItem? {
        let terms = ChineseSearch.matchingTerms(ChineseSearch.normalized(query))
        guard !terms.isEmpty else { return nil }
        let identifier = ModelSearch.Query(query).isIdentifier
        let nameMatch = identifier ? ModelSearch.matches(name, query: query) : terms.allSatisfy { normalizedName.contains($0) }
        let textMatch = identifier ? ModelSearch.matches(text, query: query) : terms.allSatisfy { normalizedText.contains($0) }
        switch mode {
        case .apps: guard url.pathExtension == "app", nameMatch else { return nil }
        case .names: guard nameMatch else { return nil }
        case .contents: guard textMatch else { return nil }
        case .videos: guard FileCatalog.videoExtensions.contains(url.pathExtension.lowercased()), nameMatch else { return nil }
        default: guard nameMatch || textMatch else { return nil }
        }
        // Show original text, even when the hit used a different script.
        let excerpt = textMatch ? SearchHighlight.excerpt(in: text, query: query, limit: 220) : ""
        return SearchItem(url: url, source: nameMatch && mode != .contents ? "資料夾・檔名" : "資料夾・內容", excerpt: excerpt)
    }
}
