import AppKit
import HanSearchCore

extension SearchStore {
    var offersSourceSetup: Bool {
        guard Self.personalPermissionSources.contains(mode) || mode == .shortcuts else { return false }
        return sourceHealth[mode] == nil || sourceHealth[mode]?.phase == .needsPermission
    }
    var showsCalendarSort: Bool {
        (mode == .calendar && !offersSourceSetup) || (mode == .all && allQuickResults.contains { $0.id.hasPrefix("quick:event:") })
    }
    func openSourcePrivacy(_ source: SearchMode) {
        let anchor: String
        switch source {
        case .clipboard: anchor = "Privacy_Pasteboard"
        case .calendar:
            anchor = "Privacy_Calendars"
            // A previous denial may predate this launch. Remember the user's explicit
            // connection attempt so returning from Settings can complete it.
            if sourceHealth[source] == nil {
                let failure = sourcePermissionFailure(source)
                sourceHealth[source, default: SourceHealth()].recordFailure(failure, at: Date())
                personalStatus[source] = failure.localizedDescription
            }
        case .reminders: anchor = "Privacy_Reminders"
        case .contacts: anchor = "Privacy_Contacts"
        case .notes, .mail: anchor = "Privacy_Automation"
        default: anchor = ""
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + anchor) else { return }
        if !resultOpener(url) {
            notice = "請開啟「系統設定」→「隱私權與安全性」，檢查 Spotlight Han 的權限。"
        }
    }
    var calendarRestriction: SourceAccessFailure? {
        let failure = sourcePermissionFailure(.calendar)
        return SourceHealth(phase: .needsPermission, permissionStatus: failure.status).offersPrivacySettings ? failure : nil
    }
    func shouldOfferSourcePrivacy(_ source: SearchMode) -> Bool {
        if source == .calendar, sourceHealth[source] == nil { return calendarRestriction != nil }
        return sourceHealth[source]?.offersPrivacySettings == true
    }
    func reconcileSourcePermissions() {
        guard !authorizationInFlight, !actionInFlight else { return }
        for source in [SearchMode.contacts, .calendar, .reminders, .notes, .mail] where sourceHealth[source]?.phase == .needsPermission && !connecting.contains(source) {
            if sourceAccessCheck(source) { enqueueSource(source, allowPrompt: false) }
            else {
                let failure = sourcePermissionFailure(source)
                sourceHealth[source]?.permissionStatus = failure.status
                personalStatus[source] = failure.localizedDescription
            }
        }
    }
    func refreshSource(_ source: SearchMode) {
        if source == .names { refreshCatalog() }
        else if source == .contents { rebuildIndex() }
        else { connect(source) }
    }
    func connect(_ source: SearchMode) {
        guard eventWorkers[source] == nil else { return }
        enqueueSource(source, allowPrompt: true)
    }
    func beginClockSetup() {
        clockSetupPending = true
        hideLauncher?()
        SystemClockService.install()
    }
    func checkClockSetupOnReturn() {
        guard clockSetupPending, !connecting.contains(.alarms) else { return }
        Task {
            if (try? await Task.detached { try SystemClockService.isConnected() }.value) == true {
                connect(.alarms)
            }
        }
    }
    static var personalPermissionSources: [SearchMode] { [.contacts, .calendar, .reminders, .notes, .mail] }

    var pendingPermissionSources: [SearchMode] {
        Self.personalPermissionSources.filter { source in
            guard let health = sourceHealth[source] else { return false }
            return health.phase == .needsPermission && !health.offersPrivacySettings
        }
    }

    func setupAllSources() {
        connectSources(Self.personalPermissionSources + [.shortcuts, .alarms])
    }

