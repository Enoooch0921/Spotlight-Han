import Foundation
import AppKit
import Combine
import HanSearchCore

struct UserApplicationGroup: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var symbol: String
    init(id: String, name: String, symbol: String = "folder") { self.id = id; self.name = name; self.symbol = symbol }
    enum CodingKeys: String, CodingKey { case id, name, symbol }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id); name = try container.decode(String.self, forKey: .name)
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol) ?? "folder"
    }
    static let icons = ["folder", "star", "heart", "briefcase", "doc.text", "film", "music.note", "waveform", "slider.horizontal.3", "mic", "camera", "paintbrush", "globe", "bubble.left.and.bubble.right", "cloud", "hammer", "gamecontroller", "book", "graduationcap", "house", "cross", "play.rectangle"]
}

@MainActor
final class AppLibraryStore: ObservableObject {
    @Published private(set) var applications: [InstalledApplication] = []
    @Published var group: ApplicationGroup = .all
    let cursor = ResultCursor()
    var selection: String? {
        get { cursor.id }
        set { if cursor.id != newValue { cursor.id = newValue } }
    }
    @Published var selectedCustomGroupID: String?
    @Published var isEditingCategory = false
    @Published var isPreviewingSuggestions = false
    @Published private(set) var customGroups: [UserApplicationGroup]
    @Published private(set) var categoryError = ""
    @Published private(set) var feedback = ""
    @Published private(set) var sidebarOrder: [String]
    @Published var listView: Bool { didSet { defaults.set(listView, forKey: "appLibrary.list.v1") } }
    @Published private(set) var loading = false
    @Published private(set) var error = ""
    @Published private(set) var pinned: Set<String>
    @Published private(set) var recent: [String]
    @Published private(set) var overrides: [String: String]
    private let defaults: UserDefaults
    private let loader: @Sendable () -> [InstalledApplication]
    var onOpened: ((InstalledApplication, String) -> Void)?
    var rankSearch: (([InstalledApplication], String) -> [InstalledApplication])?
    var customAliases: ((InstalledApplication) -> [String])? { didSet { invalidateMatches() } }
    var lexicon = SearchLexicon() { didSet { invalidateMatches(); objectWillChange.send() } }
    var onReload: (() -> Void)?
    private let watcher = DocumentIndexWatcher()
    private var pendingReload = false
    private var cachedMatches: (query: String, apps: [InstalledApplication], supplements: [String: SearchSupplement])?
    func invalidateMatches() { cachedMatches = nil }
    func monitorInstallations() {
        watcher.start(roots: ApplicationCatalog.defaultRoots, excluded: FileCatalog.cacheURL, reconcile: false) { [weak self] in
            Task { @MainActor in self?.refresh(force: true) }
        }
        refresh()
    }
    private let opener: (URL) -> Bool
    private var updated: Date?
    init(defaults: UserDefaults = .standard, loader: @escaping @Sendable () -> [InstalledApplication] = { ApplicationCatalog.scan() }, opener: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.defaults = defaults; self.loader = loader; self.opener = opener
        pinned = Set(defaults.stringArray(forKey: "appLibrary.pinned.v1") ?? [])
        recent = defaults.stringArray(forKey: "appLibrary.recent.v1") ?? []
        overrides = defaults.dictionary(forKey: "appLibrary.groups.v1") as? [String: String] ?? [:]
        var seen = Set<String>()
        customGroups = (defaults.data(forKey: "appLibrary.customGroups.v1").flatMap { try? JSONDecoder().decode([UserApplicationGroup].self, from: $0) } ?? [])
            .filter { $0.id.hasPrefix("custom:") && !$0.name.isEmpty && seen.insert($0.id).inserted }
        sidebarOrder = defaults.stringArray(forKey: "appLibrary.sidebarOrder.v1") ?? []
        listView = defaults.bool(forKey: "appLibrary.list.v1")
    }
    func refresh(force: Bool = false) {
        if loading { pendingReload = pendingReload || force; return }
        if !force, let updated, Date().timeIntervalSince(updated) < 300 { return }
        loading = true
        let loader = loader
        Task {
            let apps = await Task.detached(priority: .utility, operation: loader).value
            let changed = applications != apps
            if changed { invalidateMatches(); applications = apps }
            updated = Date(); loading = false
            if !apps.contains(where: { $0.id == selection }) { selection = items(query: "").first?.id }
            if changed { onReload?() }
            if pendingReload { pendingReload = false; refresh(force: true) }
        }
    }
    func category(_ app: InstalledApplication) -> ApplicationGroup {
        if let group = ApplicationGroup(rawValue: categoryID(app)) { return group }
        return app.group
    }
    func categoryID(_ app: InstalledApplication) -> String {
        if let id = overrides[app.preferenceID], canAssign(id) { return id }
        return app.group.rawValue
    }
    var selectedTitle: String { customGroups.first { $0.id == selectedCustomGroupID }?.name ?? L.text(group.title) }
    func select(_ group: ApplicationGroup) {
        if selectedCustomGroupID != nil { selectedCustomGroupID = nil }
        if self.group != group { self.group = group }
    }
    func selectCustom(_ id: String) { guard customGroups.contains(where: { $0.id == id }) else { return }; group = .all; selectedCustomGroupID = id }
    func isPinned(_ app: InstalledApplication) -> Bool { pinned.contains(app.preferenceID) }
    private func matching(_ query: String) -> [InstalledApplication] {
        if query.isEmpty { return applications }
        if let cachedMatches, cachedMatches.query == query { return cachedMatches.apps }
        let prepared = SearchLexicon.$current.withValue(lexicon) { ApplicationQuery(query) }
        if prepared.isEmpty { return applications }
        let needle = ChineseSearch.applicationKey(query)
        let aliasNeedle = ChineseSearch.normalized(query).trimmingCharacters(in: .whitespacesAndNewlines)
        var supplements: [String: SearchSupplement] = [:]
        var scored: [(app: InstalledApplication, score: Int)] = []
        for app in applications {
            let extra = customAliases?(app) ?? []
            let manual = extra.contains { ChineseSearch.normalized($0) == aliasNeedle }
            guard let match = manual ? ApplicationMatch.primary : app.match(prepared) else { continue }
            if case .supplement(let reason) = match { supplements[app.id] = reason }
            let name = app.compactName
            let alias = manual || app.hasAlias(normalized: aliasNeedle)
            let score = app.name == query ? 5 : name == needle ? 4 : alias ? 3 : name.hasPrefix(needle) ? 2 : name.contains(needle) ? 1 : 0
            scored.append((app, score))
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            let order = a.app.name.localizedStandardCompare(b.app.name)
            return order == .orderedSame ? a.app.id < b.app.id : order == .orderedAscending
        }
        let apps = scored.map(\.app)
        cachedMatches = (query, apps, supplements)
        return apps
    }
    // One pass per sidebar render. Category counts do not require ranking or sorting.
    func counts(query: String) -> [String: Int] {
        let apps = matching(query)
        let recentIDs = Set(recent)
        var counts = [ApplicationGroup.all.rawValue: apps.count]
        for app in apps {
            if isPinned(app) { counts[ApplicationGroup.pinned.rawValue, default: 0] += 1 }
            if recentIDs.contains(app.preferenceID) { counts[ApplicationGroup.recent.rawValue, default: 0] += 1 }
            if app.isSystemApplication { counts[ApplicationGroup.system.rawValue, default: 0] += 1 }
            counts[categoryID(app), default: 0] += 1
        }
        return counts
    }
    func items(query: String, group requested: ApplicationGroup? = nil, custom: String? = nil) -> [InstalledApplication] {
        let scope = requested ?? group
        let customID = custom ?? (requested == nil ? selectedCustomGroupID : nil)
        if query.isEmpty, customID == nil, scope == .all { return applications }
        let matches = matching(query).filter { app in
            if let customID { return categoryID(app) == customID }
            switch scope {
            case .all: return true
            case .pinned: return isPinned(app)
            case .recent: return recent.contains(app.preferenceID)
            case .system: return app.isSystemApplication
            default: return categoryID(app) == scope.rawValue
            }
        }
        let ranked: [InstalledApplication]
        if customID == nil && scope == .recent {
            ranked = matches.sorted { (recent.firstIndex(of: $0.preferenceID) ?? .max) < (recent.firstIndex(of: $1.preferenceID) ?? .max) }
        } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ranked = rankSearch?(matches, query) ?? matches
        } else { return matches }
        guard let cache = cachedMatches, cache.query == query, !cache.supplements.isEmpty else { return ranked }
        return ranked.sorted { (cache.supplements[$0.id]?.kind.priority ?? 0) < (cache.supplements[$1.id]?.kind.priority ?? 0) }
    }
    func supplement(for app: InstalledApplication, query: String) -> SearchSupplement? {
        if query.isEmpty { return nil }
        if let cachedMatches, cachedMatches.query == query { return cachedMatches.supplements[app.id] }
        if ApplicationAliases.matches(query, aliases: customAliases?(app) ?? []) { return nil }
        return SearchLexicon.$current.withValue(lexicon) { app.supplement(for: query) }
    }
    func setCategory(_ app: InstalledApplication, group: ApplicationGroup?) {
        if let group, ApplicationGroup.assignable.contains(group) { overrides[app.preferenceID] = group.rawValue }
        else { overrides[app.preferenceID] = nil }
        defaults.set(overrides, forKey: "appLibrary.groups.v1")
    }
    func setCategory(_ app: InstalledApplication, id: String) {
        guard canAssign(id) else { return }
        overrides[app.preferenceID] = id
        defaults.set(overrides, forKey: "appLibrary.groups.v1")
    }
    private func canAssign(_ id: String) -> Bool {
        ApplicationGroup.assignable.contains { $0.rawValue == id } || customGroups.contains { $0.id == id }
    }
    var orderedCategoryIDs: [String] {
        let available = customGroups.map(\.id) + ApplicationGroup.allCases.map(\.rawValue)
        var seen = Set<String>()
        return (sidebarOrder + available).filter { available.contains($0) && seen.insert($0).inserted }
    }
    func canDrop(to id: String) -> Bool { orderedCategoryIDs.contains(id) }
    func acceptsDrop(_ values: [String], to id: String) -> Bool {
        if values.count == 1, let value = values.first, value.hasPrefix("han-category:") {
            return orderedCategoryIDs.contains(String(value.dropFirst("han-category:".count))) && orderedCategoryIDs.contains(id)
        }
        return (id == ApplicationGroup.pinned.rawValue || canAssign(id)) && values.contains { value in
            value.hasPrefix("han-app:") && applications.contains { $0.id == String(value.dropFirst("han-app:".count)) }
        }
    }
    @discardableResult func drop(_ values: [String], to id: String) -> Bool {
        if let value = values.first, values.count == 1, value.hasPrefix("han-category:") {
            let sourceID = String(value.dropFirst("han-category:".count))
            var order = orderedCategoryIDs
            guard let source = order.firstIndex(of: sourceID), let target = order.firstIndex(of: id) else { return false }
            guard source != target else { return true }
            order.insert(order.remove(at: source), at: target)
            sidebarOrder = order; defaults.set(order, forKey: "appLibrary.sidebarOrder.v1")
            feedback = "已調整分類順序"; return true
        }
        guard id == ApplicationGroup.pinned.rawValue || canAssign(id) else { return false }
        let ids = Set(values.filter { $0.hasPrefix("han-app:") }.map { String($0.dropFirst("han-app:".count)) })
        let apps = applications.filter { ids.contains($0.id) }
        guard !apps.isEmpty else { return false }
        for app in apps {
            if id == ApplicationGroup.pinned.rawValue { pinned.insert(app.preferenceID) }
            else { overrides[app.preferenceID] = id }
        }
        defaults.set(pinned.sorted(), forKey: "appLibrary.pinned.v1")
        defaults.set(overrides, forKey: "appLibrary.groups.v1")
        let title = customGroups.first { $0.id == id }?.name ?? L.text(ApplicationGroup(rawValue: id)?.title ?? "其他")
        feedback = L.format("已移至「%@」", title); return true
    }
    @discardableResult func createCategory(_ name: String, symbol: String = "folder") -> UserApplicationGroup? {
        guard let name = validatedName(name, excluding: nil) else { return nil }
        let value = UserApplicationGroup(id: "custom:" + UUID().uuidString, name: name, symbol: UserApplicationGroup.icons.contains(symbol) ? symbol : "folder")
        customGroups.append(value); saveCustomGroups(); selectCustom(value.id); return value
    }
    @discardableResult func renameCategory(_ id: String, name: String, symbol: String? = nil) -> Bool {
        guard let index = customGroups.firstIndex(where: { $0.id == id }), let name = validatedName(name, excluding: id) else { return false }
        customGroups[index].name = name
        if let symbol, UserApplicationGroup.icons.contains(symbol) { customGroups[index].symbol = symbol }
        saveCustomGroups(); return true
    }
    func deleteCategory(_ id: String) {
        guard customGroups.contains(where: { $0.id == id }) else { return }
        customGroups.removeAll { $0.id == id }; sidebarOrder.removeAll { $0 == id }
        defaults.set(sidebarOrder, forKey: "appLibrary.sidebarOrder.v1")
        overrides = overrides.filter { $0.value != id }
        defaults.set(overrides, forKey: "appLibrary.groups.v1"); saveCustomGroups()
        if selectedCustomGroupID == id { select(.all) }
        feedback = "已刪除分類；App 已回到原始分類"
    }
    func suggestedApps(_ suggestion: ApplicationSuggestion) -> [InstalledApplication] { applications.filter { suggestion.matches($0) } }
    @discardableResult func applySuggestions(_ suggestions: [ApplicationSuggestion]) -> Int {
        var count = 0
        for suggestion in suggestions {
            let apps = suggestedApps(suggestion)
            guard !apps.isEmpty else { continue }
            let id = "custom:suggested." + suggestion.rawValue
            if !customGroups.contains(where: { $0.id == id }) {
                let base = L.text(suggestion.title)
                var name = base, suffix = 2
                while customGroups.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { name = base + " (\(suffix))"; suffix += 1 }
                customGroups.append(UserApplicationGroup(id: id, name: name, symbol: suggestion.symbol))
            }
            for app in apps where overrides[app.preferenceID] == nil {
                overrides[app.preferenceID] = id; count += 1
            }
        }
        saveCustomGroups(); defaults.set(overrides, forKey: "appLibrary.groups.v1")
        feedback = L.format("已整理 %@ 個 App；保留原本手動分類", String(count))
        return count
    }
    func clearCategoryError() { categoryError = "" }
    private func validatedName(_ input: String, excluding: String?) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty && name.count <= 30 else { categoryError = "分類名稱需為 1–30 個字"; return nil }
        let names = customGroups.filter { $0.id != excluding }.map(\.name) + ApplicationGroup.allCases.flatMap { [$0.title, L.text($0.title)] }
        guard !names.contains(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { categoryError = "已有同名分類，請換個名稱"; return nil }
        categoryError = ""; return name
    }
    private func saveCustomGroups() { if let data = try? JSONEncoder().encode(customGroups) { defaults.set(data, forKey: "appLibrary.customGroups.v1") } }
    func togglePin(_ app: InstalledApplication) {
        if !pinned.insert(app.preferenceID).inserted { pinned.remove(app.preferenceID) }
        defaults.set(pinned.sorted(), forKey: "appLibrary.pinned.v1")
    }
    @discardableResult func open(_ app: InstalledApplication, query: String = "") -> Bool {
        guard opener(app.url) else { error = "無法開啟 App；可能已移動或刪除，請更新清單。"; return false }
        recordOpened(app); onOpened?(app, query)
        return true
    }
    func recordOpened(_ app: InstalledApplication) {
        error = ""; recent.removeAll { $0 == app.preferenceID }; recent.insert(app.preferenceID, at: 0)
        recent = Array(recent.prefix(20)); defaults.set(recent, forKey: "appLibrary.recent.v1")
    }
    func selectFirst(query: String) { selection = items(query: query).first?.id }
    func move(_ offset: Int, query: String) {
        let apps = items(query: query); guard !apps.isEmpty else { selection = nil; return }
        let index = apps.firstIndex { $0.id == selection } ?? (offset > 0 ? -offset : 0)
        selection = apps[min(max(index + offset, 0), apps.count - 1)].id
    }
    func selected(query: String) -> InstalledApplication? {
        let apps = items(query: query)
        return apps.first { $0.id == selection } ?? apps.first
    }
}
