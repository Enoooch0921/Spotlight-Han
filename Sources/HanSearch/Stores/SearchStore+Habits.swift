import Foundation
import HanSearchCore

extension SearchStore {
    func habitCandidate(_ item: SearchItem) -> HabitCandidate {
        let identity = item.isApplication ? "app:" + (item.applicationIdentifier ?? item.url.path) : "file:" + item.id
        return HabitCandidate(id: item.id, identity: identity, title: item.name, kind: item.isApplication ? .app : .file, aliases: item.rankingAliases + aliases.aliases(for: identity), foldedTitle: item.catalogName)
    }
    func habitCandidate(_ item: QuickResult) -> HabitCandidate? {
        let kinds: [(String, SearchResultKind)] = [("note:", .note), ("contact:", .contact), ("event:", .calendar), ("reminder:", .reminder), ("mail:", .mail), ("shortcut:", .shortcut)]
        guard let kind = kinds.first(where: { item.id.hasPrefix("quick:" + $0.0) })?.1 else { return nil }
        return HabitCandidate(id: item.id, identity: item.id, title: item.title, kind: kind, aliases: aliases.aliases(for: item.id))
    }
    var orderedSearchIDs: [String] {
        let primaryQuickResults = allQuickResults.filter { $0.id != translationResult?.id }
        let translationIDs = translationResult.map { [$0.id] } ?? []
        let original = primaryQuickResults.map(\.id) + results.map(\.id) + translationIDs
        // Between keystrokes there is often only a calculator value, or no
        // result yet. File rows still need the visibility checks below.
        if results.isEmpty && primaryQuickResults.count <= 1 { return original }
        var priorities: [String: Int] = [:]
        for item in primaryQuickResults { priorities[item.id] = item.supplement?.kind.priority }
        for item in results { priorities[item.id] = item.supplement?.kind.priority }
        let lowered = habits.history.loweredFiles(query: query, ids: results.map(\.id))
        func applyCorrections(_ ids: [String]) -> [String] {
            guard !lowered.isEmpty || (!favorites.isEmpty && fileSort == .relevance) else { return ids }
            let ordinary = ids.filter { !lowered.contains($0) }
            if favorites.isEmpty || fileSort != .relevance { return ordinary + ids.filter(lowered.contains) }
            return ordinary.filter(favorites.contains) + ordinary.filter { !favorites.contains($0) } + ids.filter(lowered.contains)
        }
        func primaryFirst(_ ids: [String]) -> [String] {
            if priorities.isEmpty { return applyCorrections(ids) }
            let groups = Dictionary(grouping: ids) { priorities[$0] ?? 0 }
            return groups.keys.sorted().flatMap { applyCorrections(groups[$0] ?? []) }
        }
        // Explicit calendar chronology and clipboard order remain authoritative.
        guard mode != .clipboard else { return original }
        guard mode != .calendar else { return primaryFirst(primaryQuickResults.map(\.id) + results.map(\.id)) + translationIDs }
        let candidates = primaryQuickResults.compactMap { habitCandidate($0) } + results.map { habitCandidate($0) }
        let eligible = Set(candidates.map(\.id))
        let fixed = primaryQuickResults.filter { !eligible.contains($0.id) }.map(\.id)
        var ranked = habits.ordered(candidates, query: matchText)
        let model = ModelSearch.Query(matchText)
        if model.isIdentifier {
            var tiers: [String: Int] = [:]
            for item in results {
                let verified: Bool = { if case .match = documentPreviews[item.id] { return true }; return false }()
                tiers[item.id] = model.matches(item.name) ? 0 : (verified || model.matches(item.excerpt)) ? 1 : 2
            }
            for item in allQuickResults { tiers[item.id] = model.matches(item.title) ? 0 : model.matches(item.subtitle) ? 1 : 2 }
            ranked = ranked.enumerated().sorted { a, b in
                let left = tiers[a.element] ?? 2, right = tiers[b.element] ?? 2
                return left == right ? a.offset < b.offset : left < right
            }.map(\.element)
        }
        // In All, keep the chosen calendar chronology within calendar result slots.
        let calendarIDs = candidates.filter { $0.kind == .calendar }.map(\.id)
        let calendarSet = Set(calendarIDs)
        var iterator = calendarIDs.makeIterator()
        ranked = ranked.map { calendarSet.contains($0) ? iterator.next()! : $0 }
        let otherIndexed = Set(results.filter { isOtherIndexedResult($0) }.map(\.id))
        let confirmed = fileDateOrder(ranked.filter { !otherIndexed.contains($0) })
        ranked = primaryFirst(confirmed) + (showOtherIndexedResults ? primaryFirst(fileDateOrder(ranked.filter { otherIndexed.contains($0) })) : [])
        // Hard boundary after habits, calendar slot restoration and date sorting:
        // inferred alternatives can never overtake any original-query match.
        return fixed + ranked + translationIDs
    }
    func recordHabit(_ candidate: HabitCandidate?, query: String) {
        guard let candidate else { return }
        habits.record(query: query, identity: candidate.identity, kind: candidate.kind)
    }
}
