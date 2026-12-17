import Foundation

public enum ApplicationGroup: String, CaseIterable, Sendable, Identifiable {
    case all, pinned, recent, system, work, creative, network, development, utilities, games, other
    public var id: String { rawValue }
    public static var assignable: [Self] { [.work, .creative, .network, .development, .utilities, .games, .other] }
    public var title: String {
        switch self {
        case .all: return "全部 App"
        case .pinned: return "已釘選"
        case .recent: return "最近開啟"
        case .system: return "系統內建 App"
        case .work: return "工作與學習"
        case .creative: return "影音與設計"
        case .network: return "通訊與網路"
        case .development: return "開發工具"
        case .utilities: return "系統與工具"
        case .games: return "遊戲"
        case .other: return "其他"
        }
    }
    public var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .pinned: return "pin"
        case .recent: return "clock"
        case .system: return "apple.logo"
        case .work: return "doc.text"
        case .creative: return "photo.on.rectangle"
        case .network: return "network"
        case .development: return "chevron.left.forwardslash.chevron.right"
        case .utilities: return "wrench.and.screwdriver"
        case .games: return "gamecontroller"
        case .other: return "square.dashed"
        }
    }
    public static func declared(_ category: String?) -> Self {
        let value = category?.lowercased() ?? ""
        if value.hasPrefix("public.app-category."), value == "public.app-category.games" || value.hasSuffix("-games") { return .games }
        switch value {
        case "public.app-category.business", "public.app-category.productivity", "public.app-category.education", "public.app-category.reference", "public.app-category.finance": return .work
        case "public.app-category.graphics-design", "public.app-category.photography", "public.app-category.video", "public.app-category.music", "public.app-category.entertainment": return .creative
        case "public.app-category.social-networking", "public.app-category.news": return .network
        case "public.app-category.developer-tools": return .development
        case "public.app-category.utilities", "public.app-category.weather": return .utilities
        default: return .other
        }
    }
}

/// Built once for all applications, including all alternate spellings.
public struct ApplicationQuery: Sendable {
    fileprivate struct Pattern: Sendable {
        let terms: [(String, String)]
        let phonetics: PhoneticSearch.Query
        init(_ raw: String) {
            let words = ChineseSearch.matchingTerms(ChineseSearch.normalized(raw))
            terms = words.map { ($0, ChineseSearch.compactKey(normalized: $0)) }
            phonetics = PhoneticSearch.Query(words.joined(separator: " "))
        }
    }
    fileprivate let primary: Pattern
    fileprivate let correction: SearchLexicon.TitleQuery
    fileprivate let keyboard: ZhuyinKeyboard.Query?
    fileprivate let alternatives: [(SearchSupplement, Pattern)]
    public var isEmpty: Bool { primary.terms.isEmpty }
    public init(_ raw: String) {
        primary = Pattern(raw)
        correction = SearchLexicon.TitleQuery(raw)
        keyboard = ZhuyinKeyboard.Query(raw)
        alternatives = SearchLexicon.current.alternatives(for: raw).map { ($0, Pattern($0.query)) }
    }
}

public enum ApplicationMatch: Sendable {
    case primary, supplement(SearchSupplement)
}

