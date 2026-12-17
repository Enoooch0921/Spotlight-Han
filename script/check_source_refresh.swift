import Foundation
import AppKit
import Combine
import HanSearchCore

@main
struct SourceRefreshChecks {
    @MainActor static func main() async throws {
        try await checkConnectionFlow()
        try await checkCalendarRecovery()
        let suite = "HanSourceRefreshChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([SearchMode.calendar.rawValue, SearchMode.reminders.rawValue], forKey: "enabledSources.v1")
        var calls: [SearchMode: Int] = [:]
        var pending: [SearchMode: CheckedContinuation<PersonalLoad, Error>] = [:]
        var allowed = true
        let store = SearchStore(loadSources: false, fileAccess: FileAccessBookmarks(defaults: defaults), taskPreferences: defaults, sourcePreferences: defaults, sourceAccessCheck: { _ in allowed }, sourcePermissionFailure: { SourceAccessFailure(source: $0.rawValue, status: .denied) }, eventSourceLoader: { source in
            calls[source, default: 0] += 1
            return try await withCheckedThrowingContinuation { pending[source] = $0 }
        }, eventCalendarLoader: { [] }, contentSearcher: { _, _ in SearchResponse(items: []) })
        func wait(_ condition: @escaping @MainActor () -> Bool) async throws {
            for _ in 0..<400 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            preconditionFailure("Background refresh did not reach the expected state")
        }
        func finish(_ source: SearchMode, records: [PersonalRecord] = []) {
            let value = pending.removeValue(forKey: source)
            precondition(value != nil)
            value?.resume(returning: PersonalLoad(records: records, status: "已連接測試來源"))
        }
        for source: SearchMode in [.calendar, .reminders] { store.sourceHealth[source] = SourceHealth(phase: .ready, lastSuccess: Date()) }
        // A setup batch and a long Notes read must not block already-authorised EventKit reads.
        store.setupRunning = true
        store.connecting.insert(.notes)
        store.sourceHealth[.notes] = SourceHealth(phase: .loading)
        store.authorizationInFlight = true
        store.eventSourcesDidChange()
        try await Task.sleep(for: .milliseconds(2200))
        precondition(calls.isEmpty, "Do not read while a consent dialog is being handled")
        store.authorizationInFlight = false
        try await wait { pending.count == 2 }
        precondition(store.connecting.contains(.notes) && store.setupRunning)
        precondition(calls[.calendar] == 1 && calls[.reminders] == 1)
        // A second change arriving during the read survives completion and triggers a follow-up.
        store.eventSourcesDidChange()
        finish(.calendar); finish(.reminders)
        try await wait { pending.count == 2 }
        precondition(calls[.calendar] == 2 && calls[.reminders] == 2)
        finish(.calendar); finish(.reminders)
        try await wait { !store.connecting.contains(.calendar) && !store.connecting.contains(.reminders) }
        precondition(store.sourceHealth[.calendar]?.invalidated == false)
        precondition(store.sourceHealth[.reminders]?.invalidated == false)
        let completed = store.sourceHealth[.calendar]?.lastSuccess
        // Turning background refresh off preserves dirtiness without starting work.
        store.autoRefreshEnabled = false
        store.eventSourcesDidChange(); store.refreshAuthorizedSources()
        try await Task.sleep(for: .milliseconds(2200))
        precondition(calls[.calendar] == 2 && store.sourceHealth[.calendar]?.invalidated == true)
        store.autoRefreshEnabled = true
        store.refreshAuthorizedSources()
        try await wait { pending.count == 2 }
        pending.removeValue(forKey: .calendar)?.resume(throwing: ProcessFailure.failed("fake read failure"))
        pending.removeValue(forKey: .reminders)?.resume(throwing: SourceAccessFailure(source: "提醒事項", status: .denied))
        try await wait { !store.connecting.contains(.calendar) && !store.connecting.contains(.reminders) }
        precondition(store.sourceHealth[.calendar]?.phase == .failed)
        precondition(store.sourceHealth[.calendar]?.lastSuccess == completed)
        precondition(store.sourceHealth[.reminders]?.phase == .needsPermission)
        // Failure backoff and lost permission must not reopen consent or spin indefinitely.
        let before = calls
        store.refreshAuthorizedSources(changedOnly: true)
        precondition(calls == before)
        store.sourceHealth[.calendar] = SourceHealth(phase: .ready, lastSuccess: Date(), invalidated: true)
        allowed = false
        store.refreshAuthorizedSources(changedOnly: true)
        precondition(store.sourceHealth[.calendar]?.phase == .needsPermission && calls == before)
        store.cancelConnections()
        // Background snapshots must update matches without restarting the query,
        // moving its selection, dismissing details, or flashing a progress indicator.
        allowed = true
        store.setupRunning = false
        store.query = "Fixture"; store.mode = .calendar
        var queryStarts = 0
        let changes = store.$searching.dropFirst().sink { if $0 { queryStarts += 1 } }
        store.search()
        for _ in 0..<20 { store.refreshSearchResults() }
        try await wait { !store.searching }
        precondition(queryStarts == 1)
        let first = PersonalRecord(id: "fixture:first", title: "Fixture First", subtitle: "", text: "Fixture", symbol: "calendar", mode: .calendar, action: .details("First"))
        let second = PersonalRecord(id: "fixture:second", title: "Fixture Second", subtitle: "", text: "Fixture", symbol: "calendar", mode: .calendar, action: .details("Second"))
        store.sourceHealth[.calendar] = SourceHealth(phase: .ready, lastSuccess: Date(), invalidated: true)
        store.refreshAuthorizedSources(changedOnly: true)
        try await wait { pending[.calendar] != nil }
        finish(.calendar, records: [first])
        try await wait { store.quickResults.contains { $0.id == "quick:fixture:first" } }
        let selected = "quick:fixture:first"
        store.selection = selected; store.details = "Keep this open"
        store.sourceHealth[.calendar]?.markChanged()
        store.refreshAuthorizedSources(changedOnly: true)
        try await wait { pending[.calendar] != nil }
        finish(.calendar, records: [first, second])
        try await wait { store.quickResults.contains { $0.id == "quick:fixture:second" } }
        precondition(store.selection == selected && store.details == "Keep this open")
        precondition(queryStarts == 1 && !store.showSearchActivity)
        // A near-valid identifier must finish through the real Store pipeline,
        // including silent source refreshes, then allow an ordinary search.
        store.query = "DL" + String(repeating: "1", count: 36) + ":"
        store.search()
        for _ in 0..<20 { store.refreshSearchResults() }
        try await wait { !store.searching }
        precondition(store.quickResults.isEmpty)
        store.query = "Fixture"; store.search()
        try await wait { !store.searching }
        precondition(store.quickResults.count == 2)
        store.sourceHealth[.calendar]?.markChanged()
        store.refreshAuthorizedSources(changedOnly: true)
        try await wait { pending[.calendar] != nil }
        store.details = "Fixture details"
        store.disconnect(.calendar)
        precondition(store.quickResults.isEmpty && store.selection == nil && store.details == nil)
        finish(.calendar, records: [first, second])
        try await Task.sleep(for: .milliseconds(200))
        precondition(store.quickResults.isEmpty && store.sourceHealth[.calendar] == nil, "A late result must not reconnect a disabled source")
        // Return before the next debounced result batch must never act on the old row.
        store.query = "Next fixture"
        store.openSelection()
        precondition(store.selection == nil && store.quickResults.isEmpty && store.details == nil)
        store.details = "Fixture details"
        store.escapeLauncherLayer()
        precondition(store.details == nil && store.query == "Next fixture")
        var dismissals = 0
        store.dismissLauncher = { dismissals += 1 }
        store.escapeLauncherLayer()
        precondition(dismissals == 1)

        store.mode = .clipboard; store.query = ""
        precondition(!store.clipboardEnabled)
        store.rememberClipboardText("before consent")
        precondition(!store.hasClipboardHistory)
        store.clipboardEnabled = true
        store.rememberClipboardText("first"); store.rememberClipboardText("second"); store.search()
        let firstID = store.quickResults.last!.id
        store.selection = firstID
        store.rememberClipboardText("third")
        try await wait { store.quickResults.count == 3 }
        precondition(store.selection == firstID && store.quickResults.first(where: { $0.id == firstID })?.action == .copy("first"))
        store.rememberClipboardText("first")
        try await wait { store.quickResults.first?.id == firstID }
        precondition(store.quickResults.count == 3)
        store.clipboardEnabled = false
        store.rememberClipboardText("after opt-out")
        precondition(!store.hasClipboardHistory && store.quickResults.isEmpty && store.selection == nil)
        changes.cancel()
        store.cancelConnections()
        print("PASS: deferred notifications, concurrent EventKit refresh during Notes/setup, changes during reads, auto-refresh switch, failure backoff, old timestamps, permission loss, quiet search refresh preserving selection/details and near-miss query completion/replacement; fake loaders only, no personal reads or writes")
    }
    @MainActor private static func checkCalendarRecovery() async throws {
        let suite = "HanCalendarRecovery.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        var status = EventAccessState.Status.notDetermined
        var reads = 0, prompts = 0
        var opened: [URL] = []
        let store = SearchStore(loadSources: false, fileAccess: FileAccessBookmarks(defaults: preferences),
            taskPreferences: preferences, sourcePreferences: preferences,
            sourceAccessCheck: { _ in status == .fullAccess },
            sourcePermissionFailure: { SourceAccessFailure(source: $0.rawValue, status: status) },
            sourceAuthorizer: { source in
                prompts += 1
                status = .denied
                throw SourceAccessFailure(source: source.rawValue, status: status)
            }, eventSourceLoader: { source in
                precondition(source == .calendar && status == .fullAccess)
                reads += 1
                return PersonalLoad(records: [], status: "Connected")
            }, eventCalendarLoader: { [] }, resultOpener: { opened.append($0); return true })
        func finish() async throws {
            for _ in 0..<100 where !store.connecting.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            precondition(store.connecting.isEmpty)
        }
        store.chooseCategory(.calendar)
        precondition(store.offersSourceSetup && !store.shouldOfferSourcePrivacy(.calendar))
        store.chooseCategory(.all)
        precondition(!store.offersSourceSetup && prompts == 0 && opened.isEmpty)
        store.chooseCategory(.calendar)
        store.refreshSource(.calendar)
        try await finish()
        precondition(store.shouldOfferSourcePrivacy(.calendar) && prompts == 1 && reads == 0)
        store.disconnect(.calendar)
        for blocked: EventAccessState.Status in [.restricted, .denied, .writeOnly] {
            status = blocked
            precondition(store.offersSourceSetup && store.shouldOfferSourcePrivacy(.calendar))
        }
        store.openSourcePrivacy(.calendar)
        precondition(opened.last?.query == "Privacy_Calendars")
        store.reconcileSourcePermissions()
        precondition(reads == 0 && store.sourceHealth[.calendar]?.permissionStatus == .writeOnly)
        status = .fullAccess
        store.reconcileSourcePermissions()
        store.reconcileSourcePermissions()
        try await finish()
        precondition(reads == 1 && prompts == 1 && store.sourceHealth[.calendar]?.phase == .ready && !store.offersSourceSetup)
        store.openSourcePrivacy(.clipboard)
        precondition(opened.last?.query == "Privacy_Pasteboard" && !store.clipboardEnabled)
        print("PASS: opt-in, decline, restricted and write-only Calendar, Settings return, single silent reload and clipboard settings")
    }

