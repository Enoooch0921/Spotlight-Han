import AppKit
import SwiftUI
import HanSearchCore
import EventKit
import Combine
import Observation

/// Only the focused rows, preview, selection indicator and footer observe this.
/// Cursor movement never invalidates the entire ObservableObject.
@MainActor @Observable final class ResultCursor {
    @MainActor @Observable final class Row {
        var selected: Bool
        init(_ selected: Bool) { self.selected = selected }
    }
    // A lazy stack can retain dozens of rows. Only the old and new row
    // should invalidate when holding an arrow key.
    private let rows = NSMapTable<NSString, Row>.strongToWeakObjects()
    // Building a new lazy row must not subscribe the enclosing stack to id.
    @ObservationIgnored private var selectedKey: String?
    var isRepeating = false
    var id: String? {
        didSet {
            selectedKey = id
            if let oldValue { rows.object(forKey: oldValue as NSString)?.selected = false }
            if let id { rows.object(forKey: id as NSString)?.selected = true }
        }
    }
    func row(_ key: String) -> Row {
        if let row = rows.object(forKey: key as NSString) { return row }
        let row = Row(selectedKey == key)
        rows.setObject(row, forKey: key as NSString)
        return row
    }
    var armed = false
}

@MainActor
final class SearchStore: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { invalidateInputResults() } } }
    @Published var mode: SearchMode = .all { didSet { if mode != oldValue { invalidateInputResults() } } }
    @Published var reopenBehavior: SearchReopenBehavior = .timed {
        didSet { taskPreferences.set(reopenBehavior.rawValue, forKey: "searchReopenBehavior.v1") }
    }
    @Published var reopenRetention: TimeInterval = 180 {
        didSet { taskPreferences.set(reopenRetention, forKey: "searchReopenRetention.v1") }
    }
    @Published var defaultSearchMode: SearchMode = .all {
        didSet { taskPreferences.set(defaultSearchMode.rawValue, forKey: "defaultSearchMode.v1") }
    }
    var launcherSessionOpen = false
    @Published var headerExpanded = false
    var launcherLastDismissed: Date?
    @Published var results: [SearchItem] = [] { didSet { cachedResults = nil; cacheDocumentFilenameMatches(); refreshFileDates() } }
    @Published var fileSort: FileResultSort = .relevance {
        didSet { cachedResults = nil; taskPreferences.set(fileSort.rawValue, forKey: "fileResultSort.v1"); refreshFileDates(); onLayoutChanged?() }
    }
    @Published var fileDates: [String: Date] = [:] { didSet { cachedResults = nil } }
    @Published var readingFileDates = false
    var fileDatesTask: Task<Void, Never>?
    var fileDatesGeneration = UUID()
    var documentFilenameMatches = Set<String>() { didSet { cachedResults = nil } }
    @Published var documentPreviews: [String: DocumentPreview] = [:] { didSet { cachedResults = nil } }
    @Published var verifyingDocumentContents = false
    @Published var documentVerificationCompleted = 0
    @Published var documentVerificationTotal = 0
    @Published var showOtherIndexedResults = false { didSet { cachedResults = nil } }
    var documentVerificationTask: Task<Void, Never>?
    var documentVerificationGeneration = UUID()
    var documentVerificationQuery = ""
    var documentVerificationStarted = Date.distantPast
    @Published var quickResults: [QuickResult] = [] { didSet { cachedResults = nil } }
    @Published var translationResult: QuickResult? { didSet { cachedResults = nil } }
    @Published var translationExpanded = false { didSet { if translationExpanded != oldValue { onLayoutChanged?() } } }
    @Published var currencyResults: [QuickResult] = [] { didSet { cachedResults = nil } }
    @Published var temperaturePreference: TemperaturePreference = .system {
        didSet { taskPreferences.set(temperaturePreference.rawValue, forKey: "temperaturePreference.v1"); search() }
    }
    @Published var currencyTargets: [String] = {
        let saved = CurrencyQuery.cleanTargets(UserDefaults.standard.stringArray(forKey: "currencyTargets.v1") ?? CurrencyQuery.defaultTargets)
        return saved.isEmpty ? CurrencyQuery.defaultTargets : saved
    }()
    @Published var translationEnabled = UserDefaults.standard.object(forKey: "translationEnabled.v1") as? Bool ?? true {
        didSet { UserDefaults.standard.set(translationEnabled, forKey: "translationEnabled.v1") }
    }
    var prepareTranslation: ((String) -> Void)?
    var allQuickResults: [QuickResult] { currencyResults + [translationResult].compactMap { $0 } + quickResults }
    private var currencyTask: Task<Void, Never>?
    private var currencyQuery = ""
    let cursor = ResultCursor()
    var selection: String? {
        get { cursor.id }
        set {
            select(newValue, repeating: false)
        }
    }
    var previewSelectionArmed: Bool {
        get { cursor.armed }
        set { if cursor.armed != newValue { cursor.armed = newValue } }
    }
    var toggleFilePreview: (() -> Void)?
    var dismissFilePreview: (() -> Void)?
    var previewSelectionChanged: (() -> Void)?
    @Published var searching = false
    @Published var showSearchActivity = false
    @Published var searchPhase = ""
    var clearingIndex = false
    @Published var indexing = false
    @Published var folder: URL?
    @Published var notice = ""
    @Published var indexNotice = ""
    @Published var documentRoots: [URL] = []
    @Published var unavailableDocumentRoots: [URL] = []
    @Published var indexSnapshot = DocumentIndexSnapshot()
    @Published var indexPaused = false
    @Published var ocrEnabled = true {
        didSet { taskPreferences.set(ocrEnabled, forKey: "documentOCR.v1"); reviewOCRResources() }
    }
    @Published var ocrAllowBattery = false {
        didSet { taskPreferences.set(ocrAllowBattery, forKey: "documentOCRBattery.v1"); reviewOCRResources() }
    }
    @Published var ocrIdleOnly = false {
        didSet { taskPreferences.set(ocrIdleOnly, forKey: "documentOCRIdleOnly.v1"); reviewOCRResources() }
    }
    @Published var ocrProtectWork = true {
        didSet { taskPreferences.set(ocrProtectWork, forKey: "documentOCRProtectWork.v1"); reviewOCRResources() }
    }
    @Published var ocrProtectAudio = true {
        didSet { taskPreferences.set(ocrProtectAudio, forKey: "documentOCRProtectAudio.v1"); reviewOCRResources() }
    }
    @Published var ocrWorkActivity = OCRWorkActivity()
    let ocrWorkMonitor: OCRWorkActivityMonitor?
    @Published var ocrWorkDecision: OCRWorkDecision = .waitingForPower
    let ocrResourcePolicy: OCRResourcePolicy
    let ocrWorkScheduler: OCRWorkScheduler
    @Published var indexCurrentFile = ""
    @Published var indexCurrentPage = 0
    @Published var indexTotalPages = 0
    @Published var indexRecognizing = false
    @Published var indexStorageMB = 500 {
        didSet { taskPreferences.set(indexStorageMB, forKey: "documentIndexStorageMB.v1") }
    }
    @Published var spotlightSupplement = false {
        didSet { taskPreferences.set(spotlightSupplement, forKey: "spotlightSupplement.v1"); cachedGlobalQuery = nil; cachedGlobalContents = []; search() }
    }
    let documentIndexURL: URL
    var documentIndex: PersistentDocumentIndex { PersistentDocumentIndex(databaseURL: documentIndexURL, limitBytes: Int64(indexStorageMB) * 1_000_000, ocrEnabled: ocrEnabled, ocrScheduler: ocrWorkScheduler) }
    var documentIndexRoots: [URL] { documentRoots.isEmpty ? folder.map { [$0] } ?? [] : documentRoots }
    let documentWatcher = DocumentIndexWatcher()
    var documentIndexTask: Task<Void, Never>?
    var documentIndexCancellation: ProcessCancellation?
    var documentIndexGeneration = UUID()
    var documentChangeTask: Task<Void, Never>?
    var documentChangePending = false
    @Published var documentIssues: [DocumentReadIssue] = []
    @Published var documentIndexCapped = false
    @Published var fullTextInAll = true {
        didSet { taskPreferences.set(fullTextInAll, forKey: "fullTextInAll.v1"); search() }
    }
    @Published var hotkeyNotice = "⌃⌥Space"
    @Published var hotkeyError = "" { didSet { onLayoutChanged?() } }
    let subtitlePlayback = SubtitlePlayback()
    let loginItem = LoginItemService()
    let appLibrary = AppLibraryStore()
    let habits: SearchHabitStore
    let aliases: SearchAliasStore
    @Published private(set) var synonyms: [SearchLexicon.Pair] = []
    func saveSynonyms(_ pairs: [SearchLexicon.Pair]) {
        guard pairs.count <= 200, let data = try? JSONEncoder().encode(pairs) else { return }
        taskPreferences.set(data, forKey: "searchSynonyms.v1")
        synonyms = pairs
        appLibrary.lexicon = SearchLexicon(pairs: pairs)
        search()
    }
    private var habitsObservation: AnyCancellable?
    private var aliasesObservation: AnyCancellable?
    let appUpdater = AppUpdateService()
    let onboarding: OnboardingProgress
    var showOnboarding: (() -> Void)?
    @Published var settingsPage: SettingsPage = .general
    var onboardingPresented = false
    @Published var interfaceLanguage = L.language {
        didSet { UserDefaults.standard.set(interfaceLanguage.rawValue, forKey: "interfaceLanguage.v1") }
    }
    @Published var translationSource = UserDefaults.standard.string(forKey: "translationSource.v1") ?? "auto" {
        didSet { UserDefaults.standard.set(translationSource, forKey: "translationSource.v1") }
    }
    @Published var translationTarget = UserDefaults.standard.string(forKey: "translationTarget.v1") ?? "zh-Hant" {
        didSet { UserDefaults.standard.set(translationTarget, forKey: "translationTarget.v1") }
    }
    @Published var motionEnabled = UserDefaults.standard.object(forKey: "launcherMotion.v1") as? Bool ?? true {
        didSet { UserDefaults.standard.set(motionEnabled, forKey: "launcherMotion.v1") }
    }
    var changeHotkey: ((ShortcutBinding) -> Void)?
    @Published var focusToken = UUID()
    @Published var catalogStatus = "準備檔名清單…"
    @Published var catalogRefreshing = false
    @Published var catalogCount = 0
    @Published var catalogRoots: [URL] = []
    @Published var unavailableCatalogRoots: [URL] = []
    var unavailableFolderCount: Int { Set(unavailableCatalogRoots.map(\.path) + fileAccess.unavailablePaths).count }
    @Published var milliseconds: Double = 0
    @Published var personalStatus: [SearchMode: String] = [:]
    @Published var sourceHealth: [SearchMode: SourceHealth] = [:]
    @Published var calendarSort = CalendarResultSort(rawValue: UserDefaults.standard.string(forKey: "calendarResultSort.v1") ?? "") ?? .upcoming {
        didSet { UserDefaults.standard.set(calendarSort.rawValue, forKey: "calendarResultSort.v1"); refreshSearchResults() }
    }
    private var eventChangeStore: EKEventStore?
    private var eventChangeObserver: AnyCancellable?
    private var activationObserver: AnyCancellable?
    private var localeObserver: AnyCancellable?
    private var backgroundRefreshTask: Task<Void, Never>?
    var eventRefreshTask: Task<Void, Never>?
    @Published var autoRefreshEnabled = true {
        didSet { sourcePreferences.set(autoRefreshEnabled, forKey: "autoRefreshSources.v1"); configureDocumentWatcher(); configureCatalogWatcher(); if autoRefreshEnabled && !indexPaused { rebuildIndex() } }
    }
    @Published var connecting = Set<SearchMode>()
    @Published var authorizationInFlight = false
    @Published var setupRunning = false
    @Published var setupStatus = ""
    @Published var details: String? { didSet { onLayoutChanged?() } }
    @Published var clockSetupPending = false
    @Published var actionInFlight = false
    @Published var composerMode: TaskComposerMode?
    @Published var composerDraft: TaskDraft?
    @Published var composerReviewing = false
    @Published var composerParsing = false
    @Published var composerError = ""
    @Published var composerCreated: String?
    var composerTask: Task<Void, Never>?
    var composerGeneration = UUID()
    var composerWantsReview = false
    var composerInput: String?
    let naturalTaskParser = NaturalTaskParser()
    var showLauncher: (() -> Void)?
    let taskWriter: (@MainActor (TaskPlan) async throws -> String)?
    let taskPreferences: UserDefaults
    let eventCalendarLoader: @MainActor () -> [TaskCalendarChoice]
    @Published var defaultEventCalendarID = "" {
        didSet { taskPreferences.set(defaultEventCalendarID, forKey: "defaultEventCalendarID.v1") }
    }
    @Published var eventCalendarChoices: [TaskCalendarChoice] = []
    @Published var calendarSelectionBusy = false
    @Published var calendarSelectionError = ""
    var settingsPresented = false
    var helpPresented = false
    @Published var clipboardEnabled = false {
        didSet { if oldValue != clipboardEnabled { updateClipboard() } }
    }
    @Published private(set) var clipboardAccessDenied = false
    var onLayoutChanged: (() -> Void)?
    var onCategoryChanged: (() -> Void)?
    // Only explicit, empty-query category switches know the target height
    // before search results arrive. Leave ordinary typing on the coalesced path.
    func chooseCategory(_ next: SearchMode) {
        guard mode != next else { return }
        mode = next
        if query.isEmpty, next == .apps || next == .names || next == .all {
            onCategoryChanged?()
        }
    }
    var hideLauncher: (() -> Void)?
    var dismissLauncher: (() -> Void)?
    var prepareSystemAuthorization: (() -> Void)?
    var prepareSourceAuthorization: (() -> Void)?
    var finishSourceAuthorization: ((_ resolved: Bool) -> Void)?
    var settingsVisibilityChanged: ((Bool) -> Void)?
    var sourceQueue = SourceConnectionQueue()
    var sourceTask: Task<Void, Never>?
    var connectionGeneration = UUID()
    var sourceReading = false
    var sourceOwnsAuthorization = false
    var batchSources: [SearchMode] = []
    var notesReadState: NotesReadState?
    var eventWorkers: [SearchMode: Task<Void, Never>] = [:]
    var eventWorkerTokens: [SearchMode: UUID] = [:]
    let resultOpener: (URL) -> Bool
    private let noteOpener: @Sendable (String) async throws -> Void
    private let contentSearcher: (@Sendable (String, ProcessCancellation) -> SearchResponse)?
    let documentPreviewLoader: @Sendable (URL, String) async -> DocumentPreview
    let fileCreationDateLoader: @Sendable (URL) async -> Date?
    var cachedGlobalQuery: String?
    var cachedGlobalContents: [SearchItem] = []
    let sourcePreferences: UserDefaults
    let sourceAccessCheck: @MainActor (SearchMode) -> Bool
    let sourcePermissionFailure: @MainActor (SearchMode) -> SourceAccessFailure
    let sourceAuthorizer: @MainActor (SearchMode) async throws -> Void
    let eventSourceLoader: @MainActor (SearchMode) async throws -> PersonalLoad
    let fileAccess: FileAccessBookmarks
    var entries: [CatalogEntry] = []
    var personal: [PersonalRecord] = []
    private struct Clip: Identifiable {
        let id = UUID()
        let text: String
    }
    private var clips: [Clip] = []
    var hasClipboardHistory: Bool { !clips.isEmpty }
    private let clipboard = ClipboardHistory()
    var lastFullCatalogScan = Date.distantPast
    let catalogWatcher = DocumentIndexWatcher()
    let catalogCacheURL: URL
    var catalogChanges = Set<String>()
    var catalogResetPending = false
    var catalogChangeTask: Task<Void, Never>?
    var watchedCatalogRoots: [URL] = []
    private var generation = UUID()
    private var searchTask: Task<Void, Never>?
    private var searchActivityTask: Task<Void, Never>?
    private var resultRefreshTask: Task<Void, Never>?
    private var pendingResultsRefresh = false
    private var completedQuery: String?
    private var completedMode: SearchMode?

    init(loadSources: Bool = true, fileAccess: FileAccessBookmarks? = nil,
         taskPreferences: UserDefaults = .standard, sourcePreferences: UserDefaults = .standard,
         sourceAccessCheck: @escaping @MainActor (SearchMode) -> Bool = { PersonalSources.isAuthorized($0) },
         sourcePermissionFailure: @escaping @MainActor (SearchMode) -> SourceAccessFailure = { PersonalSources.permissionFailure($0) },
         sourceAuthorizer: @escaping @MainActor (SearchMode) async throws -> Void = { try await PersonalSources.authorize($0) },
         eventSourceLoader: @escaping @MainActor (SearchMode) async throws -> PersonalLoad = { source in
             source == .calendar ? try await PersonalSources.calendar() : try await PersonalSources.reminders()
         },
         eventCalendarLoader: @escaping @MainActor () -> [TaskCalendarChoice] = { TaskService.eventCalendars() },
         resultOpener: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
         noteOpener: @escaping @Sendable (String) async throws -> Void = { id in try await Task.detached { try PersonalSources.openNote(id) }.value },
         contentSearcher: (@Sendable (String, ProcessCancellation) -> SearchResponse)? = nil,
         documentPreviewLoader: @escaping @Sendable (URL, String) async -> DocumentPreview = { url, query in await DocumentPreviewStore.shared.preview(url: url, query: query) },
         fileCreationDateLoader: @escaping @Sendable (URL) async -> Date? = { await FileCreationDateStore.shared.date(for: $0) },
         catalogCacheURL: URL = FileCatalog.cacheURL,
         documentIndexURL: URL = PersistentDocumentIndex.defaultURL,
         ocrResourceState: @escaping @Sendable () -> OCRResourceState = { .current() },
         ocrWorkActivity: (@Sendable () -> OCRWorkActivity)? = nil,
         taskWriter: (@MainActor (TaskPlan) async throws -> String)? = nil) {
        self.resultOpener = resultOpener; self.noteOpener = noteOpener
        self.contentSearcher = contentSearcher
        self.documentPreviewLoader = documentPreviewLoader
        self.catalogCacheURL = catalogCacheURL
        self.documentIndexURL = documentIndexURL
        let allowBattery = taskPreferences.bool(forKey: "documentOCRBattery.v1")
        let idleOnly = taskPreferences.bool(forKey: "documentOCRIdleOnly.v1")
        let protectWork = taskPreferences.object(forKey: "documentOCRProtectWork.v1") as? Bool ?? true
        let protectAudio = taskPreferences.object(forKey: "documentOCRProtectAudio.v1") as? Bool ?? true
        let monitor = loadSources && ocrWorkActivity == nil ? OCRWorkActivityMonitor() : nil
        self.ocrWorkMonitor = monitor
        let workActivity: @Sendable () -> OCRWorkActivity = ocrWorkActivity ?? { monitor?.snapshot ?? OCRWorkActivity() }
        let policy = OCRResourcePolicy(allowBattery: allowBattery, idleOnly: idleOnly, protectWork: protectWork, protectAudio: protectAudio,
                                       state: ocrResourceState, activity: workActivity)
        self.ocrProtectWork = protectWork; self.ocrProtectAudio = protectAudio
        self.ocrWorkActivity = workActivity()
        self.ocrResourcePolicy = policy
        self.ocrWorkScheduler = OCRWorkScheduler { policy.decision() }
        self.ocrAllowBattery = allowBattery; self.ocrIdleOnly = idleOnly
        self.ocrWorkDecision = policy.decision()
        self.fileCreationDateLoader = fileCreationDateLoader
        self.fullTextInAll = taskPreferences.object(forKey: "fullTextInAll.v1") as? Bool ?? true
        self.splitPreview = taskPreferences.bool(forKey: "splitPreview.v1")
        self.favorites = Set(taskPreferences.stringArray(forKey: "favoriteFiles.v1") ?? [])
        self.habits = SearchHabitStore(defaults: taskPreferences)
        self.onboarding = OnboardingProgress(defaults: taskPreferences)
        self.aliases = SearchAliasStore(defaults: taskPreferences)
        if let data = taskPreferences.data(forKey: "searchSynonyms.v1"),
           let pairs = try? JSONDecoder().decode([SearchLexicon.Pair].self, from: data) {
            synonyms = Array(pairs.prefix(200))
            appLibrary.lexicon = SearchLexicon(pairs: pairs)
        }
        self.fileAccess = fileAccess ?? FileAccessBookmarks()
        self.taskWriter = taskWriter
        self.sourcePermissionFailure = sourcePermissionFailure
        self.sourcePreferences = sourcePreferences; self.sourceAccessCheck = sourceAccessCheck; self.sourceAuthorizer = sourceAuthorizer; self.eventSourceLoader = eventSourceLoader
        self.autoRefreshEnabled = sourcePreferences.object(forKey: "autoRefreshSources.v1") as? Bool ?? true
        self.taskPreferences = taskPreferences; self.eventCalendarLoader = eventCalendarLoader
        self.ocrEnabled = taskPreferences.object(forKey: "documentOCR.v1") as? Bool ?? true
        self.temperaturePreference = TemperaturePreference(rawValue: taskPreferences.string(forKey: "temperaturePreference.v1") ?? "") ?? .system
        self.reopenBehavior = SearchReopenBehavior(rawValue: taskPreferences.string(forKey: "searchReopenBehavior.v1") ?? "") ?? .timed
        let retention = taskPreferences.double(forKey: "searchReopenRetention.v1")
        self.reopenRetention = retention.isFinite && retention >= 1 ? retention : 180
        self.defaultSearchMode = SearchMode(rawValue: taskPreferences.string(forKey: "defaultSearchMode.v1") ?? "") ?? .all
        self.indexStorageMB = [100, 500, 1000, 2000].contains(taskPreferences.integer(forKey: "documentIndexStorageMB.v1")) ? taskPreferences.integer(forKey: "documentIndexStorageMB.v1") : 500
        self.spotlightSupplement = taskPreferences.object(forKey: "spotlightSupplement.v1") as? Bool ?? false
        self.fileSort = FileResultSort(rawValue: taskPreferences.string(forKey: "fileResultSort.v1") ?? "") ?? .relevance
        self.defaultEventCalendarID = taskPreferences.string(forKey: "defaultEventCalendarID.v1") ?? ""
        appLibrary.onOpened = { [weak self] app, query in
            self?.habits.record(query: query, identity: "app:" + app.preferenceID, kind: .app)
        }
        appLibrary.customAliases = { [weak self] app in self?.aliases.aliases(for: "app:" + app.preferenceID) ?? [] }
        appLibrary.rankSearch = { [weak self] apps, query in
            guard let self else { return apps }
            let candidates = apps.map { HabitCandidate(id: $0.id, identity: "app:" + $0.preferenceID, title: $0.name, kind: .app, aliases: $0.aliases + self.aliases.aliases(for: "app:" + $0.preferenceID), foldedTitle: $0.searchItem.catalogName) }
            let order = self.habits.ordered(candidates, query: query)
            let byID = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return order.compactMap { byID[$0] }
        }
        habitsObservation = habits.objectWillChange.sink { [weak self] _ in
            self?.cachedResults = nil
            DispatchQueue.main.async { self?.cachedResults = nil; self?.objectWillChange.send() }
        }
        aliasesObservation = aliases.objectWillChange.sink { [weak self] _ in
            self?.cachedResults = nil
            DispatchQueue.main.async { self?.cachedResults = nil; self?.appLibrary.invalidateMatches(); self?.objectWillChange.send(); self?.appLibrary.objectWillChange.send() }
        }
        let restoredDocuments = self.fileAccess.restoreIndexRoots(taskPreferences.stringArray(forKey: "documentIndexRoots.v1") ?? [])
        documentRoots = restoredDocuments.available; unavailableDocumentRoots = restoredDocuments.unavailable
        folder = documentRoots.first
        guard loadSources else { return }
        ocrWorkMonitor?.changed = { [weak self] in Task { @MainActor in self?.reviewOCRResources() } }
        ocrWorkMonitor?.setEnabled(ocrEnabled && ocrProtectWork && !documentIndexRoots.isEmpty)
        activationObserver = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in
            Task { @MainActor in
                self?.reconcileSourcePermissions()
                if self?.temperaturePreference == .system { self?.search(silent: true) }
            }
        }
        localeObserver = NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification).sink { [weak self] _ in
            Task { @MainActor in
                if self?.temperaturePreference == .system { self?.search(silent: true) }
            }
        }
        eventChangeStore = EventKitAccess.store
        eventChangeObserver = NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: eventChangeStore).receive(on: DispatchQueue.main).sink { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.eventSourcesDidChange()
            }
        }
        backgroundRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                self?.reviewOCRResources()
                self?.refreshAuthorizedSources()
            }
        }
        if let saved = sourcePreferences.stringArray(forKey: "enabledSources.v1") {
            let renamed = saved.map { $0 == "動作" ? SearchMode.shortcuts.rawValue : $0 }
            if renamed != saved { sourcePreferences.set(renamed, forKey: "enabledSources.v1") }
        }
        let allowed = self.fileAccess.urls
        if let saved = taskPreferences.stringArray(forKey: "indexRootPaths.v2") {
            let restored = self.fileAccess.restoreIndexRoots(saved)
            catalogRoots = restored.available; unavailableCatalogRoots = restored.unavailable
        } else { catalogRoots = allowed }
        saveCatalogRoots()
        clipboard.accessChanged = { [weak self] denied in self?.clipboardAccessDenied = denied }
        clipboard.changed = { [weak self] value in self?.rememberClipboardText(value) }
        Task { restoreConnectedSources() }
        Task {
            await loadPersistentDocumentIndex()
            await loadCatalog()
        }
        appLibrary.onReload = { [weak self] in self?.refreshSearchResults() }
        appLibrary.monitorInstallations()
    }
    var hasBody: Bool { diagnosticURL != nil || composerMode != nil || !query.isEmpty || mode != .all || details != nil || !hotkeyError.isEmpty }
    static let appGridDefaultHeight: CGFloat = 520
    @Published var appGridHeight = SearchStore.appGridDefaultHeight
    var isAppBrowser: Bool { mode == .apps && composerMode == nil && details == nil }
    var appSettingsResults: [QuickResult] {
        let term = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        return completedMode == .apps && completedQuery == term ? quickResults : []
    }
    private var cachedResults: ResultSnapshot?
    var snapshot: ResultSnapshot {
        if let cachedResults { return cachedResults }
        let result = ResultSnapshot(ids: orderedSearchIDs, files: results, quick: allQuickResults, translation: translationResult?.id)
        cachedResults = result
        return result
    }
    var allIDs: [String] { snapshot.ids }
    var primaryResultIDs: [String] { snapshot.visible }
    var translationHeight: CGFloat = 48 { didSet { if translationExpanded && oldValue != translationHeight { onLayoutChanged?() } } }
    @Published var splitPreview = false {
        didSet { taskPreferences.set(splitPreview, forKey: "splitPreview.v1"); onLayoutChanged?() }
    }
    @Published var favorites: Set<String> = [] {
        didSet { cachedResults = nil; taskPreferences.set(favorites.sorted(), forKey: "favoriteFiles.v1") }
    }
    var showsSearchProgress: Bool { showSearchActivity || verifyingDocumentContents }
    var activityDescription: String? {
        if showSearchActivity { return searchPhase.isEmpty ? "正在搜尋…" : searchPhase }
        if verifyingDocumentContents { return "正在核對文件內文，已確認的結果會先顯示…" }
        if indexing { return indexNotice.isEmpty ? "正在讀取文件內容…" : indexNotice }
        if catalogRefreshing { return catalogStatus }
        if currencyResults.first?.id == "quick:currency:loading" { return "正在取得每日參考匯率…" }
        return nil
    }

    /// Source snapshots refresh results quietly; only query/mode changes start a
    /// visible search. Never interrupt a user query just because another batch arrived.
    func refreshSearchResults() {
        guard composerMode == nil, mode == .clipboard || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        pendingResultsRefresh = true
        guard !searching, resultRefreshTask == nil else { return }
        resultRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self else { return }
            self.resultRefreshTask = nil
            guard self.pendingResultsRefresh else { return }
            self.pendingResultsRefresh = false
            self.search(silent: true)
        }
    }
    @Published var rankingUndo: String?
    @Published var diagnosticURL: URL?
    var showFileActions: (() -> Void)?
    private(set) var parsedFileQuery = FileQueryFilter("")
    var matchText: String { parsedFileQuery.active ? parsedFileQuery.text : query }
    private(set) var inputRevision: UInt = 0
    // AppKit has the text before SwiftUI renders the next frame. Launch the
    // cancellable search now, then skip the matching onChange notification.
    private var editorRevision: UInt?
    private(set) var lastEditorEdit: ContinuousClock.Instant?
    // Preserve the toolbar layout between rapid file searches. Never keep a
    // prior result, URL or selection for this. Stop when progress is shown.
    private var hadFileControls = false
    var keepsFileControls: Bool {
        hadFileControls && lastEditorEdit != nil && !showSearchActivity && awaitingFirstBatch
    }
    func editQuery(_ text: String) {
        guard query != text else { return }
        let keep = !text.isEmpty && !query.isEmpty && [.all, .names, .videos, .contents].contains(mode)
            && (keepsFileControls || selectedPreviewItem != nil)
        query = text
        guard composerMode == nil, mode != .clipboard else { return }
        hadFileControls = keep
        lastEditorEdit = .now
        editorRevision = inputRevision
        search()
    }
    func searchIfNeeded() {
        if editorRevision != inputRevision { search() }
    }
    private(set) var inputPending = false
    var awaitingFirstBatch: Bool { (inputPending || searching) && primaryResultIDs.isEmpty }

    /// Input changes arrive before SwiftUI starts the next debounced search.
    /// Drop actions for the previous input immediately, including pending replies.
    private func invalidateInputResults() {
        cachedResults = nil
        lastEditorEdit = nil
        hadFileControls = false
        if diagnosticURL != nil { diagnosticURL = nil }
        if rankingUndo != nil { rankingUndo = nil }
        parsedFileQuery = [.all, .names, .contents, .videos].contains(mode) && composerMode == nil ? FileQueryFilter(String(query.prefix(200))) : FileQueryFilter("")
        appendedResults.removeAll()
        inputPending = !query.isEmpty
        inputRevision &+= 1
        searchTask?.cancel()
        generation = UUID()
        completedQuery = nil
        completedMode = nil
        previewSelectionArmed = false
        dismissFilePreview?()
        selection = nil
        if details != nil { details = nil }
        if documentVerificationTask != nil { resetDocumentVerification() }
        if !quickResults.isEmpty { quickResults = [] }
        if !results.isEmpty { results = [] }
        if translationResult != nil { translationResult = nil }
        if translationExpanded { translationExpanded = false }
        currencyTask?.cancel()
        currencyQuery = ""
        if !currencyResults.isEmpty { currencyResults = [] }
    }

    func escapeLauncherLayer() {
        if diagnosticURL != nil { diagnosticURL = nil; focusToken = UUID(); onLayoutChanged?() }
        else if appLibrary.isEditingCategory { appLibrary.isEditingCategory = false }
        else if appLibrary.isPreviewingSuggestions { appLibrary.isPreviewingSuggestions = false }
        else if composerMode != nil { cancelComposer() }
        else if details != nil { details = nil; focusToken = UUID(); onLayoutChanged?() }
        else { dismissLauncher?() }
    }

    private(set) var appendedResults = Set<String>()
    private var appendedAt = ContinuousClock.now
    func fadesIn(_ id: String) -> Bool {
        motionEnabled && appendedResults.contains(id) && appendedAt.duration(to: .now) < .milliseconds(120)
    }
    private func publish(_ batch: SearchCoordinator.Batch, token: UUID, fallback: QuickResult? = nil) {
        guard !Task.isCancelled, generation == token else { return }
        let quick = batch.quick.isEmpty && batch.files.isEmpty ? fallback.map { [$0] } ?? [] : batch.quick
        let previous = snapshot.ids
        if quickResults != quick { quickResults = quick }
        if results != batch.files { results = batch.files }
        let ids = allIDs
        if !ids.isEmpty { hadFileControls = false }
        if !previous.isEmpty && ids.count > previous.count {
            appendedResults = Set(ids).subtracting(previous)
            appendedAt = .now
        } else if previous != ids { appendedResults.removeAll() }
        if !ids.contains(selection ?? "") { selection = ids.first(where: { $0 != "quick:web" }) ?? ids.first }
        onLayoutChanged?()
    }

    func search(silent: Bool = false) {
        if silent && searching { pendingResultsRefresh = true; return }
        let filter = parsedFileQuery.active ? parsedFileQuery : nil
        let cacheKey = query
        let term = String(matchText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        if silent && (composerMode != nil || completedQuery != term || completedMode != mode) { return }
        if !silent {
            inputPending = false
            resetDocumentVerificationIfNeeded(query: term)
            if details != nil { details = nil }
            if !notice.isEmpty { notice = "" }
            resultRefreshTask?.cancel(); resultRefreshTask = nil; pendingResultsRefresh = false
            searchActivityTask?.cancel()
            if showSearchActivity { showSearchActivity = false }
        }
        onLayoutChanged?()
        searchTask?.cancel()
        let token = UUID(); generation = token
        if composerMode != nil {
            currencyTask?.cancel(); currencyQuery = ""; currencyResults = []; translationResult = nil
            results = []; quickResults = []; selection = nil; searching = false
            updateComposerPreview()
            return
        }
        if !silent { updateCurrency(query: filter == nil ? term : "") }
        if mode == .clipboard {
            quickResults = clips.filter { term.isEmpty || ChineseSearch.matches($0.text, query: term) }.map {
                QuickResult(id: "clip:\($0.id)", title: String($0.text.prefix(100)), subtitle: "剪貼板 · 按 Return 複製", symbol: "doc.on.clipboard", action: .copy($0.text))
            }
            results = []; if !silent || !allIDs.contains(selection ?? "") { selection = quickResults.first?.id }
            completedQuery = term; completedMode = mode; searching = false; onLayoutChanged?(); return
        }
        guard !term.isEmpty || filter != nil else {
            // A category click already invalidated the old results. Avoid a
            // second full view update while the new surface is appearing.
            if !results.isEmpty { results = [] }
            if !quickResults.isEmpty { quickResults = [] }
            if selection != nil { selection = nil }
            if searching { searching = false }
            if !notice.isEmpty { notice = "" }
            return
        }
        if !silent {
            if !searching { searching = true }
            let phase = "正在比對\(mode == .all ? "App、檔名與已連接資料" : mode.rawValue)…"
            if searchPhase != phase { searchPhase = phase }
            searchActivityTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self, self.generation == token, self.searching else { return }
                self.showSearchActivity = true
            }
        }
        let mode = mode, contentSearcher = contentSearcher
        let cachedContents = cachedGlobalQuery == cacheKey ? cachedGlobalContents : []
        let processCancellation = ProcessCancellation()
        let lexicon = appLibrary.lexicon
        let coordinator = SearchCoordinator(term: term, mode: mode, filter: filter, applications: appLibrary.applications,
            entries: entries, personal: personal, calendarSort: calendarSort, temperature: temperaturePreference.resolved(),
            aliasTargets: aliases.matchingTargets(term), index: documentIndex, roots: clearingIndex ? [] : documentIndexRoots, fullTextInAll: fullTextInAll,
            useSpotlight: spotlightSupplement && (mode == .all && fullTextInAll || mode == .contents && folder == nil),
            cached: cachedContents, cancellation: processCancellation)
        searchTask = coordinator.start(silent: silent, lexicon: lexicon, contentSearcher: contentSearcher) { [weak self] update in
            guard let self, !Task.isCancelled, generation == token else { return }
            switch update {
            case .matches(let batch):
                publish(batch, token: token)
            case .searchingContents(let local):
                publish(local.batch, token: token, fallback: local.web)
                searchPhase = "正在搜尋整台 Mac 的文件內文…"
            case .finished(let result, let response):
                if let response, response.warning == nil {
                    cachedGlobalQuery = cacheKey
                    cachedGlobalContents = response.items
                }
                publish(result.batch, token: token, fallback: result.web)
                if response != nil { verifyDocumentContents(query: term) }
                if !silent {
                    milliseconds = result.elapsed
                    searching = false
                    searchActivityTask?.cancel()
                    if showSearchActivity { showSearchActivity = false }
                    let message = result.warning ?? (result.batch.files.count >= 200 ? "顯示前 200 筆，請增加關鍵字" : "")
                    if notice != message { notice = message }
                    completedQuery = term
                    completedMode = mode
                }
                onLayoutChanged?()
                if pendingResultsRefresh { refreshSearchResults() }
            }
        }
    }
    func pauseSearchForComposer() {
        resetDocumentVerification()
        searchActivityTask?.cancel(); resultRefreshTask?.cancel(); resultRefreshTask = nil
        showSearchActivity = false; pendingResultsRefresh = false
        searchTask?.cancel(); generation = UUID(); currencyTask?.cancel(); currencyQuery = ""
        results = []; quickResults = []; translationResult = nil; currencyResults = []; selection = nil; searching = false
    }
    private func updateCurrency(query: String) {
        let term = mode == .all ? query : ""
        guard term != currencyQuery else { return }
        currencyQuery = term; currencyTask?.cancel()
        if !currencyResults.isEmpty { currencyResults = [] }
        let requests = CurrencyQuery.requests(term, defaultTargets: currencyTargets)
        guard !requests.isEmpty else { return }
        currencyResults = [QuickResult(id: "currency:loading", title: "正在取得匯率…", subtitle: "Rates by ExchangeRate-API · 每日更新", symbol: "dollarsign.circle", action: .details("正在取得公開匯率。"))]
        currencyTask = Task {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            let results = await CurrencyService.shared.results(for: requests)
            guard !Task.isCancelled, self.currencyQuery == term else { return }
            currencyResults = results
            if !allIDs.contains(selection ?? "") { selection = currencyResults.first?.id ?? allIDs.first }
            onLayoutChanged?()
        }
    }
    func setCurrencyTarget(_ code: String, enabled: Bool) {
        var targets = currencyTargets
        if enabled, !targets.contains(code) { targets.append(code) }
        if !enabled { targets.removeAll { $0 == code } }
        targets = CurrencyQuery.cleanTargets(targets)
        guard !targets.isEmpty else { return }
        currencyTargets = targets
        UserDefaults.standard.set(targets, forKey: "currencyTargets.v1")
        currencyQuery = ""; search()
    }
    func setTranslation(_ result: QuickResult?) {
        // The input change already cleared the previous translation. The bridge
        // also resets on mode changes, including when translation is disabled.
        guard result != nil || translationResult != nil || translationExpanded else { return }
        translationResult = result
        if result == nil, translationExpanded { translationExpanded = false }
        if let selection, !allIDs.contains(selection) { self.selection = allIDs.first }
        onLayoutChanged?()
    }
    func rememberClipboardText(_ value: String) {
        guard clipboardEnabled, !clipboardAccessDenied, ClipboardHistory.permits(value) else { return }
        let existing = clips.firstIndex { $0.text == value }
        let clip = existing.map { clips.remove(at: $0) } ?? Clip(text: value)
        clips.insert(clip, at: 0)
        if clips.count > 50 { clips.removeLast() }
        if mode == .clipboard { refreshSearchResults() }
    }
    private func updateClipboard() {
        if clipboardEnabled {
            // Only a live store has a pasteboard consumer. Isolated stores never poll the system.
            if clipboard.changed != nil { clipboard.start() }
            search()
        } else {
            clipboard.stop()
            clipboardAccessDenied = false
            clearClipboard()
        }
    }
    func clearClipboard() {
        clips = []
        if mode == .clipboard { quickResults = []; details = nil; selection = nil }
        search()
    }
    func openSelection() {
        guard diagnosticURL == nil else { return }
        if composerMode != nil { reviewComposer(); return }
        if let quick = allQuickResults.first(where: { $0.id == selection }) {
            let chosenQuery = query, candidate = habitCandidate(quick)
            switch quick.action {
            case .copy(let value):
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string); notice = "已複製"
            case .open(let url):
                if resultOpener(url) { recordHabit(candidate, query: chosenQuery) }
                else { notice = "無法開啟項目" }
            case .details(let text): details = text; recordHabit(candidate, query: chosenQuery)
            case .prepareTranslation(let source): prepareTranslation?(source)
            case .createTask(let plan):
                if plan.kind != .alarm { previewTask(plan); return }
                guard !actionInFlight else { return }
                actionInFlight = true
                searchTask?.cancel(); generation = UUID()
                let originalQuery = query
                notice = "正在建立…"
                Task {
                    do {
                        let resolved = plan.resolved(at: Date())
                        let message = resolved.kind == .alarm ? try await Task.detached { try SystemClockService.create(resolved) }.value : try await TaskService.create(resolved)
                        if query == originalQuery {
                            quickResults = [QuickResult(id: "task-created", title: message.components(separatedBy: .newlines).first ?? "已建立", subtitle: message.components(separatedBy: .newlines).dropFirst().joined(separator: " · "), symbol: "checkmark.circle", action: .details(message))]
                            results = []; selection = quickResults.first?.id; onLayoutChanged?()
                        }
                        notice = "已建立"
                    } catch {
                        notice = error.localizedDescription
                        if plan.kind == .alarm, query == originalQuery {
                            quickResults = [QuickResult(id: "check-clock", title: "請先核對系統時鐘", subtitle: error.localizedDescription, symbol: "alarm", action: .open(URL(fileURLWithPath: "/System/Applications/Clock.app")), sourceApp: .clock)]
                            results = []; selection = quickResults.first?.id; onLayoutChanged?()
                        }
                    }
                    actionInFlight = false; startNextSource()
                }
            case .note(let identifier):
                Task {
                    do { try await noteOpener(identifier); recordHabit(candidate, query: chosenQuery) }
                    catch { notice = "無法開啟備忘錄，請檢查自動化授權。" }
                }
            case .shortcut(let name):
                let alert = NSAlert(); alert.messageText = L.format("執行捷徑「%@」？", name)
                alert.informativeText = L.text("此捷徑會執行你在捷徑 App 中設定的動作。請確認內容後執行。")
                alert.addButton(withTitle: L.text("執行")); alert.addButton(withTitle: L.text("取消"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                Task {
                    do {
                        _ = try await Task.detached { try ProcessRunner.run("/usr/bin/shortcuts", ["run", name], timeout: 60) }.value; notice = "捷徑已執行"; recordHabit(candidate, query: chosenQuery)
                    } catch { notice = "捷徑未完成：" + error.localizedDescription }
                }
            }; return
        }
        guard let item = results.first(where: { $0.id == selection }) else { return }
        guard FileManager.default.fileExists(atPath: item.url.path) else { notice = "檔案已移動或刪除，請更新檔名清單"; return }
        if !resultOpener(item.url) { notice = "無法開啟檔案" }
        else {
            recordHabit(habitCandidate(item), query: query)
            if item.isApplication { appLibrary.recordOpened(InstalledApplication(url: item.url, name: item.name, bundleID: Bundle(url: item.url)?.bundleIdentifier)) }
        }
    }
    func revealSelection() {
        if isAppBrowser, let app = appLibrary.selected(query: query) { NSWorkspace.shared.activateFileViewerSelecting([app.url]); return }
        guard let item = results.first(where: { $0.id == selection }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
    var repeatingSelection: Bool { cursor.isRepeating }
    private func select(_ value: String?, repeating: Bool) {
        if cursor.isRepeating != repeating { cursor.isRepeating = repeating }
        guard cursor.id != value else { return }
        cursor.id = value
        previewSelectionChanged?()
    }
    func moveSelection(_ offset: Int, isRepeat: Bool? = nil) {
        let repeating = isRepeat ?? NSApp?.currentEvent.map { $0.type == .keyDown && $0.isARepeat } ?? false
        let ids = allIDs; guard !ids.isEmpty else { return }
        let position = ids.firstIndex(of: selection ?? "") ?? 0
        select(ids[min(max(position + offset, 0), ids.count - 1)], repeating: repeating)
        previewSelectionArmed = selectedPreviewItem != nil
    }
}
