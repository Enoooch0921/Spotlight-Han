import Foundation
import Combine
import HanSearchCore

@MainActor final class SearchAliasStore: ObservableObject {
    @Published private(set) var values: [String: [String]]
    private let defaults: UserDefaults
    private var targetsByAlias: [String: Set<String>] = [:]
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = defaults.dictionary(forKey: "searchAliases.v1") as? [String: [String]] ?? [:]
        for (target, names) in values {
            for name in names { targetsByAlias[ChineseSearch.normalized(name), default: []].insert(target) }
        }
    }
    func aliases(for identity: String) -> [String] { values[identity] ?? [] }
    static func parse(_ text: String) -> [String]? {
        let parts = text.components(separatedBy: CharacterSet(charactersIn: ",，、\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard parts.count <= 8, parts.allSatisfy({ $0.count <= 32 && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }) else { return nil }
        var seen = Set<String>()
        return parts.filter { seen.insert(ChineseSearch.normalized($0)).inserted }
    }
    @discardableResult func set(_ aliases: [String], for identity: String) -> Bool {
        guard !identity.isEmpty, let valid = Self.parse(aliases.joined(separator: ",")), values[identity] != nil || values.count < 2000 || valid.isEmpty else { return false }
        for name in values[identity] ?? [] {
            let key = ChineseSearch.normalized(name)
            targetsByAlias[key]?.remove(identity)
            if targetsByAlias[key]?.isEmpty == true { targetsByAlias[key] = nil }
        }
        for name in valid { targetsByAlias[ChineseSearch.normalized(name), default: []].insert(identity) }
        if valid.isEmpty { values.removeValue(forKey: identity) } else { values[identity] = valid }
        defaults.set(values, forKey: "searchAliases.v1"); return true
    }
    func matchingTargets(_ query: String) -> Set<String> {
        let key = ChineseSearch.normalized(query).trimmingCharacters(in: .whitespacesAndNewlines)
        return targetsByAlias[key] ?? []
    }
}
