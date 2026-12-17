import SwiftUI
import AppKit
import HanSearchCore
import OSLog
import Carbon
import Combine

@main
struct HanSearchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        MenuBarExtra("Spotlight Han", systemImage: "magnifyingglass") {
            HanMenuView(store: delegate.store, open: { delegate.showSearch() })
        }
        Settings { SettingsView(store: delegate.store).frame(minWidth: 700, idealWidth: 760, minHeight: 520, idealHeight: 600) }
        usageGuide
    }
    private var usageGuide: some Scene {
        Window("Spotlight Han 使用說明", id: "usage-guide") {
            UsageGuideView(store: delegate.store).frame(minWidth: 720, idealWidth: 820, minHeight: 540, idealHeight: 640)
        }.defaultSize(width: 820, height: 640)
    }
}

private struct HanMenuView: View {
    @ObservedObject var store: SearchStore
    @Environment(\.openWindow) private var openWindow
    let open: () -> Void
    var body: some View {
        Group {
            Button(L.text("開啟搜尋") + "    " + store.hotkeyNotice, action: open)
            SettingsEntryButton(store: store) { Text(L.text("設定…")) }.keyboardShortcut(",")
            Divider()
            Menu(L.text("說明")) {
                Button(L.text("使用說明…")) { openWindow(id: "usage-guide") }
                Button(L.text("新手引導…")) { store.showOnboarding?() }
                Button(L.text("檢查檔案能否被搜尋…")) { open(); store.chooseDiagnosticFile() }
                Divider()
                Link(L.text("GitHub 專案與原始碼"), destination: URL(string: "https://github.com/Enoooch0921/Spotlight-Han")!)
            }
            AppUpdateMenu(updater: store.appUpdater)
            Divider()
            Button(L.text("結束 Spotlight Han")) { NSApp.terminate(nil) }.keyboardShortcut("q")
        }.environment(\.locale, store.interfaceLanguage.locale)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = SearchStore()
    private let hotkey = HotKey()
    private var panel: LauncherPanel?
    private var translationWindow: NSWindow?
    private lazy var quickPreview = FileQuickPreviewController()
    private var onboardingWindow: OnboardingWindowController?
    private var keyMonitor: Any?
    private var outsideClickMonitor: Any?
    private var localClickMonitor: Any?
    private var pendingDismissal: Task<Void, Never>?
    private var lastToggle = Date.distantPast
    private var rejectedBinding: ShortcutBinding?
    private var presentation = LauncherPresentation()
    private let focusReturn = LauncherFocusReturn()
    private var resumeLauncherAfterConsent = false
    private weak var sourceConsentWindow: NSWindow?
    private var fadeGeneration = 0
    private var layoutTarget: NSRect?
    private var layoutMode: SearchMode?
    private var pendingShrink: Task<Void, Never>?
    private var pendingCollapse: Task<Void, Never>?
    private var layoutScheduled = false
    private var updateObservation: AnyCancellable?
    private var authorizationObservation: AnyCancellable?
    private let applicationPresence = ApplicationPresence(application: .shared)
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let directory = ProcessInfo.processInfo.environment["HANSEARCH_UI_SNAPSHOT"] {
            UISnapshot.run(store: store, directory: URL(fileURLWithPath: directory)); return
        }
        #endif
        synchronizeApplicationPresence()
        // Use the current value after @Published finishes its write. Every exit
        // path (success, denial, timeout, cancel, composer) restores utility mode.
        authorizationObservation = store.$authorizationInFlight.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.synchronizeApplicationPresence()
        }
        let panel = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: 772, height: 104), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Spotlight Han"
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .floating; panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        let hosting = TransparentHostingView(rootView: ContentView(store: store))
        // AppKit owns this panel's finite frame. Intrinsic/min/max probes can loop
        // when a large expandable category preview changes its content height.
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.didFinishMoving = { [weak self] in self?.fitLauncherToScreen() }
        panel.command = { [weak self] key in self?.command(key) ?? false }
        panel.dismiss = { [weak self] in self?.store.escapeLauncherLayer() }
        self.panel = panel
        // Establish the folded header before the first presentation, including launch at login.
        hosting.layoutSubtreeIfNeeded()
        // Resolve the field editor while the panel is still offscreen. This
        // sets only the panel's responder and never activates the application.
        if store.onboarding.hasFinished { LauncherSearchField.focusOnOpen(in: panel) }
        store.showFileActions = { [weak self] in
            guard let self, let panel = self.panel else { return }
            FileResultActions.show(for: self.store, in: panel)
        }
        store.showOnboarding = { [weak self] in self?.showOnboarding() }
        store.onCategoryChanged = { [weak self] in
            guard let self, self.presentation.isPresented else { return }
            self.resizePanel()
        }
        store.onLayoutChanged = { [weak self] in self?.scheduleLayout() }
        store.hideLauncher = { [weak self] in self?.hideSearch() }
        store.dismissLauncher = { [weak self] in self?.hideSearch(returnFocus: true) }
        store.toggleFilePreview = { [weak self] in self?.toggleFilePreview() }
        store.dismissFilePreview = { [weak self] in self?.quickPreview.dismiss(restoreFocus: false) }
        store.previewSelectionChanged = { [weak self] in
            guard let self, self.quickPreview.isPresented else { return }
            if let item = self.store.selectedPreviewItem {
                self.quickPreview.present(FilePreviewRequest(item: item, query: self.store.matchText), relativeTo: self.panel)
            } else { self.quickPreview.dismiss() }
        }
        quickPreview.motionEnabled = { [weak self] in self?.store.motionEnabled == true }
        quickPreview.didClose = { [weak self] in
            guard let self, NSApp.isActive, self.panel?.isVisible == true else { return }
            self.panel?.makeKeyAndOrderFront(nil); self.store.focusToken = UUID()
        }
        quickPreview.navigate = { [weak self] in self?.store.movePreviewSelection($0) }
        let previewPolicy = store.ocrResourcePolicy
        quickPreview.shouldDeferOCR = {
            switch previewPolicy.decision() {
            case .protectedApp, .audioInput, .audioOutput, .audioUnavailable, .lowPower, .cooling: return true
            default: return false // Explicit one-page preview is foreground work.
            }
        }
        store.showLauncher = { [weak self] in self?.showSearch(continuingFlow: true) }
        store.settingsVisibilityChanged = { [weak self] visible in
            self?.synchronizeApplicationPresence()
            if visible {
                self?.hideSearch(animated: false)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        store.prepareSystemAuthorization = { [weak self] in
            self?.synchronizeApplicationPresence()
            self?.hideSearch(animated: false)
            NSApp.unhide(nil); NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: { $0.isVisible && $0 !== self?.panel && $0.canBecomeMain }) {
                window.makeKeyAndOrderFront(nil)
            }
        }
        store.prepareSourceAuthorization = { [weak self] in
            guard let self else { return }
            self.resumeLauncherAfterConsent = self.presentation.isPresented && self.panel?.isVisible == true
            self.sourceConsentWindow = NSApp.keyWindow.flatMap { $0 !== self.panel && $0.isVisible ? $0 : nil }
            self.synchronizeApplicationPresence()
            if self.resumeLauncherAfterConsent { self.hideSearch(animated: false, preserveFocusOrigin: true) }
            NSApp.unhide(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.sourceConsentWindow?.makeKeyAndOrderFront(nil)
        }
        store.finishSourceAuthorization = { [weak self] resolved in
            guard let self else { return }
            let launcher = self.resumeLauncherAfterConsent
            let window = self.sourceConsentWindow
            self.resumeLauncherAfterConsent = false
            self.sourceConsentWindow = nil
            self.synchronizeApplicationPresence()
            guard resolved else {
                if launcher { self.focusReturn.discard() }
                return
            }
            if launcher {
                self.showSearch(continuingFlow: true, preserveFocusOrigin: true)
            } else if let window, window.isVisible {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
        store.prepareTranslation = { [weak self] source in
            guard let self else { return }
            if #available(macOS 15.0, *) {
                self.hideSearch(animated: false)
                self.translationWindow?.close()
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 460), styleMask: [.titled, .closable], backing: .buffered, defer: false)
                window.title = "Spotlight Han · 本機翻譯語言"; window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: TranslationSetupView(store: self.store, source: source, query: self.store.query.trimmingCharacters(in: .whitespacesAndNewlines), close: { [weak self, weak window] in window?.close(); self?.showSearch(continuingFlow: true) }))
                self.translationWindow = window
                window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            }
        }
        hotkey.action = { [weak self] in self?.toggleSearch() }
        store.changeHotkey = { [weak self] binding in self?.setHotkey(binding) }
        let saved = UserDefaults.standard.data(forKey: "shortcutBinding.v1").flatMap { try? JSONDecoder().decode(ShortcutBinding.self, from: $0) }
        if let saved, HotKey.systemConflict(saved) == nil, hotkey.register(saved) { store.hotkeyNotice = saved.display }
        else if hotkey.register() {
            store.hotkeyNotice = ShortcutBinding.standard.display
            if let saved { rejectedBinding = saved; store.hotkeyError = HotKey.systemConflict(saved) ?? "原快捷鍵無法註冊，已使用預設快捷鍵。" }
        } else { store.hotkeyError = "快捷鍵被占用，請從選單列開啟並重新設定。" }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            if event.keyCode == 49, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
               self.store.previewSelectionArmed, self.store.selectedPreviewItem != nil,
               (self.panel?.firstResponder as? NSTextView)?.hasMarkedText() != true {
                if !event.isARepeat { self.toggleFilePreview() }
                return nil
            }
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, event.charactersIgnoringModifiers == "," {
                self.hideSearch(animated: false)
                self.synchronizeApplicationPresence()
                return event
            }
            guard self.hotkey.matches(event) else { return event }
            if !event.isARepeat { self.toggleSearch() }
            return nil
        }
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let loginLaunch = launchEvent?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem))?.booleanValue == true ||
            launchEvent?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !loginLaunch {
            if store.onboarding.hasFinished { showSearch() } else { showOnboarding() }
        }
        updateObservation = store.appUpdater.$available.combineLatest(store.appUpdater.$dismissedVersion).sink { [weak self] _ in
            self?.scheduleLayout()
        }
        store.appUpdater.start()
    }
    func applicationWillTerminate(_ notification: Notification) {
        stopWatchingClicks()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    private func synchronizeApplicationPresence() {
        applicationPresence.synchronize(authorizationInFlight: store.authorizationInFlight)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        synchronizeApplicationPresence()
        store.checkClockSetupOnReturn(); store.loginItem.refresh()
        if let rejectedBinding { setHotkey(rejectedBinding) }
        else if let binding = hotkey.binding { store.hotkeyError = HotKey.systemConflict(binding) ?? "" }
    }
    private func showOnboarding() {
        hideSearch(animated: false)
        if onboardingWindow == nil { onboardingWindow = OnboardingWindowController(store: store) }
        onboardingWindow?.present { [weak self] in self?.showSearch() }
    }
    func applicationDidResignActive(_ notification: Notification) {
        // Also handle keyboard app switching, which has no mouse event.
        guard presentation.isPresented, pendingDismissal == nil else { return }
        dismissAfterMouseRelease(deactivationOnly: true)
    }
    private func watchOutsideClicks() {
        stopWatchingClicks()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // A nonactivating panel can be visible while another application is
        // already active. In that case there is no resign-active notification.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            self?.dismissAfterMouseRelease(deactivationOnly: false)
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            self.pendingDismissal?.cancel()
            self.pendingDismissal = nil
            guard NSApp.modalWindow == nil, panel.attachedSheet == nil,
                  panel.isOutsideClick(in: event.window, at: event.locationInWindow) else { return event }
            self.hideSearch()
            return event.window === panel ? nil : event
        }
    }
    private func stopWatchingClicks() {
        pendingDismissal?.cancel()
        pendingDismissal = nil
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        outsideClickMonitor = nil
        localClickMonitor = nil
    }
    private func dismissAfterMouseRelease(deactivationOnly: Bool) {
        pendingDismissal?.cancel()
        pendingDismissal = Task { @MainActor [weak self] in
            // Let a Finder drag reach the drop target. A successful drop calls
            // showSearch, cancelling this task before it can hide the new session.
            if deactivationOnly { try? await Task.sleep(for: .milliseconds(60)) }
            while !Task.isCancelled && NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(for: .milliseconds(20))
            }
            if !Task.isCancelled, self?.panel?.frame.contains(NSEvent.mouseLocation) == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, let self else { return }
            self.pendingDismissal = nil
            guard self.presentation.isPresented, !deactivationOnly || !NSApp.isActive,
                  NSApp.modalWindow == nil, self.panel?.attachedSheet == nil else { return }
            self.hideSearch()
        }
    }
    private func command(_ key: String) -> Bool {
        if store.diagnosticURL != nil, key != "f" { return false }
        if store.composerMode != nil, key != "f" { return false }
        switch key {
        case "1": store.appLibrary.isEditingCategory = false; store.appLibrary.isPreviewingSuggestions = false; store.appLibrary.select(.all); store.chooseCategory(.apps)
        case "2": store.chooseCategory(.names)
        case "3": store.mode = .shortcuts
        case "4": store.mode = .clipboard
        case "f": store.focusToken = UUID()
        case "k": guard !store.selectedCommands.isEmpty else { return false }; store.showFileActions?()
        case "r": store.revealSelection()
        default: return false
        }
        return true
    }
    private func scheduleLayout() {
        guard !layoutScheduled else { return }
        layoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutScheduled = false
            // Late search or translation updates must not recenter a closing
            // panel. showSearch lays out the newest content before ordering in.
            if self.presentation.isPresented { self.resizePanel() }
        }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        fitLauncherToScreen()
    }
    private func fitLauncherToScreen() {
        guard presentation.isPresented else { return }
        layoutTarget = nil
        resizePanel(animate: false)
    }
    func resizePanel(animate: Bool = true) {
        guard let panel else { return }
        let desired = desiredPanelHeight(currentHeight: layoutTarget?.height ?? panel.frame.height)
        let screen = presentation.isPresented ? (panel.screen ?? NSScreen.main) : (NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main)
        guard let screen else { return }
        let frame = LauncherPlacement.frame(visible: screen.visibleFrame, scale: screen.backingScaleFactor,
                                            anchor: presentation.isPresented ? panel.frame : nil,
                                            desiredHeight: desired)
        let height = frame.height
        if store.isAppBrowser {
            let bodyHeight = max(0, SearchStore.appGridDefaultHeight - (desired - height))
            if store.appGridHeight != bodyHeight { store.appGridHeight = bodyHeight }
        }
        let switchingCategory = layoutMode != store.mode && store.query.isEmpty
        layoutMode = store.mode
        pendingShrink?.cancel()
        pendingShrink = nil
        // An intermediate quick result or a brief empty edit can otherwise
        // reverse the frame animation several times during a single word.
        // Delay only the contraction. A new layout immediately supersedes it.
        if animate, presentation.isPresented, panel.isVisible, store.motionEnabled,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           let previous = layoutTarget, frame.height < previous.height,
           let edit = store.lastEditorEdit, store.mode == .all, store.diagnosticURL == nil, store.details == nil,
           store.composerMode == nil {
            let deadline = edit.advanced(by: .seconds(LauncherMotion.collapseDuration))
            if ContinuousClock.now < deadline {
                pendingShrink = Task { @MainActor [weak self] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    guard !Task.isCancelled, let self, self.presentation.isPresented else { return }
                    self.pendingShrink = nil
                    self.resizePanel()
                }
                return
            }
        }
        guard layoutTarget != frame else { return }
        pendingCollapse?.cancel()
        pendingCollapse = nil
        layoutTarget = frame
        if animate, presentation.isPresented, panel.isVisible, store.motionEnabled, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if switchingCategory && !store.hasBody {
                // Let the content fade at the old size, then resize once. A new
                // click can interrupt the fade without finishing the old resize.
                let finish = ContinuousClock.now.advanced(by: .seconds(LauncherMotion.categoryDismissDuration))
                pendingCollapse = Task { @MainActor [weak self, weak panel] in
                    do { try await Task.sleep(until: finish, clock: .continuous) } catch { return }
                    guard let self, self.layoutTarget == frame, self.presentation.isPresented else { return }
                    self.pendingCollapse = nil
                    panel?.setLauncherFrameImmediately(frame)
                }
            } else if switchingCategory || (!store.hasBody && store.lastEditorEdit != nil) {
                panel.setLauncherFrameImmediately(frame)
            } else {
                LauncherMotion.perform(duration: LauncherMotion.resizeDuration) { panel.animator().setFrame(frame, display: true) }
            }
        } else {
            // An ordered-out window will draw when shown. Synchronous display
            // here would force two complete glass layouts before first input.
            panel.setLauncherFrameImmediately(frame, display: panel.isVisible)
        }
    }
    private func desiredPanelHeight(currentHeight: CGFloat) -> CGFloat {
        let bannerExtra: CGFloat = store.appUpdater.showsBanner ? 48 : 0
        let commandExtra: CGFloat = (store.composerMode == nil && TaskComposerMode.command(store.query) != nil) ? 48 : 0
        let extras = bannerExtra + commandExtra
        if store.diagnosticURL != nil { return 420 + extras }
        if store.composerMode != nil { return 590 + extras }
        if let details = store.details {
            return min(580, CGFloat(300 + (details.count / 50) * 22)) + extras
        }
        if !store.hasBody { return 104 + extras }
        if store.isAppBrowser { return SearchStore.appGridDefaultHeight + 110 + extras }
        // Hold the expanded height during brief keystroke debounces so async
        // search batches do not repeatedly bounce the window up and down.
        if store.awaitingFirstBatch && presentation.isPresented && currentHeight > 220 {
            return currentHeight
        }
        let chrome = resultPanelChromeHeight()
        let listArea = max(store.splitPreview && !store.primaryResultIDs.isEmpty ? 240 : 0, estimatedResultListHeight())
        return min(585, max(252, 110 + chrome + listArea)) + extras
    }
    private func resultPanelChromeHeight() -> CGFloat {
        var height: CGFloat = 94 // filter/mode bar + footer bar + dividers
        if store.parsedFileQuery.active || store.parsedFileQuery.suggestedWeek != nil { height += 38 }
        if store.canSortFileResults || store.showsCalendarSort { height += 36 }
        if !store.hotkeyError.isEmpty { height += 42 }
        if store.otherIndexedResultCount > 0 { height += 34 }
        if !store.parsedFileQuery.active && !store.offersSourceSetup {
            let now = Date()
            let sourceOrder: [SearchMode] = [.names, .contents, .notes, .contacts, .calendar, .reminders, .mail, .shortcuts, .alarms]
            let attention = sourceOrder.filter { store.sourceHealth[$0]?.needsAttention(at: now) == true }
            if store.mode == .all, !attention.isEmpty {
                height += 26 + CGFloat(min(2, attention.count)) * 28
                if store.pendingPermissionSources.count > 1 { height += 30 }
                if attention.count > 2 { height += 20 }
            } else if store.mode != .all, store.sourceHealth[store.mode] != nil {
                height += 68
            }
        }
        if store.translationResult != nil {
            height += 48 + (store.translationExpanded ? store.translationHeight : 0)
        }
        return height
    }
    private func estimatedResultListHeight() -> CGFloat {
        if store.mode == .alarms && store.allQuickResults.isEmpty { return 156 }
        let visibleIDs = store.primaryResultIDs
        if visibleIDs.isEmpty { return store.searching ? 120 : 176 }
        let quickByID = store.snapshot.quick
        let fileByID = store.snapshot.files
        var total: CGFloat = 20 + CGFloat(store.snapshot.headings.count) * 22
        for id in visibleIDs.prefix(10) {
            if let quick = quickByID[id] {
                total += (quick.id == "quick:calculator" || quick.supplement != nil) ? 72 : 58
            } else if let file = fileByID[id] {
                let hasSnippet = !file.excerpt.isEmpty || (file.source == "文件・系統索引" && store.documentPreviews[file.id] != .noLiteralMatch)
                total += (hasSnippet ? 86 : 60) + (file.location == nil ? 0 : 18)
            }
            if total >= 350 { break }
        }
        return min(350, max(76, total))
    }
    private func setHotkey(_ binding: ShortcutBinding) {
        if let conflict = HotKey.systemConflict(binding) { rejectedBinding = binding; store.hotkeyError = conflict; return }
        guard hotkey.register(binding) else {
            rejectedBinding = binding
            store.hotkeyError = "無法使用 \(binding.display)，可能已被系統或其他 App 占用。原快捷鍵仍可使用；⌘Space 請先關閉 Spotlight 的同名快捷鍵。"
            return
        }
        rejectedBinding = nil
        store.hotkeyNotice = binding.display; store.hotkeyError = ""
        if let data = try? JSONEncoder().encode(binding) { UserDefaults.standard.set(data, forKey: "shortcutBinding.v1") }
    }
    func toggleSearch() {
        guard !store.authorizationInFlight, NSApp.modalWindow == nil, translationWindow?.attachedSheet == nil else { return }
        // Carbon and a local monitor can observe the same physical press. Ignore only that tiny duplicate window.
        guard Date().timeIntervalSince(lastToggle) > 0.04 else { return }
        lastToggle = Date()
        let active = NSApp.isActive && !NSApp.isHidden
        let visible = panel?.isVisible == true
        let action = presentation.toggle(applicationActive: active, windowVisible: visible)
        Logger(subsystem: "local.hansearch.mac", category: "hotkey").info("Toggle launcher; active=\(active, privacy: .public), visible=\(visible, privacy: .public)")
        if action == .hide { hideSearch(returnFocus: true) } else { showSearch() }
    }
    private func hideSearch(animated: Bool = true, returnFocus: Bool = false, preserveFocusOrigin: Bool = false) {
        panel?.cancelPendingResultDrag()
        // A cancelled collapse never applied its target. Reopening mid-fade
        // must re-evaluate the actual frame, even when the query didn't change.
        pendingShrink?.cancel(); pendingShrink = nil
        if pendingCollapse != nil { layoutTarget = nil }
        pendingCollapse?.cancel()
        pendingCollapse = nil
        stopWatchingClicks()
        if !returnFocus && !preserveFocusOrigin { focusReturn.discard() }
        quickPreview.dismiss(restoreFocus: false)
        if store.headerExpanded { store.headerExpanded = false }
        store.launcherDidHide()
        presentation.hide(); fadeGeneration += 1
        guard let panel else { return }
        let generation = fadeGeneration
        panel.ignoresMouseEvents = true
        if returnFocus { focusReturn.restore(excluding: panel) }
        guard panel.isVisible, animated, store.motionEnabled else {
            panel.orderOut(nil); panel.alphaValue = 1
            return
        }
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? LauncherMotion.reducedFadeDuration : LauncherMotion.hideDuration
        LauncherMotion.perform(duration: duration, changes: { panel.animator().alphaValue = 0 }) { [weak self, weak panel] in
            guard let self, self.fadeGeneration == generation, !self.presentation.isPresented else { return }
            guard let panel else { return }
            panel.orderOut(nil); panel.alphaValue = 1
        }
    }
    private func toggleFilePreview() {
        guard let item = store.selectedPreviewItem else { return }
        if quickPreview.isPresented { quickPreview.dismiss() }
        else { quickPreview.present(FilePreviewRequest(item: item, query: store.matchText), relativeTo: panel) }
    }
    func showSearch(continuingFlow: Bool = false, preserveFocusOrigin: Bool = false) {
        guard !store.authorizationInFlight, let panel, NSApp.modalWindow == nil else { return }
        synchronizeApplicationPresence()
        if !store.onboarding.hasFinished { showOnboarding(); return }
        if store.onboardingPresented { onboardingWindow?.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        if !preserveFocusOrigin { focusReturn.capture() }
        store.prepareLauncherForOpening(continuingFlow: continuingFlow)
        fadeGeneration += 1
        // A closing panel can still be visible after activation was returned to
        // the previous app. Reverse it in place, including on another display.
        let reversingClose = panel.isVisible && panel.ignoresMouseEvents
        let wasVisible = panel.isVisible && !NSApp.isHidden && (NSApp.isActive || reversingClose)
        if reversingClose { presentation.show() }
        // Resize offscreen on entry; later structural expansions retarget the native window animation.
        let changedScreen = reversingClose && panel.screen?.frame.contains(NSEvent.mouseLocation) == false
        if !wasVisible || changedScreen { presentation.hide(); layoutTarget = nil }
        resizePanel()
        let fade = store.motionEnabled
        if !panel.isVisible { panel.alphaValue = fade ? 0 : 1 }
        panel.ignoresMouseEvents = false
        presentation.show()
        watchOutsideClicks()
        if NSApp.isHidden { NSApp.unhide(nil) }
        // Let the nonactivating panel claim keyboard focus before requesting
        // the asynchronous handoff from the previous foreground application.
        panel.makeKeyAndOrderFront(nil)
        if !panel.isKeyWindow { panel.makeKey() }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        if !store.actionInFlight && store.composerCreated == nil { LauncherSearchField.focusOnOpen(in: panel) }
        // Let the field editor acquire focus before triggering a glass layout.
        if !store.headerExpanded { store.headerExpanded = true }
        store.focusToken = UUID()
        if fade {
            let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? LauncherMotion.reducedFadeDuration : LauncherMotion.showDuration
            LauncherMotion.perform(duration: duration) { panel.animator().alphaValue = 1 }
        } else { panel.alphaValue = 1 }
        store.refreshIfNeeded()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window = translationWindow, window.isVisible { window.makeKeyAndOrderFront(nil) }
        else if NSApp.modalWindow == nil { showSearch() }
        return true
    }
}

/// Keep the hosting surface clear; only the individual native glass shapes draw chrome.
private final class TransparentHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}