    func connectSources(_ sources: [SearchMode]) {
        guard !setupRunning, !authorizationInFlight, !actionInFlight else { return }
        batchSources = sources.filter { !connecting.contains($0) }
        guard !batchSources.isEmpty else { return }
        setupRunning = true
        for source in batchSources { enqueueSource(source, allowPrompt: true) }
        finishSetupIfIdle()
    }
    var refreshableSources: [SearchMode] {
        let enabled = Set(sourcePreferences.stringArray(forKey: "enabledSources.v1") ?? [])
        return [.contacts, .calendar, .reminders, .shortcuts, .notes, .mail, .alarms].filter {
            enabled.contains($0.rawValue) || sourceHealth[$0] != nil
        }
    }
    func restoreConnectedSources() {
        let enabled = Set(sourcePreferences.stringArray(forKey: "enabledSources.v1") ?? [])
        for source in Self.personalPermissionSources + [.shortcuts, .alarms] where enabled.contains(source.rawValue) {
            guard !connecting.contains(source) else { continue }
            if sourceAccessCheck(source) {
                enqueueSource(source, allowPrompt: false)
            } else {
                let failure = sourcePermissionFailure(source)
                sourceHealth[source, default: SourceHealth()].recordFailure(failure, at: Date())
                personalStatus[source] = failure.localizedDescription
            }
        }
    }
    func refreshAllConnectedSources() {
        guard !setupRunning, connecting.isEmpty, !authorizationInFlight, !actionInFlight else { return }
        batchSources = refreshableSources
        guard !batchSources.isEmpty else { return }
        setupRunning = true
        // A manual bulk refresh ignores age/backoff, but never opens a consent dialog.
        for source in batchSources { enqueueSource(source, allowPrompt: false) }
        finishSetupIfIdle()
    }
    func refreshAuthorizedSources(changedOnly: Bool = false) {
        guard autoRefreshEnabled, !authorizationInFlight, !actionInFlight, NSApp?.modalWindow == nil else { return }
        let now = Date(), enabled = Set(sourcePreferences.stringArray(forKey: "enabledSources.v1") ?? [])
        for source: SearchMode in [.calendar, .reminders, .contacts, .shortcuts, .notes, .mail, .alarms] {
            guard enabled.contains(source.rawValue), !connecting.contains(source), let health = sourceHealth[source] else { continue }
            let isEventSource = source == .calendar || source == .reminders
            if setupRunning && !isEventSource { continue }
            if changedOnly && (source != .calendar && source != .reminders || !health.invalidated) { continue }
            let interval: TimeInterval = source == .calendar || source == .reminders ? 300 : 900
            guard health.shouldRefresh(at: now, interval: interval, force: health.invalidated) else { continue }
            guard sourceAccessCheck(source) else {
                sourceHealth[source]?.phase = .needsPermission
                sourceHealth[source]?.permissionStatus = sourcePermissionFailure(source).status
                purgeRecords(for: source)
                personalStatus[source] = "需要重新授權；背景更新已暫停，請主動按連接。"
                continue
            }
            if isEventSource { startEventRefresh(source) }
            else { enqueueSource(source, allowPrompt: false) }
        }
        if !changedOnly && !setupRunning {
            if !catalogRoots.isEmpty, now.timeIntervalSince(lastFullCatalogScan) > 3600, sourceHealth[.names]?.shouldRefresh(at: now, interval: 900) == true { refreshCatalog() }
            if !documentIndexRoots.isEmpty, !indexPaused, sourceHealth[.contents]?.shouldRefresh(at: now, interval: 900) == true { rebuildIndex() }
        }
    }
    func eventSourcesDidChange() {
        for source: SearchMode in [.calendar, .reminders] where sourceHealth[source]?.hasSnapshot == true {
            sourceHealth[source]?.markChanged()
        }
        refreshEventCalendars()
        scheduleEventSourceRefresh()
    }
    /// Authorised EventKit refreshes have a separate lane from slow Notes / Mail
    /// scripting. The shared store remains main-actor isolated and never asks consent.
    private func startEventRefresh(_ source: SearchMode) {
        guard eventWorkers[source] == nil, !connecting.contains(source), sourceAccessCheck(source) else { return }
        let token = UUID(), revision = sourceHealth[source]?.changeRevision
        eventWorkerTokens[source] = token
        connecting.insert(source)
        sourceHealth[source, default: SourceHealth()].phase = .loading
        sourceHealth[source]?.lastAttempt = Date()
        personalStatus[source] = "正在背景更新\(source.rawValue)…"
        eventWorkers[source] = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.eventSourceLoader(source)
                try Task.checkCancellation()
                guard self.eventWorkerTokens[source] == token else { return }
                self.personal.removeAll { $0.mode == source }; self.personal += loaded.records
                self.personalStatus[source] = loaded.status
                self.sourceHealth[source, default: SourceHealth()].completed(at: Date(), complete: loaded.complete, observedRevision: revision)
            } catch is CancellationError { return }
            catch {
                guard self.eventWorkerTokens[source] == token else { return }
                if error is SourceAccessFailure { self.purgeRecords(for: source) }
                self.sourceHealth[source, default: SourceHealth()].recordFailure(error, at: Date())
                self.personalStatus[source] = error is SourceAccessFailure ? error.localizedDescription : "連接失敗：" + error.localizedDescription
            }
            guard self.eventWorkerTokens[source] == token else { return }
            self.eventWorkers[source] = nil; self.eventWorkerTokens[source] = nil; self.connecting.remove(source)
            self.refreshSearchResults(); self.finishSetupIfIdle(); self.scheduleEventSourceRefresh()
        }
    }
    private func scheduleEventSourceRefresh() {
        guard eventRefreshTask == nil, autoRefreshEnabled else { return }
        eventRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self else { return }
            self.eventRefreshTask = nil
            self.refreshAuthorizedSources(changedOnly: true)
            // Permission dialogs / task writes may temporarily prevent a refresh. Keep
            // the dirty request until it can be queued instead of losing the notification.
            if [.calendar, .reminders].contains(where: { self.sourceHealth[$0]?.phase == .ready && self.sourceHealth[$0]?.invalidated == true }) {
                self.scheduleEventSourceRefresh()
            }
        }
    }
    private func enqueueSource(_ source: SearchMode, allowPrompt: Bool, priority: Bool = false) {
        if sourceQueue.enqueue(source, allowPrompt: allowPrompt, priority: priority) {
            connecting.insert(source)
            if source == .notes, let scan = notesReadState, scan.hasMore { personalStatus[source] = NotesReader.progressStatus(scan) }
            else { personalStatus[source] = "等待前一個來源完成…" }
            sourceHealth[source, default: SourceHealth()].phase = .queued
            sourceHealth[source, default: SourceHealth()].lastAttempt = Date()
        }
        startNextSource()
    }
    private var anotherPermissionPending: Bool {
        sourceQueue.pending.contains { $0.allowPrompt && !sourceAccessCheck($0.source) }
    }

    private func finishSourceConsent(resolved: Bool) {
        guard sourceOwnsAuthorization else { return }
        sourceOwnsAuthorization = false
        authorizationInFlight = false
        finishSourceAuthorization?(resolved)
    }

    func startNextSource() {
        guard !authorizationInFlight || sourceOwnsAuthorization, !actionInFlight, sourceTask == nil, let request = sourceQueue.next() else { return }
        connectionGeneration = UUID()
        let token = connectionGeneration
        sourceTask = Task {
            var readAfterConsent = false
            await loadSource(request.source, allowPrompt: request.allowPrompt, token: token) { readAfterConsent = true }
            guard token == connectionGeneration else { return }
            connecting.remove(request.source); sourceQueue.finish(); sourceTask = nil
            if readAfterConsent { enqueueSource(request.source, allowPrompt: false) }
            // Changes received during a Notes slice run in the separate EventKit lane;
            // the next Notes worker resumes the same scan without asking permission.
            refreshAuthorizedSources(changedOnly: true)
            if request.source == .notes, notesReadState?.hasMore == true, sourceHealth[.notes]?.phase == .loading {
                enqueueSource(.notes, allowPrompt: false, priority: true)
            }
            startNextSource(); finishSetupIfIdle()
        }
    }
    private func finishSetupIfIdle() {
        guard setupRunning, sourceTask == nil, sourceQueue.pending.isEmpty, batchSources.allSatisfy({ !connecting.contains($0) }) else { return }
        let successful = batchSources.filter { sourceHealth[$0]?.phase == .ready }.count
        let partial = batchSources.filter { sourceHealth[$0]?.phase == .incomplete }.count
        let attention = batchSources.count - successful
        setupStatus = L.format("已完成 %@/%@ 個來源；%@ 個需注意（其中 %@ 個部分讀取），詳見下方狀態。", String(successful), String(batchSources.count), String(attention), String(partial))
        batchSources = []
        setupRunning = false
    }
    func cancelConnections() {
        for worker in eventWorkers.values { worker.cancel() }
        eventWorkers.removeAll(); eventWorkerTokens.removeAll()
        connectionGeneration = UUID(); sourceTask?.cancel(); sourceTask = nil
        sourceQueue.cancelAll()
        sourceReading = false
        for source in connecting {
            personalStatus[source] = "已停止連接；已載入的結果仍可搜尋。系統授權視窗若仍開著，請自行處理或關閉。"
            sourceHealth[source, default: SourceHealth()].phase = .stopped
            sourceHealth[source, default: SourceHealth()].lastAttempt = Date()
        }
        connecting.removeAll(); setupRunning = false; batchSources = []
        finishSourceConsent(resolved: false)
        setupStatus = "已停止，可稍後逐一重新連接。"; search()
    }
    private func loadSource(_ source: SearchMode, allowPrompt: Bool, token: UUID, deferRead: () -> Void) async {
        personalStatus[source] = "正在檢查授權…"
        if setupRunning {
            setupStatus = L.format("正在處理 %@（%@/%@）；可隨時停止", L.text(source.rawValue), String((batchSources.firstIndex(of: source) ?? 0) + 1), String(batchSources.count))
        }
        let cancellation = ProcessCancellation()
        var awaitingAnswer = false
        defer { if token == connectionGeneration {
            if sourceOwnsAuthorization && !anotherPermissionPending { finishSourceConsent(resolved: true) }
            sourceReading = false
        } }
        do {
            if !sourceAccessCheck(source) {
                guard allowPrompt else { throw sourcePermissionFailure(source) }
                if source == .calendar, let restriction = calendarRestriction { throw restriction }
                sourceHealth[source, default: SourceHealth()].phase = .authorizing
                awaitingAnswer = true
                if !sourceOwnsAuthorization {
                    sourceOwnsAuthorization = true
                    authorizationInFlight = true
                    prepareSourceAuthorization?()
                }
                personalStatus[source] = "等待系統授權；請在系統視窗選擇允許或不允許…"
                await Task.yield()
                try await sourceAuthorizer(source)
                awaitingAnswer = false
            }
            try Task.checkCancellation()
            guard token == connectionGeneration else { return }
            // Once consent is valid, remember the source even if its first data read
            // fails. Background retry should not require another manual Connect click.
            var remembered = Set(sourcePreferences.stringArray(forKey: "enabledSources.v1") ?? [])
            remembered.insert(source.rawValue)
            sourcePreferences.set(remembered.sorted(), forKey: "enabledSources.v1")
            // Let the user answer the next prompt before starting a potentially long read.
            if allowPrompt && anotherPermissionPending && source != .alarms {
                deferRead()
                return
            }
            if sourceOwnsAuthorization && !anotherPermissionPending { finishSourceConsent(resolved: true) }
            sourceReading = true
            sourceHealth[source, default: SourceHealth()].phase = .loading
            let observedRevision = sourceHealth[source]?.changeRevision
            personalStatus[source] = "正在讀取\(source.rawValue)…"
            let loaded: PersonalLoad
            if source == .alarms {
                let connected = try await Task.detached { try SystemClockService.isConnected() }.value
                guard connected else {
                    guard allowPrompt else { personalStatus[source] = "系統時鐘捷徑尚未連接，請按「檢查連接」。"; sourceHealth[source, default: SourceHealth()].phase = .needsPermission; return }
                    sourceHealth[source, default: SourceHealth()].phase = .needsPermission
                    beginClockSetup()
                    personalStatus[source] = "請在系統視窗按「加入捷徑」，完成後回到 App 會自動檢查；只需一次。"
                    return
                }
                clockSetupPending = false
                loaded = PersonalLoad(records: [], status: "已連接 Apple 系統時鐘")
            }
            else if source == .calendar || source == .reminders {
                loaded = try await eventSourceLoader(source)
            } else {
                let notesCheckpoint = notesReadState
                let worker = Task.detached(priority: .utility) { [weak self] () async throws -> PersonalLoad in
                switch source {
                case .contacts: return try await PersonalSources.contacts()
                case .notes: return try PersonalSources.notes(checkpoint: notesCheckpoint, cancellation: cancellation) { [weak self] update in
                    Task { @MainActor in
                        guard let self, token == self.connectionGeneration, self.sourceReading, self.sourceQueue.active?.source == .notes else { return }
                        if !update.records.isEmpty {
                            self.mergeNotes(update.records, keepExisting: update.notesCheckpoint != nil)
                            self.sourceHealth[.notes, default: SourceHealth()].partialUpdate = Date()
                        }
                        self.notesReadState = update.notesCheckpoint
                        self.personalStatus[.notes] = update.status; self.refreshSearchResults()
                    }
                }
                case .mail: return try PersonalSources.mail(cancellation: cancellation)
                case .shortcuts: return try PersonalSources.shortcuts()
                default: throw ProcessFailure.failed("此來源不支援連接。")
                }
                }
                loaded = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { cancellation.cancel(); worker.cancel() }
            }
            try Task.checkCancellation()
            guard token == connectionGeneration else { return }
            if source == .notes { mergeNotes(loaded.records, keepExisting: loaded.notesCheckpoint != nil) }
            else { personal.removeAll { $0.mode == source }; personal += loaded.records }
            personalStatus[source] = loaded.status
            if source == .notes { notesReadState = loaded.notesCheckpoint }
            if loaded.notesCheckpoint?.hasMore == true {
                sourceHealth[source, default: SourceHealth()].phase = .loading
                if !loaded.records.isEmpty { sourceHealth[source]?.partialUpdate = Date() }
            } else {
                sourceHealth[source, default: SourceHealth()].completed(at: Date(), complete: loaded.complete, observedRevision: observedRevision)
            }
        } catch is CancellationError { return }
        catch {
            guard token == connectionGeneration else { return }
            // A completed denial can proceed to the next source. An unresolved native
            // prompt (timeout/error) must stop the queue to avoid stacking dialogs.
            if awaitingAnswer && !(error is SourceAccessFailure) {
                finishSourceConsent(resolved: false)
                for request in sourceQueue.discardPending() {
                    connecting.remove(request.source)
                    sourceHealth[request.source, default: SourceHealth()].phase = .stopped
                    personalStatus[request.source] = "已暫停排隊，請先處理前一個來源的授權，再重新連接。"
                }
                setupRunning = false
                setupStatus = "授權未完成，已停止後續連接，避免繼續疊加系統提示。"
            }
            if error is SourceAccessFailure { purgeRecords(for: source) }
            sourceHealth[source, default: SourceHealth()].recordFailure(error, at: Date())
            personalStatus[source] = error is SourceAccessFailure ? error.localizedDescription : "連接失敗：" + error.localizedDescription
        }
        if token == connectionGeneration { refreshSearchResults() }
    }

    private func mergeNotes(_ records: [PersonalRecord], keepExisting: Bool) {
        let replaced = Set(records.map(\.id))
        personal.removeAll { $0.mode == .notes && (!keepExisting || replaced.contains($0.id)) }
        personal += records
    }

    private func purgeRecords(for source: SearchMode) {
        if source == .notes { notesReadState = nil }
        let ids = Set(personal.lazy.filter { $0.mode == source }.map { "quick:" + $0.id })
        guard !ids.isEmpty else { return }
        personal.removeAll { $0.mode == source }
        if let selection, ids.contains(selection) { self.selection = nil; details = nil }
        quickResults.removeAll { ids.contains($0.id) }
        // Replace the input snapshot immediately, even while the previous search is in flight.
        search()
    }

    func disconnect(_ source: SearchMode) {
        eventWorkerTokens[source] = nil
        eventWorkers.removeValue(forKey: source)?.cancel()
        if sourceQueue.active?.source == source {
            connectionGeneration = UUID()
            sourceTask?.cancel(); sourceTask = nil; sourceReading = false
            finishSourceConsent(resolved: false)
        }
        sourceQueue.remove(source)
        connecting.remove(source)
        batchSources.removeAll { $0 == source }
        personalStatus[source] = nil; sourceHealth[source] = nil
        let remembered = (sourcePreferences.stringArray(forKey: "enabledSources.v1") ?? []).filter { $0 != source.rawValue }
        sourcePreferences.set(remembered, forKey: "enabledSources.v1")
        purgeRecords(for: source)
        startNextSource(); finishSetupIfIdle()
    }
}
