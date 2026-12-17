import Foundation
import HanSearchCore

/// A single immutable input snapshot. The store owns UI state and rejects obsolete generations.
struct SearchCoordinator: Sendable {
    let term: String
    let mode: SearchMode
    let filter: FileQueryFilter?
    let applications: [InstalledApplication]
    let entries: [CatalogEntry]
    let personal: [PersonalRecord]
    let calendarSort: CalendarResultSort
    let temperature: TemperatureScale
    let aliasTargets: Set<String>
    let index: PersistentDocumentIndex
    let roots: [URL]
    let fullTextInAll: Bool
    let useSpotlight: Bool
    let cached: [SearchItem]
    let cancellation: ProcessCancellation

    struct Batch: Sendable {
        var files: [SearchItem]
        var quick: [QuickResult]
    }
    struct Result: Sendable {
        let batch: Batch
        let base: [SearchItem]
        let lookup: Bool
        let warning: String?
        let web: QuickResult?
        let elapsed: Double
    }

    private func tools() -> [QuickResult] {
        if filter != nil { return [] }
        if mode == .apps { return SystemSettingsCatalog.results(query: term) }
        guard [.all, .calendar, .reminders, .alarms].contains(mode) else { return [] }
        return QuickProvider.results(query: term, defaultTemperatureScale: temperature).filter {
            mode == .all || (!$0.id.hasPrefix("quick:system-settings:") && $0.id != "quick:settings")
        }
    }

    private func documents() throws -> SearchResponse {
        guard !roots.isEmpty, [.contents, .names, .all].contains(mode) else { return SearchResponse(items: []) }
        let scope: SearchMode = mode == .all && !fullTextInAll ? .names : mode
        do {
            return try index.search(query: term, roots: roots, mode: scope, cancellation: cancellation, filter: filter)
        } catch is CancellationError { throw CancellationError() }
        catch { return SearchResponse(items: [], warning: error.localizedDescription) }
    }

    private func otherSources() throws -> [QuickResult] {
        guard filter == nil else { return [] }
        var results = try PersonalRecord.search(personal, query: term, mode: mode, calendarSort: calendarSort,
                                                aliasTargets: aliasTargets, cancellation: cancellation)
        if mode == .all && (term.hasPrefix("define ") || term.hasPrefix("查 ")) {
            let word = term.split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
            if let definition = PersonalSources.definition(word) {
                results.append(QuickResult(id: "dictionary", title: word, subtitle: String(definition.prefix(140)), symbol: "character.book.closed", action: .details(definition), sourceApp: .dictionary))
            }
        }
        return results
    }

    enum Update: Sendable {
        case matches(Batch)
        case searchingContents(Result)
        case finished(Result, SearchResponse?)
    }

    // The worker owns both the debounce and the optional system search. The
    // caller can cancel it even before the next main run-loop turn.
    func start(silent: Bool, lexicon: SearchLexicon,
               contentSearcher: (@Sendable (String, ProcessCancellation) -> SearchResponse)?,
               receive: @escaping @MainActor @Sendable (Update) -> Void) -> Task<Void, Never> {
        Task.detached(priority: silent ? .utility : .userInitiated) {
            await withTaskCancellationHandler {
                do {
                    if !silent { try await Task.sleep(for: .milliseconds(8)) }
                    try Task.checkCancellation()
                    let local = try await SearchLexicon.$current.withValue(lexicon) {
                        try await run(silent: silent) { batch in await receive(.matches(batch)) }
                    }
                    try Task.checkCancellation()
                    guard local.lookup else { await receive(.finished(local, nil)); return }
                    let start = Date()
                    await receive(.searchingContents(local))
                    try await Task.sleep(for: .milliseconds(180))
                    try Task.checkCancellation()
                    let response = searchContents(using: contentSearcher)
                    try Task.checkCancellation()
                    // Keep local matches and the last successful supplement on a system error.
                    let additions = response.warning == nil ? response.items : cached
                    // The published list already includes the cached supplement.
                    // Reuse it on failure or when the same supplement returns.
                    let merged = additions == cached ? local.batch.files : SearchService.merge(local.base + additions, query: term)
                    try Task.checkCancellation()
                    let warnings = [local.warning, response.warning].compactMap { $0 }.joined(separator: " · ")
                    let warning = warnings.isEmpty ? (response.truncated ? "文件內文符合超過 2,000 筆，請增加關鍵字。" : nil) : warnings
                    let final = Result(batch: Batch(files: merged, quick: local.batch.quick), base: local.base,
                                       lookup: false, warning: warning, web: local.web,
                                       elapsed: local.elapsed + Date().timeIntervalSince(start) * 1000)
                    await receive(.finished(final, response))
                } catch {
                    // Cancellation never produces a late empty batch.
                    guard !Task.isCancelled, !(error is CancellationError) else { return }
                    let failed = Result(batch: Batch(files: [], quick: []), base: [], lookup: false,
                                        warning: error.localizedDescription, web: nil, elapsed: 0)
                    await receive(.finished(failed, nil))
                }
            } onCancel: { cancellation.cancel() }
        }
    }

