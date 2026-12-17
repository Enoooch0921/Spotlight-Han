import SwiftUI
import AppKit
import UniformTypeIdentifiers
import HanSearchCore

struct ContentView: View {
    @ObservedObject var store: SearchStore
    @State private var dropTarget = false
    @State private var focused = false
    @FocusState private var appGridFocused: Bool
    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var spatialMotion: Bool { store.motionEnabled && !reduceMotion }
    private var headerExtended: Bool { !spatialMotion || store.headerExpanded }
    private var headerAnimation: Animation? {
        guard spatialMotion else { return nil }
        return headerExtended ? LauncherMotion.unfold : LauncherMotion.fold
    }
    private enum Surface: Equatable { case collapsed, results, files, apps, composer, inspection }
    private var surface: Surface {
        if store.diagnosticURL != nil { return .inspection }
        if store.composerMode != nil { return .composer }
        if !store.hasBody { return .collapsed }
        if store.isAppBrowser { return .apps }
        return store.mode == .names && store.query.isEmpty ? .files : .results
    }
    private static let headerHeight: CGFloat = 56
    private static let categoryWidth: CGFloat = 56
    private static let categorySpacing: CGFloat = 10
    private static let categories: [(mode: SearchMode, symbol: String, hint: String)] = [
        (.apps, "square.grid.2x2", "應用程式 ⌘1"), (.names, "folder", "檔案 ⌘2"),
        (.shortcuts, "square.stack.3d.up", "捷徑 ⌘3"), (.clipboard, "doc.on.clipboard", "剪貼板 ⌘4")
    ]
    private static func foldedOffset(_ slot: Int) -> CGFloat {
        -CGFloat(slot + 1) * (categoryWidth + categorySpacing) - 4
    }
    private let filters: [SearchMode] = [.all, .videos, .contents, .notes, .contacts, .calendar, .reminders, .alarms, .mail]
    var body: some View {
        layout
        .overlay {
            if dropTarget { Label(L.text("放開以檢查檔案"), systemImage: "doc.text.magnifyingglass").padding(12).background(.regularMaterial, in: Capsule()).allowsHitTesting(false) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTarget) { providers in
            guard store.composerMode == nil, providers.count == 1, let provider = providers.first else { return false }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else { return }
                Task { @MainActor in
                    guard store.composerMode == nil else { return }
                    store.inspectFile(url)
                    store.showLauncher?()
                }
            }
            return true
        }
        .padding(.horizontal, LauncherPanel.horizontalMargin)
        .padding(.top, LauncherPanel.topMargin)
        .padding(.bottom, LauncherPanel.bottomMargin)
        .frame(maxWidth: LauncherPlacement.width, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            if #available(macOS 15.0, *) { TranslationBridge(store: store) }
        }
        .onAppear { focused = true }
        .onChange(of: store.sourceHealth[store.mode]?.phase) { _, _ in store.onLayoutChanged?() }
        .onChange(of: store.inputRevision) { _, _ in store.searchIfNeeded() }
        .onChange(of: store.mode) { _, mode in
            if appGridFocused { appGridFocused = false }
            if !focused { focused = true }
            if mode == .apps { store.appLibrary.select(.all) }
            else {
                if store.appLibrary.isEditingCategory { store.appLibrary.isEditingCategory = false }
                if store.appLibrary.isPreviewingSuggestions { store.appLibrary.isPreviewingSuggestions = false }
            }
        }
        .onChange(of: store.focusToken) { _, _ in
            dropTarget = false
            appGridFocused = false; focused = true
        }
        .onKeyPress(.downArrow) { vertical(1) }
        .onKeyPress(.upArrow) { vertical(-1) }
        .onKeyPress(.leftArrow) { horizontal(-1) }
        .onKeyPress(.rightArrow) { horizontal(1) }
        .onKeyPress(.return) { if store.isAppBrowser && appGridFocused && !store.appLibrary.isEditingCategory && !store.appLibrary.isPreviewingSuggestions { openApp(); return .handled }; return .ignored }
        .onExitCommand { escape() }
        .environment(\.locale, store.interfaceLanguage.locale)
        .environment(\.launcherMotionEnabled, store.motionEnabled)
        .id(store.interfaceLanguage.rawValue)

    }
    private var headerBar: some View {
        HStack(spacing: Self.categorySpacing) {
            HStack(spacing: 12) {
                Image(systemName: store.composerMode == .event ? "calendar.badge.plus" : store.composerMode == .reminder ? "checklist" : "magnifyingglass")
                    .font(.system(size: 21, weight: .regular)).foregroundStyle(.secondary)
                    .frame(width: 30, height: 40)
                    .overlay { LauncherMoveHandle().help(L.text("拖曳以移動搜尋視窗")) }
                LauncherSearchField(text: Binding(get: { store.query }, set: { store.editQuery($0) }), focused: $focused,
                    placeholder: L.text(store.composerMode == nil ? (store.isAppBrowser ? "搜尋應用程式…" : "Spotlight Han 搜尋") : "輸入時間和事項…"),
                    accessibilityLabel: L.text(store.composerMode == nil ? "Spotlight Han 繁簡搜尋" : "輸入時間和事項"),
                    enabled: !store.actionInFlight && store.composerCreated == nil,
                    inspectDroppedFile: store.composerMode == nil ? { url in
                        store.inspectFile(url)
                        store.showLauncher?()
                    } : nil,
                    submit: {
                        guard store.diagnosticURL == nil else { return }
                        if store.isAppBrowser {
                            if let quick = store.appSettingsResults.first { store.selection = quick.id; store.openSelection() }
                            else { openApp() }
                        } else { store.openSelection() }
                    }, tab: { store.enterComposer() }, move: { vertical($0) == .handled }, escape: escape)
                    .frame(height: 34)
                if store.composerMode == nil && !store.query.isEmpty {
                    Button { store.query = ""; focused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 24, height: 32).contentShape(Rectangle())
                    }.buttonStyle(LauncherButtonStyle()).help(L.text("清除搜尋"))
                        .accessibilityLabel(L.text("清除搜尋"))
                }
                if store.actionInFlight || store.composerParsing { ProgressView().controlSize(.small) }
                if store.composerMode != nil {
                    Button { store.cancelComposer() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 28, height: 32).contentShape(Rectangle()) }
                        .buttonStyle(LauncherButtonStyle()).disabled(store.actionInFlight).help(L.text("返回搜尋"))
                }
            }
            .padding(.leading, 16).padding(.trailing, 18)
            .frame(height: Self.headerHeight)
            .spotlightGlass(Capsule())
            .launcherGlassIdentity("search-field", in: glassNamespace)
            .scaleEffect(headerExtended ? 1 : LauncherMotion.headerScale, anchor: .leading)
            .animation(headerAnimation, value: headerExtended)
            .zIndex(1)
            if store.composerMode == nil {
                HStack(spacing: Self.categorySpacing) {
                    ForEach(Self.categories.indices, id: \.self) { slot in
                        let item = Self.categories[slot]
                        category(item.mode, slot: slot, symbol: item.symbol, hint: item.hint)
                    }
                }
            }
        }
    }
    private var layout: some View {
        VStack(spacing: 10) {
            Group {
                if #available(macOS 26, *) {
                    GlassEffectContainer(spacing: Self.categorySpacing) { headerBar }
                } else { headerBar }
            }
            .overlay(alignment: .trailing) {
                if store.composerMode == nil {
                    CategoryIndicator(selectedSlot: Self.categories.firstIndex(where: { $0.mode == store.mode }),
                                      headerExtended: headerExtended, headerAnimation: headerAnimation,
                                      spatialMotion: spatialMotion, motionEnabled: store.motionEnabled)
                }
            }
            AppUpdateBanner(updater: store.appUpdater)
            if store.composerMode == nil, let command = TaskComposerMode.command(store.query) {
                Button { store.enterComposer() } label: {
                    HStack {
                        Label(L.text(command == .event ? "按 Tab 新增行事曆行程" : "按 Tab 新增提醒事項"), systemImage: command == .event ? "calendar.badge.plus" : "checklist")
                        Spacer(); Text("Tab ⇥").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }.padding(.horizontal, 18).padding(.vertical, 10).contentShape(Rectangle())
                }.buttonStyle(.plain).spotlightBodySurface(Capsule())
            }
            LauncherBody(surface: surface, emptyQuery: store.query.isEmpty, expanded: store.headerExpanded,
                         headerExtended: headerExtended, headerAnimation: headerAnimation,
                         spatialMotion: spatialMotion, motionEnabled: store.motionEnabled) { visible in
                AppBrowserHost(store: store, query: store.query, settingsResults: store.appSettingsResults,
                               motionEnabled: store.motionEnabled,
                               usesHabits: store.habits.enabled && !store.habits.history.entries.isEmpty,
                               gridFocused: appGridFocused,
                               active: store.headerExpanded && surface == .apps,
                               visible: visible)
                    .frame(height: store.appGridHeight, alignment: .top)
                    .focusable(surface == .apps)
                    .focused($appGridFocused)
                    .focusEffectDisabled()
                    .allowsHitTesting(surface == .apps)
                    .accessibilityHidden(surface != .apps)
            } panel: {
                if let url = store.diagnosticURL { FileInspectionView(store: store, url: url).id(url).transition(.opacity) }
                else if store.composerMode != nil { TaskComposerView(store: store).transition(.opacity) }
                else if surface == .results || surface == .files {
                    resultPanel.transition(.asymmetric(
                        insertion: .opacity,
                        removal: surface == .files
                            ? .opacity.animation(LauncherMotion.collapseCategory(enabled: store.motionEnabled))
                            : .identity
                    ))
                }
            }
        }
    }

    // Keep transient fade state local so the header, field editor and result
    // controls do not rebuild for each phase of a category change.
    private struct LauncherBody<Grid: View, Panel: View>: View {
        let surface: Surface
        let emptyQuery: Bool
        let expanded: Bool
        let headerExtended: Bool
        let headerAnimation: Animation?
        let spatialMotion: Bool
        let motionEnabled: Bool
        @ViewBuilder let grid: (Bool) -> Grid
        @ViewBuilder let panel: Panel
        @State private var keepAppGrid = false
        @State private var presentedSurface: Surface = .collapsed
        @State private var bodyContentVisible = false

        var body: some View {
            if surface != .collapsed || keepAppGrid || presentedSurface != .collapsed {
                Color.clear
                    .overlay(alignment: .top) {
                        if surface == .apps || (keepAppGrid && emptyQuery) {
                            grid(surface == .apps || (surface == .collapsed && presentedSurface == .apps))
                        }
                    }
                    .overlay { panel }
                    .offset(y: spatialMotion && !headerExtended ? -LauncherMotion.travel : 0)
                    .clipped()
                    .animation(headerAnimation, value: headerExtended)
                    .spotlightBodySurface(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .opacity(bodyContentVisible ? 1 : 0)
                    .transition(.identity)
                    .allowsHitTesting(surface != .collapsed)
                    .accessibilityHidden(surface == .collapsed)
                    .onChange(of: surface, initial: true) { _, _ in updateSurface() }
                    .task(id: expanded) {
                        guard !expanded, keepAppGrid else { return }
                        // When the four buttons are showing, keep the already
                        // hidden, unfiltered grid through a quick close/reopen.
                        // Never delay the window fade or retain a query here.
                        if surface == .collapsed && emptyQuery {
                            do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        }
                        if !Task.isCancelled { keepAppGrid = false }
                    }
            }
        }

        private func updateSurface() {
            if surface == .apps { keepAppGrid = true }
            else if !emptyQuery || surface == .composer || surface == .inspection { keepAppGrid = false }
            let expanding = surface != .collapsed
            if expanding { presentedSurface = surface }
            guard bodyContentVisible != expanding else { return }
            let animation: Animation?
            if expanding {
                animation = LauncherMotion.structure(enabled: motionEnabled)
            } else if emptyQuery && (presentedSurface == .apps || presentedSurface == .files) {
                animation = LauncherMotion.collapseCategory(enabled: motionEnabled)
            } else {
                animation = LauncherMotion.collapseContent(enabled: motionEnabled)
            }
            // Hide the native grid only after its enclosing surface has faded.
            // Hit testing, accessibility and keyboard focus follow the new mode immediately.
            withAnimation(animation, completionCriteria: .removed) {
                bodyContentVisible = expanding
            } completion: {
                if !bodyContentVisible { presentedSurface = .collapsed }
            }
        }
    }

    private struct CategoryIndicator: View {
        let selectedSlot: Int?
        let headerExtended: Bool
        let headerAnimation: Animation?
        let spatialMotion: Bool
        let motionEnabled: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var lastCategorySlot = 0

        var body: some View {
            let stride = ContentView.categoryWidth + ContentView.categorySpacing
            let slot = selectedSlot ?? lastCategorySlot
            return ZStack(alignment: .leading) {
                Capsule().fill(Color.accentColor)
                    .frame(width: 18, height: 3.5)
                    .offset(x: (ContentView.categoryWidth - 18) / 2 + CGFloat(slot) * stride, y: 18)
                    .animation(spatialMotion ? LauncherMotion.categoryTravel : nil, value: slot)
                    .opacity(selectedSlot != nil ? 1 : 0)
                    .animation(selectedSlot == nil ? LauncherMotion.collapseCategory(enabled: motionEnabled)
                               : LauncherMotion.opacity(enabled: motionEnabled, reduceMotion: reduceMotion), value: selectedSlot != nil)
                    .offset(x: headerExtended ? 0 : ContentView.foldedOffset(slot))
                    .opacity(headerExtended ? 1 : 0)
                    .animation(headerAnimation, value: headerExtended)
            }
            .frame(width: CGFloat(ContentView.categories.count) * stride - ContentView.categorySpacing, height: ContentView.headerHeight, alignment: .leading)
            .allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: selectedSlot, initial: true) { _, slot in
                if let slot { lastCategorySlot = slot }
            }
        }
    }

    private func category(_ mode: SearchMode, slot: Int, symbol: String, hint: String) -> some View {
        let selected = store.mode == mode
        let movement = store.mode == .all ? LauncherMotion.categoryDismiss : LauncherMotion.categoryTravel
        return Button {
            store.chooseCategory(selected ? .all : mode); focused = true
        } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .regular))
                .foregroundStyle(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .offset(y: selected && spatialMotion ? -2.5 : 0)
                .animation(spatialMotion ? movement : nil, value: selected)
                .opacity(headerExtended ? 1 : 0)
                .animation(spatialMotion ? (headerExtended ? LauncherMotion.results : .easeOut(duration: 0.09)) : nil, value: headerExtended)
                .frame(width: Self.categoryWidth, height: Self.headerHeight)
                .contentShape(.interaction, Circle())
        }.buttonStyle(LauncherButtonStyle(prominentPress: true, shape: AnyShape(Circle())))
            // The glyph responds to pressure while its native glass stays in place.
            .spotlightGlass(Circle())
            .launcherGlassIdentity("category-" + mode.rawValue, in: glassNamespace)
            .help(L.text(hint)).accessibilityLabel(L.text(hint))
            .accessibilityAddTraits(selected ? .isSelected : [])
            // Fold all four controls smoothly behind the trailing edge of the search capsule.
            .scaleEffect(headerExtended ? 1 : 0.94)
            .opacity(headerExtended ? 1 : 0)
            .offset(x: headerExtended ? 0 : Self.foldedOffset(slot))
            .animation(headerAnimation, value: headerExtended)
    }
    private var resultPanel: some View {
        let pendingFile = store.keepsFileControls
        let showFileSort = store.canSortFileResults || pendingFile
        let visibleIDs = store.primaryResultIDs
        let activeCategory = Self.categories.first(where: { $0.mode == store.mode })
        return VStack(spacing: 0) {
            if let activeCategory {
                HStack(spacing: 10) {
                    Button { store.chooseCategory(.all); focused = true } label: {
                        Image(systemName: "arrow.left").frame(width: 26, height: 26).contentShape(Rectangle())
                    }.buttonStyle(LauncherButtonStyle()).help(L.text("返回搜尋"))
                    Label(L.text(store.mode.rawValue), systemImage: activeCategory.symbol)
                        .font(.system(size: 13, weight: .semibold))
                    if !visibleIDs.isEmpty {
                        Text(String(visibleIDs.count))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button { store.chooseCategory(.all); focused = true } label: {
                        Text(L.text("全部")).font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .contentShape(Capsule())
                    }.buttonStyle(LauncherButtonStyle(shape: AnyShape(Capsule())))
                }.padding(.horizontal, 14).padding(.vertical, 9)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(filters, id: \.self) { mode in
                            let selected = store.mode == mode
                            Button { store.mode = mode; focused = true } label: {
                                Text(L.text(mode.rawValue))
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .padding(.horizontal, 11).padding(.vertical, 6)
                                    .contentShape(Capsule())
                            }.buttonStyle(LauncherButtonStyle(shape: AnyShape(Capsule())))
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .launcherSelectionAnchor(mode.rawValue)
                        }
                    }
                    .launcherSelectionBackground(store.mode.rawValue, cornerRadius: 16)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                }
                .mask(
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24)
                    }
                )
            }
            Divider().padding(.horizontal, 16)
            FileFilterBar(store: store)
            if showFileSort || store.showsCalendarSort {
                HStack(spacing: 12) {
                    if showFileSort {
                        Picker(L.text("檔案排序"), selection: $store.fileSort) {
                            ForEach(FileResultSort.allCases, id: \.self) { order in Text(L.text(order.title)).tag(order) }
                        }.fixedSize()
                        if store.readingFileDates {
                            ProgressView().controlSize(.mini)
                            Text(L.text("正在讀取建立日期…")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if store.showsCalendarSort {
                        Picker(L.text("行事曆排序"), selection: $store.calendarSort) {
                            ForEach(CalendarResultSort.allCases, id: \.self) { order in Text(L.text(order.title)).tag(order) }
                        }.fixedSize()
                    }
                    Spacer(minLength: 0)
                }.controlSize(.small).padding(.horizontal, 16).padding(.vertical, 7)
            }
            if !store.hotkeyError.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Label(L.text(store.hotkeyError), systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange)
                    Spacer(minLength: 0)
                    SettingsEntryButton(store: store) { Text(L.text("前往設定")) }.controlSize(.small)
                }.padding(.horizontal, 16).padding(.vertical, 9)
            }
            if let details = store.details {
                VStack(alignment: .leading, spacing: 16) {
                    ScrollView { HighlightedText(text: details, query: store.allQuickResults.first(where: { $0.id == store.selection })?.supplement?.query ?? store.query).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    HStack {
                        Button(L.text("複製內容")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(details, forType: .string) }
                        Spacer(); Button(L.text("返回搜尋")) { store.details = nil; focused = true }
                    }
                }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.mode == .alarms && store.allQuickResults.isEmpty {
                AlarmListView { store.connect(.alarms) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.offersSourceSetup || (store.mode == .clipboard && !store.clipboardEnabled) {
                SourceInvitation(store: store) { focused = true }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleIDs.isEmpty && !store.awaitingFirstBatch {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                resultList(store.snapshot)
            }
            if store.otherIndexedResultCount > 0 {
                HStack {
                    Button { store.toggleOtherIndexedResults() } label: {
                        Label(L.format(store.showOtherIndexedResults ? "收起其他系統索引結果（%@）" : "其他系統索引結果（%@）", String(store.otherIndexedResultCount)), systemImage: store.showOtherIndexedResults ? "chevron.up" : "chevron.down")
                    }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                        .help(L.text("尚未確認完整內文命中，可能只有檔名、中繼資料或系統分詞符合；預設收起。"))
                    Spacer()
                }.padding(.horizontal, 16).padding(.vertical, 7)
            }
            if !store.parsedFileQuery.active && !store.offersSourceSetup { SearchSourceHealthBanner(store: store) }
            if let translation = store.translationResult, store.details == nil {
                Divider().padding(.horizontal, 16)
                SearchTranslationAccessory(store: store, item: translation)
            }
            Divider().padding(.horizontal, 16)
            CursorRegion {
              HStack(spacing: 8) {
                if let selected = store.selection, let position = visibleIDs.firstIndex(of: selected) {
                    Text("\(position + 1) / \(visibleIDs.count)").font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary).fixedSize()
                        .accessibilityLabel(L.format("第 %@ 筆，共 %@ 筆", String(position + 1), String(visibleIDs.count)))
                }
                Group {
                    if store.showsSearchProgress {
                        SearchActivityView(store: store)
                    } else {
                        HStack(spacing: 6) {
                            if store.mode != .clipboard && store.mode != .calendar && (store.catalogRefreshing || store.indexing) { ProgressView().controlSize(.mini) }
                            Text(L.text(statusText)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .frame(height: 24)
                Spacer(minLength: 4)
                if store.documentIndexRoots.isEmpty && store.fullTextInAll && [.all, .contents].contains(store.mode) {
                    Button(L.text("加入文件資料夾…")) { store.chooseFolder() }.controlSize(.small)
                } else if store.catalogRoots.isEmpty && [.all, .names, .videos].contains(store.mode) {
                    Button(L.text("選擇資料夾…")) { store.chooseCatalogFolder() }.controlSize(.small)
                }
                if let id = store.rankingUndo {
                    Button(L.text("復原降序")) { store.setLowered(false, fileID: id) }.controlSize(.small)
                }
                if pendingFile || store.selection != nil {
                    Button { store.splitPreview.toggle(); focused = true } label: {
                        Image(systemName: "sidebar.right").foregroundStyle(store.splitPreview ? Color.accentColor : .secondary)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }.buttonStyle(LauncherButtonStyle()).help(L.text("雙欄預覽"))
                        .accessibilityLabel(L.text("雙欄預覽")).accessibilityAddTraits(store.splitPreview ? .isSelected : [])
                        .disabled(pendingFile)
                    Button(L.text("操作 ⌘K")) { store.showFileActions?() }.controlSize(.small).disabled(pendingFile)
                }
                if pendingFile || store.selectedPreviewItem != nil {
                    Button(L.text(store.previewSelectionArmed ? "空白鍵 預覽" : "快速預覽")) { if let item = store.selectedPreviewItem { store.previewFile(item) } }
                        .buttonStyle(LauncherButtonStyle()).font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .help(L.text("先選取檔案，再按空白鍵預覽；輸入搜尋詞時仍可打空格。"))
                        .disabled(pendingFile)
                }
                if store.mode == .clipboard && store.clipboardEnabled {
                    if store.clipboardAccessDenied {
                        Button(L.text("開啟隱私權設定")) { store.openSourcePrivacy(.clipboard) }.controlSize(.small)
                    }
                    Button(L.text("關閉並清除")) { store.clipboardEnabled = false; focused = true }.controlSize(.small)
                } else if [.all, .names, .videos].contains(store.mode) {
                    Button { store.refreshCatalog() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(LauncherButtonStyle()).disabled(store.catalogRefreshing || store.catalogRoots.isEmpty).help(L.text("更新檔名清單"))
                }
                SettingsEntryButton(store: store) { Image(systemName: "gearshape").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(LauncherButtonStyle()).help(L.text("設定與資料來源"))
                if store.selection != nil {
                    Text(L.text(store.mode == .clipboard ? "↵ 複製" : "↵ 開啟")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }
    private func resultList(_ data: ResultSnapshot) -> some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(data.visible, id: \.self) { id in
                            VStack(alignment: .leading, spacing: 2) {
                                if let heading = data.headings[id] {
                                    Text(L.text(heading)).font(LauncherTheme.sectionFont)
                                        .foregroundStyle(.secondary).padding(.leading, 12).padding(.top, 4)
                                        .accessibilityAddTraits(.isHeader)
                                }
                                ResultFocusRegion(row: store.cursor.row(id)) { selected in
                                    let traveling = selected && !store.repeatingSelection
                                    if let item = data.quick[id] {
                                        quickRow(item, selected: selected).launcherSelectionAnchor(id, active: traveling)
                                    } else if let item = data.files[id] {
                                        fileRow(item, selected: selected).launcherSelectionAnchor(id, active: traveling)
                                    }
                                }
                            }.id(id)
                             .transition(.asymmetric(insertion: store.fadesIn(id) ? .opacity.animation(LauncherMotion.results) : .identity,
                                                     removal: .identity))
                        }
                    }
                    .modifier(ResultSelectionLayer(store: store))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background {
                    CursorRegion {
                        Color.clear.onChange(of: store.selection) { _, id in
                            guard let id, data.visible.contains(id) else { return }
                            proxy.scrollTo(id)
                        }
                    }
                }
                .onChange(of: store.splitPreview) { _, _ in
                    // Wait for the new column width before resolving the lazy row.
                    DispatchQueue.main.async {
                        guard let id = store.selection, data.visible.contains(id) else { return }
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .onChange(of: data.visible) { previous, ids in
                    let selected = store.selection ?? ""
                    if let old = previous.firstIndex(of: selected), let next = ids.firstIndex(of: selected), old != next {
                        proxy.scrollTo(selected)
                    }
                }
            }
            if store.splitPreview {
                Divider()
                CursorRegion {
                    let selected = store.selection ?? ""
                    let file = data.files[selected], quick = data.quick[selected]
                    SplitPreview(file: file, quick: quick, excerpt: file.map(store.excerpt(for:)) ?? "",
                             query: file?.supplement?.query ?? quick?.supplement?.query ?? store.matchText)
                    .frame(width: 264)
                    .transition(.opacity.animation(LauncherMotion.structure(enabled: store.motionEnabled)))
                }
            }
        }

    }
    // The layout can outlive a result while the editor or a source is updating.
    // Validate the same revision and content at the time of the gesture.
    private func rowValidator(_ id: String, matches: @escaping (ResultSnapshot) -> Bool) -> @MainActor () -> Bool {
        { [weak store, revision = store.inputRevision] in
            guard let store, store.inputRevision == revision, store.details == nil,
                  store.diagnosticURL == nil, store.composerMode == nil, !store.isAppBrowser else { return false }
            let current = store.snapshot
            return current.visible.contains(id) && matches(current)
        }
    }
    private func fileRow(_ item: SearchItem, selected: Bool) -> some View {
        let isCurrent = rowValidator(item.id) { $0.files[item.id] == item }
        return LauncherResultRowContainer(selected: selected, immediate: selected && store.repeatingSelection) {
            HStack(alignment: .center, spacing: 10) {
                ResultRow(item: item, query: store.matchText, preview: store.documentPreviews[item.id]).equatable()
                if case .subtitle(_, .some) = item.location {
                    Button { if isCurrent() { store.playSubtitle(item) } } label: {
                        Image(systemName: "play.circle").font(.title3).frame(width: 24, height: 24)
                    }.buttonStyle(LauncherButtonStyle()).help(L.text("從命中時間播放影片"))
                        .accessibilityLabel(L.text("從命中時間播放影片"))
                }
                if store.favorites.contains(item.id) {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(Color.accentColor)
                        .accessibilityLabel(L.text("已加入收藏"))
                }
                Image(systemName: "return").font(.caption).foregroundStyle(.secondary)
                    .opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
        }
        .onTapGesture(count: 2) { if isCurrent() { store.selection = item.id; store.openSelection() } }
        .onTapGesture { if isCurrent() { store.selection = item.id; store.previewSelectionArmed = true } }
        .background { ResultDragRegion(payload: .url(item.url), isCurrent: isCurrent) }
        .contextMenu { ResultMenu { store.commands(for: item) } }
    }
    private func openApp() {
        if let app = store.appLibrary.selected(query: store.query), store.appLibrary.open(app, query: store.query) { store.hideLauncher?() }
    }
    private func escape() {
        store.escapeLauncherLayer()
    }
    private func vertical(_ direction: Int) -> KeyPress.Result {
        guard store.diagnosticURL == nil, !store.appLibrary.isEditingCategory, !store.appLibrary.isPreviewingSuggestions else { return .ignored }
        guard store.isAppBrowser else { store.moveSelection(direction); return .handled }
        if !appGridFocused {
            guard direction > 0 else { return .ignored }
            focused = false; appGridFocused = true; store.appLibrary.selectFirst(query: store.query)
        } else {
            let apps = store.appLibrary.items(query: store.query)
            let index = apps.firstIndex { $0.id == store.appLibrary.selection } ?? 0
            let columns = store.appLibrary.listView ? 1 : 5
            if direction < 0 && index < columns { appGridFocused = false; focused = true }
            else { store.appLibrary.move(direction * columns, query: store.query) }
        }
        return .handled
    }
    private func horizontal(_ direction: Int) -> KeyPress.Result {
        guard store.isAppBrowser, appGridFocused, !store.appLibrary.isEditingCategory, !store.appLibrary.isPreviewingSuggestions else { return .ignored }
        store.appLibrary.move(direction, query: store.query); return .handled
    }
    private var statusText: String {
        if !store.notice.isEmpty { return store.notice }
        if store.mode == .clipboard {
            if store.clipboardAccessDenied { return "系統已封鎖剪貼板存取" }
            return store.clipboardEnabled ? "剪貼板記錄已啟用 · 僅限本次執行" : "剪貼板記錄已關閉"
        }
        if store.offersSourceSetup { return store.shouldOfferSourcePrivacy(store.mode) ? "需要授權" : "未連接" }
        if store.mode == .calendar { return store.personalStatus[.calendar] ?? "未連接" }
        if let activity = store.activityDescription { return activity }
        if store.mode == .contents { return store.documentIndexRoots.isEmpty ? "加入文件資料夾以建立 Han 全文索引" : store.indexNotice }
        if store.mode == .notes || store.mode == .contacts || store.mode == .reminders || store.mode == .mail || store.mode == .shortcuts {
            return store.personalStatus[store.mode] ?? "尚未連接 · 前往設定啟用"
        }
        let summary = store.mode == .all && store.fullTextInAll && store.catalogRoots.isEmpty ? L.text(store.spotlightSupplement ? "Han 文件索引＋Spotlight 補充" : store.documentIndexRoots.isEmpty ? "尚未建立 Han 文件索引" : "Han 文件索引・已選資料夾") : L.text(store.catalogStatus)
        return summary + (store.query.isEmpty ? "" : String(format: L.text(" · 比對 %.1f ms"), store.milliseconds))
    }
    private func quickRow(_ item: QuickResult, selected: Bool) -> some View {
        let isCurrent = rowValidator(item.id) { $0.quick[item.id] == item }
        return LauncherResultRowContainer(selected: selected, immediate: selected && store.repeatingSelection) {
            HStack(spacing: 12) {
                SourceAppIcon(app: item.sourceApp, symbol: item.symbol, showsPaneSymbol: item.id.hasPrefix("quick:system-settings:")).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    HighlightedText(text: quickTitle(item), query: item.supplement?.query ?? store.query).font(.system(size: item.id == "quick:calculator" ? 25 : 14, weight: .medium)).lineLimit(item.id == "quick:translation" ? 2 : 1)
                    HighlightedText(text: quickSubtitle(item), query: item.supplement?.query ?? store.query).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                    if let match = item.supplement { SearchSupplementLabel(match: match) }
                    if item.id.hasPrefix("quick:currency:") {
                        Link("Rates by ExchangeRate-API", destination: URL(string: "https://www.exchangerate-api.com")!).font(.system(size: 10))
                    }
                }
                Spacer(minLength: 8)
                if let start = item.startDate {
                    Text(L.text((item.endDate ?? start) < Date() ? "已過去" : start <= Date() ? "進行中" : "即將到來"))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if case .note = item.action {
                    let titleOnly = item.noteText?.isEmpty != false
                    Image(systemName: "arrow.up.forward.square")
                        .foregroundStyle(.secondary).font(.caption)
                        .help(L.text(titleOnly ? "目前只有備忘錄標題可拖出" : "拖到文字欄位可插入備忘錄文字，拖到 Finder 可存成文字檔"))
                }
                if selected { Image(systemName: "return").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .onTapGesture(count: 2) { if isCurrent() { store.selection = item.id; store.openSelection() } }
        .onTapGesture { if isCurrent() { store.selection = item.id } }
        .background {
            if let payload = SearchResultDrag(item) { ResultDragRegion(payload: payload, isCurrent: isCurrent) }
        }
        .contextMenu { ResultMenu { store.commands(for: item) } }
    }
    private func quickTitle(_ item: QuickResult) -> String {
        // Personal names, clipboard text and actual translations are content, not UI labels.
        if case .prepareTranslation = item.action { return L.text(item.title) }
        if ["quick:settings", "quick:task-command", "quick:task-created", "quick:web", "quick:check-clock"].contains(item.id) || item.id.hasPrefix("quick:currency:") || item.id.hasPrefix("quick:system-settings:") { return L.text(item.title) }
        return item.title
    }
    private func quickSubtitle(_ item: QuickResult) -> String {
        if item.id.hasPrefix("quick:currency:"), let code = item.id.split(separator: ":").last.map(String.init),
           CurrencyQuery.supportedCodes.contains(code), let name = store.interfaceLanguage.locale.localizedString(forCurrencyCode: code) {
            return name + " · " + L.text(item.subtitle)
        }
        if ["quick:note:", "quick:contact:", "quick:event:", "quick:reminder:", "quick:mail:", "quick:dictionary"].contains(where: { item.id.hasPrefix($0) }) { return item.subtitle }
        return L.text(item.subtitle)
    }
    private var emptyState: some View {
        VStack(spacing: 12) {
            Text(emptyTitle).font(.system(size: 15, weight: .medium))
            if !emptyDescription.isEmpty {
                Text(L.text(emptyDescription)).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if store.catalogRoots.isEmpty && [.all, .names, .videos].contains(store.mode) {
                Button(L.text("選擇搜尋資料夾…")) { store.chooseCatalogFolder() }.buttonStyle(.bordered)
            }
            if [.all, .contents].contains(store.mode) && store.documentIndexRoots.isEmpty {
                Button(L.text("加入文件資料夾…")) { store.chooseFolder() }.buttonStyle(.bordered)
            }
            if !store.query.isEmpty && (store.mode == .clipboard || (store.mode == .calendar && store.sourceHealth[.calendar]?.phase == .ready)) {
                Button(L.text("清除搜尋")) { store.query = ""; focused = true }.buttonStyle(.bordered)
            } else if [.notes, .contacts, .reminders, .mail, .shortcuts].contains(store.mode) {
                SettingsEntryButton(store: store) { Text(L.text("設定資料來源")) }.buttonStyle(.bordered)
            }
        }.padding(24)
    }
    private var emptyTitle: String {
        if store.mode == .clipboard && store.hasClipboardHistory && !store.query.isEmpty { return L.text("找不到符合的項目") }
        if store.mode == .clipboard { return L.text(store.clipboardAccessDenied ? "系統已封鎖剪貼板存取" : "尚無剪貼板記錄") }
        if store.mode == .calendar {
            if store.connecting.contains(.calendar) { return L.text("正在連接行事曆…") }
            if store.sourceHealth[.calendar]?.phase == .failed { return L.text("行事曆讀取失敗") }
            if store.sourceHealth[.calendar]?.phase == .ready && store.query.isEmpty { return L.text("行事曆已連接") }
        }
        if store.query.isEmpty { return L.format("搜尋%@", L.text(store.mode.rawValue)) }
        return L.text(store.searching || store.verifyingDocumentContents ? "正在搜尋…" : "找不到符合的項目")
    }
    private var emptyDescription: String {
        if store.parsedFileQuery.active { return "可移除上方條件，或檢查檔案所在資料夾是否已加入搜尋。" }
        if store.mode == .clipboard && store.hasClipboardHistory && !store.query.isEmpty { return "" }
        if store.mode == .clipboard {
            return store.clipboardAccessDenied ? "請在「隱私權與安全性」的剪貼板設定中允許 Spotlight Han，再複製一段文字。" : "現在複製一段文字，就會顯示在這裡。若 macOS 詢問，請允許貼上。"
        }
        if store.mode == .calendar && store.sourceHealth[.calendar]?.phase == .ready {
            return store.query.isEmpty ? "輸入行程名稱、地點或備註，搜尋前後各一年的行程。" : "已搜尋前後各一年的行程，試試其他關鍵字。"
        }
        if [.notes, .contacts, .calendar, .reminders, .mail, .shortcuts].contains(store.mode) { return store.personalStatus[store.mode] ?? "在設定中啟用，並依系統提示授權。" }
        if store.query.isEmpty { return "輸入關鍵字，繁體與簡體一起比對。" }
        if store.verifyingDocumentContents { return "正在核對文件內文，已確認的結果會先顯示…" }
        if store.otherIndexedResultCount > 0 { return "尚未找到完整字詞命中；其他系統索引結果已收起，可展開查看。" }
        if store.mode == .all && store.fullTextInAll {
            return store.searching ? "正在搜尋 Han 文件索引與已連接資料…" : "已搜尋 Han 收錄的文件與已連接資料；可增加搜尋資料夾。Spotlight 補充可在設定另行啟用；掃描 PDF 尚需 OCR。"
        }
        return store.catalogRoots.isEmpty ? "先選擇搜尋範圍，之後會記住資料夾授權。App、計算與換算仍可使用。" : "請縮短關鍵字，或在設定中加入檔案所在資料夾。"
    }
}

private struct LauncherResultRowContainer<Content: View>: View {
    let selected: Bool
    let immediate: Bool
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content
    @State private var hovered = false
    @Environment(\.launcherMotionEnabled) private var motion
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LauncherTheme.rowRadius, style: .continuous)
        content()
            .padding(.horizontal, LauncherTheme.rowInset).padding(.vertical, 8)
            .background {
                if immediate {
                    shape.fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.09))
                        .overlay(shape.strokeBorder(.primary.opacity(colorScheme == .dark ? 0.12 : 0.07), lineWidth: 0.5))
                }
                shape.fill(Color.primary.opacity(hovered && !selected ? LauncherMotion.hoverOpacity : 0))
                    .animation(motion ? LauncherMotion.hover : nil, value: hovered)
            }
            .contentShape(shape)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onHover { hovered = $0 }
    }
}

private struct SpotlightBodySurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content
            .foregroundStyle(.primary)
            .background {
                ZStack {
                    if !opaque { shape.fill(.regularMaterial) }
                    // A system-appearance frosted veil prevents split dark/light desktops
                    // from crushing text legibility while preserving native backdrop depth.
                    shape.fill(Color(nsColor: .windowBackgroundColor).opacity(opaque ? 1 : dark ? 0.48 : 0.60))
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(dark ? 0.22 : 0.72),
                            Color.white.opacity(dark ? 0.06 : 0.18)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(dark ? 0.42 : 0.16), radius: 18, y: 8)
    }
}

extension View {
    @ViewBuilder func spotlightGlass<S: Shape>(_ shape: S) -> some View {
        modifier(LauncherHeaderMaterial(shape: shape))
    }
    func spotlightBodySurface<S: InsettableShape>(_ shape: S) -> some View {
        modifier(SpotlightBodySurfaceModifier(shape: shape))
    }
}
private struct LauncherHeaderMaterial<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content: Content) -> some View {
        if opaque { content.background(Color(nsColor: .windowBackgroundColor), in: shape) }
        else if #available(macOS 26, *) { content.foregroundStyle(.primary).glassEffect(.regular, in: shape) }
        else { content.background(.ultraThinMaterial, in: shape) }
    }
}

private struct ResultFocusRegion<Content: View>: View {
    let row: ResultCursor.Row
    @ViewBuilder let content: (Bool) -> Content
    var body: some View { content(row.selected) }
}

struct CursorRegion<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

private struct ResultSelectionLayer: ViewModifier {
    let store: SearchStore
    func body(content: Content) -> some View {
        // Holding an arrow moves a local highlight, without re-laying out the
        // shared geometry reader on every key repeat.
        content.launcherSelectionBackground(store.repeatingSelection ? nil : store.selection,
                                            cornerRadius: LauncherTheme.rowRadius)
    }
}