    @MainActor private static func checkConnectionFlow() async throws {
        let suite = "HanConsentChecks.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        var allowed = Set<SearchMode>()
        var requested: [SearchMode] = [], read: [SearchMode] = []
        var answers: [SearchMode: CheckedContinuation<Void, Error>] = [:]
        var began = 0, completed: [Bool] = []
        let store = SearchStore(loadSources: false, fileAccess: FileAccessBookmarks(defaults: preferences), taskPreferences: preferences, sourcePreferences: preferences,
            sourceAccessCheck: { allowed.contains($0) },
            sourcePermissionFailure: { SourceAccessFailure(source: $0.rawValue, status: .notDetermined) },
            sourceAuthorizer: { source in
                precondition(answers.isEmpty, "Native prompts must never overlap")
                requested.append(source)
                try await withCheckedThrowingContinuation { answers[source] = $0 }
                allowed.insert(source)
            }, eventSourceLoader: { source in
                read.append(source)
                return PersonalLoad(records: [], status: "Fixture")
            }, eventCalendarLoader: { [] }, contentSearcher: { _, _ in SearchResponse(items: []) })
        store.autoRefreshEnabled = false
        store.query = "保留查詢"; store.mode = .calendar
        store.prepareLauncherForOpening(continuingFlow: true)
        store.prepareSourceAuthorization = {
            precondition(store.authorizationInFlight)
            began += 1
            store.launcherDidHide()
        }
        store.finishSourceAuthorization = { resolved in
            precondition(!store.authorizationInFlight)
            completed.append(resolved)
            if resolved { store.prepareLauncherForOpening(continuingFlow: true) }
        }
        func wait(_ condition: @escaping @MainActor () -> Bool) async throws {
            for _ in 0..<400 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Connection flow stalled")
        }
        let group: [SearchMode] = [.contacts, .calendar, .reminders]
        for source in group { store.sourceHealth[source] = SourceHealth(phase: .needsPermission, permissionStatus: .notDetermined) }
        store.sourceHealth[.mail] = SourceHealth(phase: .needsPermission, permissionStatus: .denied)
        precondition(store.pendingPermissionSources == group)
        store.connectSources(store.pendingPermissionSources)
        store.connectSources(group) // A double click cannot enqueue another prompt.
        try await wait { answers[.contacts] != nil }
        answers.removeValue(forKey: .contacts)!.resume(throwing: SourceAccessFailure(source: "Contacts", status: .denied))
        try await wait { answers[.calendar] != nil }
        answers.removeValue(forKey: .calendar)!.resume()
        try await wait { answers[.reminders] != nil }
        precondition(read.isEmpty && began == 1 && completed.isEmpty && !store.launcherSessionOpen)
        answers.removeValue(forKey: .reminders)!.resume()
        try await wait { !store.setupRunning }
        precondition(requested == group && Set(read) == [.calendar, .reminders] && read.count == 2)
        precondition(completed == [true] && store.launcherSessionOpen && store.mode == .calendar && store.query == "保留查詢")
        precondition(store.sourceHealth[.contacts]?.phase == .needsPermission && store.pendingPermissionSources.isEmpty)
        precondition(Set(preferences.stringArray(forKey: "enabledSources.v1") ?? []) == Set([SearchMode.calendar.rawValue, SearchMode.reminders.rawValue]))

        // Restart path and explicit re-read reuse valid consent with no window transition.
        store.restoreConnectedSources()
        try await wait { store.connecting.isEmpty }
        store.connectSources([.calendar, .reminders])
        try await wait { !store.setupRunning }
        precondition(requested == group && read.count == 6 && began == 1 && completed == [true])

        // Single-source flow also reopens the launcher's existing session.
        allowed.remove(.calendar)
        store.connect(.calendar)
        try await wait { answers[.calendar] != nil }
        answers.removeValue(forKey: .calendar)!.resume()
        try await wait { store.connecting.isEmpty }
        precondition(began == 2 && completed == [true, true] && store.launcherSessionOpen)

        // An unresolved dialog stops the other prompts and cannot be covered by Han.
        allowed.removeAll()
        store.connectSources([.calendar, .reminders])
        try await wait { answers[.calendar] != nil }
        answers.removeValue(forKey: .calendar)!.resume(throwing: ProcessFailure.failed("Fixture timeout"))
        try await wait { !store.setupRunning && store.connecting.isEmpty }
        precondition(requested.suffix(2) == [.calendar, .calendar] && completed.last == false && !store.launcherSessionOpen)

        store.connectSources([.calendar, .reminders])
        try await wait { answers[.calendar] != nil }
        store.cancelConnections()
        answers.removeValue(forKey: .calendar)!.resume()
        try await Task.sleep(for: .milliseconds(50))
        precondition(!store.authorizationInFlight && store.connecting.isEmpty && completed == [true, true, false, false] && requested.last == .calendar)
        print("PASS: one Connect for three sources, sequential allow/deny, one launcher restoration, unchanged query and mode, silent reconnect on restart, single connection, timeout and cancellation")
    }

}