public struct InstalledApplication: Identifiable, Sendable, Hashable {
    public let url: URL
    public let name: String
    public let bundleID: String?
    public let declaredCategory: String?
    // The browser asks for these paths on every selection, layout, and drag.
    // Keep the original path identity even if the search item resolves a link.
    public let id: String
    public var isSystemApplication: Bool { id.hasPrefix("/System/Applications/") || bundleID == "com.apple.Safari" }
    public var preferenceID: String { if let bundleID, !bundleID.isEmpty { return bundleID }; return id }
    public var group: ApplicationGroup { ApplicationGroup.declared(declaredCategory) }
    private let folded: [String]
    private let compact: [String]
    public let aliases: [String]
    private let foldedAliases: Set<String>
    private let phonetics: [PhoneticSearch]
    public let searchItem: SearchItem
    public var compactName: String { compact[0] }
    public func hasAlias(normalized: String) -> Bool { foldedAliases.contains(normalized) }
    public init(url: URL, name: String, bundleID: String? = nil, declaredCategory: String? = nil, alternateNames: [String] = []) {
        self.url = url; self.name = name; self.bundleID = bundleID; self.declaredCategory = declaredCategory
        id = url.path
        let title = ChineseSearch.normalized(name)
        var seen = Set([title])
        let otherNames = (ApplicationAliases.localizedNames(bundleID: bundleID) + alternateNames)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(ChineseSearch.normalized($0)).inserted }
        folded = [title] + ([url.deletingPathExtension().lastPathComponent, bundleID ?? ""] + otherNames).map(ChineseSearch.normalized)
        compact = folded.map { ChineseSearch.compactKey(normalized: $0) }
        aliases = ApplicationAliases.aliases(name: name, bundleID: bundleID) + otherNames
        foldedAliases = Set(aliases.map(ChineseSearch.normalized))
        phonetics = ([name] + otherNames).map(PhoneticSearch.init)
        // Resolve path and bundle identity during the background catalog scan.
        // A broad query must not re-stat every matching package.
        let identifier = bundleID.flatMap { $0.isEmpty ? nil : $0 } ?? id
        var item = SearchItem(url: url, name: name, source: "App・繁簡比對", applicationIdentifier: identifier, applicationAliases: aliases)
        item.catalogName = title
        searchItem = item
    }
    public func matches(_ query: String) -> Bool { match(ApplicationQuery(query)) != nil }
    public func matches(terms: [String]) -> Bool { matches(terms.joined(separator: " ")) }
    public func primaryMatches(_ query: String) -> Bool { primaryMatches(ApplicationQuery.Pattern(query)) }
    private func primaryMatches(_ pattern: ApplicationQuery.Pattern) -> Bool {
        if !pattern.terms.isEmpty && phonetics.contains(where: { $0.matches(pattern.phonetics) }) { return true }
        return pattern.terms.allSatisfy { term, key in
            foldedAliases.contains(term) || folded.contains { $0.contains(term) } ||
                (!key.isEmpty && compact.contains { $0.contains(key) })
        }
    }
    public func match(_ query: ApplicationQuery) -> ApplicationMatch? {
        if primaryMatches(query.primary) { return .primary }
        if let keyboard = query.keyboard, phonetics.contains(where: { keyboard.matches($0) }) {
            return .supplement(keyboard.supplement)
        }
        for (alternative, pattern) in query.alternatives where primaryMatches(pattern) {
            return .supplement(alternative)
        }
        if let first = phonetics.first, let reason = query.correction.correction(for: name, phonetics: first) {
            return .supplement(reason)
        }
        return nil
    }
    public func supplement(for query: String) -> SearchSupplement? {
        if case let .supplement(result) = match(ApplicationQuery(query)) { return result }
        return nil
    }
    public func searchItem(query: String) -> SearchItem {
        supplement(for: query).map { searchItem.supplemented(by: $0) } ?? searchItem
    }
}

public enum ApplicationCatalog {
    /// Only conventional application folders. Packages are not traversed, so helper
    /// apps embedded in a main app do not clutter the browsing list.
    public static var defaultRoots: [URL] { [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] }
    public static func scan(roots: [URL]? = nil) -> [InstalledApplication] {
        let roots = roots ?? defaultRoots
        var apps: [String: InstalledApplication] = [:]
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" {
                guard let bundle = Bundle(url: url) else { continue }
                // Keep every declared name: an English display name can coexist
                // with a Chinese bundle name, as in Tencent Meeting.
                var names = [bundle.localizedInfoDictionary, bundle.infoDictionary].flatMap { info in
                    ["CFBundleDisplayName", "CFBundleName"].compactMap { info?[$0] as? String }
                }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                var name = names.first ?? url.deletingPathExtension().lastPathComponent
                if name == "AudioPluginHost", bundle.bundleIdentifier?.lowercased().hasPrefix("com.wavesaudio.") == true {
                    name = url.deletingPathExtension().lastPathComponent
                    names.removeAll { $0 == "AudioPluginHost" }
                }
                let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
                apps[resolved] = InstalledApplication(url: URL(fileURLWithPath: resolved), name: name, bundleID: bundle.bundleIdentifier, declaredCategory: bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String, alternateNames: names)
            }
        }
        return apps.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