    private func searchContents(using searcher: (@Sendable (String, ProcessCancellation) -> SearchResponse)?) -> SearchResponse {
        guard let searcher else {
            return SearchService.searchDocumentContents(query: term, cancellation: cancellation, filter: filter)
        }
        let response = searcher(term, cancellation)
        guard let filter else { return response }
        let filtered = response.items.filter { !cancellation.isCancelled && filter.accepts($0.url) }
        return SearchResponse(items: filtered, warning: response.warning, truncated: response.truncated)
    }

    private func run(silent: Bool, publish: @Sendable (Batch) async -> Void) async throws -> Result {
        try Task.checkCancellation()
        let start = Date()
        let utilities = tools()
        let exclusive = utilities.contains { ["quick:calculator", "quick:conversion", "quick:task-command"].contains($0.id) }
        let lookup = !exclusive && !term.isEmpty && useSpotlight
        var files: [SearchItem] = []
        // Personal results and warnings can arrive without adding any files.
        // Keep the ranking for this query until the underlying file set grows.
        var publishedFiles: [SearchItem]?
        var quick = utilities
        var warning: String?
        if !exclusive {
            async let documentResults = documents()
            async let personalResults = otherSources()
            if filter == nil && (mode == .all || mode == .apps) {
                files = SearchService.searchApplications(query: term, aliasTargets: aliasTargets, in: applications)
            }
            try Task.checkCancellation()
            let searchNames = !entries.isEmpty && [.all, .names, .videos].contains(mode)
            let hasMore = !roots.isEmpty || !personal.isEmpty
            if !silent && (searchNames || hasMore) && (!files.isEmpty || !quick.isEmpty) {
                let ranked = SearchService.merge(files, query: term)
                publishedFiles = ranked
                await publish(Batch(files: ranked, quick: quick))
            }
            if searchNames {
                let paths = Set(aliasTargets.filter { $0.hasPrefix("file:") }.map { String($0.dropFirst(5)) })
                let names = FileCatalog.search(entries, query: term, mode: mode, aliasPaths: paths, filter: filter)
                try Task.checkCancellation()
                if !names.isEmpty {
                    files += names
                    publishedFiles = nil
                    if !silent && hasMore {
                        let ranked = SearchService.merge(files, query: term)
                        publishedFiles = ranked
                        await publish(Batch(files: ranked, quick: quick))
                    }
                }
            }
            quick += try await personalResults
            try Task.checkCancellation()
            let response = try await documentResults
            warning = response.truncated ? "Han 內文符合超過 200 筆，請增加關鍵字" : response.warning
            if !response.items.isEmpty {
                files += response.items
                publishedFiles = nil
            }
        }
        try Task.checkCancellation()
        let web = filter == nil && mode == .all ? QuickProvider.webSearch(query: term) : nil
        let merged = lookup && !cached.isEmpty
            ? SearchService.merge(files + cached, query: term)
            : publishedFiles ?? SearchService.merge(files, query: term)
        return Result(batch: Batch(files: merged, quick: quick), base: files, lookup: lookup && !silent,
                      warning: warning, web: web, elapsed: Date().timeIntervalSince(start) * 1000)
    }
}
