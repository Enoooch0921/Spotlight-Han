import SwiftUI
import AppKit
import HanSearchCore
import Observation

// Build the first grid and sidebar in separate display updates. Keep the
// ready views when switching categories with an empty search.
@MainActor @Observable
final class AppBrowserMount {
    var appsReady = false
    var sidebarReady = false
}

private struct BrowserSection<Content: View>: View {
    enum Section { case apps, sidebar }
    let section: Section
    let mount: AppBrowserMount
    @ViewBuilder let content: () -> Content

    var body: some View {
        if section == .apps ? mount.appsReady : mount.sidebarReady {
            content()
        } else {
            Color.clear
        }
    }
}

// Give the grid its own layout tree. It has a fixed viewport, and a category
// switch only needs to change its visibility, not rebuild the rows or menus.
struct AppBrowserHost: NSViewRepresentable {
    let store: SearchStore
    let query: String
    let settingsResults: [QuickResult]
    let motionEnabled: Bool
    let usesHabits: Bool
    let gridFocused: Bool
    let active: Bool
    let visible: Bool
    @Environment(\.locale) private var locale

    func makeCoordinator() -> AppBrowserMount { AppBrowserMount() }

    private func browser(_ mount: AppBrowserMount) -> AppBrowserView {
        AppBrowserView(store: store, query: query, settingsResults: settingsResults,
                       motionEnabled: motionEnabled, usesHabits: usesHabits,
                       library: store.appLibrary, gridFocused: gridFocused, locale: locale, mount: mount)
    }

    // A hidden hosting view still participates in NSWindow's layout passes.
    // Keep its scroll and selection state, but detach it after the fade.
    final class Container: NSView {
        let host: NSHostingView<AppBrowserView>

        init(_ content: AppBrowserView) {
            host = NSHostingView(rootView: content)
            super.init(frame: .zero)
            host.sizingOptions = []
            host.autoresizingMask = [.width, .height]
        }

        required init?(coder: NSCoder) { return nil }

        private var preparationLink: CADisplayLink?
        private var needsPreparation = false
        var isPreparing: Bool { preparationLink != nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            schedule()
        }

        func setPresented(_ visible: Bool, active: Bool) {
            let mount = host.rootView.mount
            needsPreparation = active && visible && !mount.sidebarReady
            if visible {
                if mount.appsReady { attach() }
            } else if host.superview != nil {
                host.isHidden = true
                host.removeFromSuperview()
            }
            schedule()
        }

        private func attach() {
            guard host.superview == nil else { return }
            host.frame = bounds
            addSubview(host)
            host.isHidden = false
        }

        private func schedule() {
            guard needsPreparation, window != nil else {
                preparationLink?.invalidate()
                preparationLink = nil
                return
            }
            guard !isPreparing else { return }
            let next = displayLink(target: self, selector: #selector(step(_:)))
            preparationLink = next
            next.add(to: .main, forMode: .common)
        }

        // Use the display driving this view. A cold open needs at most three
        // callbacks: attach the host, populate the grid, then add drop targets.
        // A populated grid is reattached synchronously and never starts a link.
        @objc private func step(_ sender: CADisplayLink) {
            guard sender === preparationLink else { return }
            let mount = host.rootView.mount
            if host.superview == nil {
                attach()
            } else if !mount.appsReady {
                mount.appsReady = true
            } else {
                mount.sidebarReady = true
                needsPreparation = false
                schedule()
            }
        }
    }

    static func dismantleNSView(_ container: Container, coordinator: AppBrowserMount) {
        container.setPresented(false, active: false)
    }

    func makeNSView(context: Context) -> Container {
        Container(browser(context.coordinator))
    }

    func updateNSView(_ container: Container, context: Context) {
        container.setPresented(visible, active: active)
        guard visible else { return }
        let host = container.host
        let previous = host.rootView
        if previous.query != query || previous.settingsResults != settingsResults ||
            previous.motionEnabled != motionEnabled || previous.usesHabits != usesHabits ||
            previous.gridFocused != gridFocused || previous.locale != locale {
            host.rootView = browser(context.coordinator)
        }
    }
}

struct AppBrowserView: View {
    // A mode change alone must not invalidate every visible tile. The parent
    // passes just the search inputs, while the library owns its own updates.
    let store: SearchStore
    let query: String
    let settingsResults: [QuickResult]
    let motionEnabled: Bool
    let usesHabits: Bool
    @ObservedObject var library: AppLibraryStore
    let gridFocused: Bool
    let locale: Locale
    let mount: AppBrowserMount
    @State private var draftSymbol = "folder"
    @State private var expandedSuggestions = Set<String>()
    @State private var selectedSuggestions = Set([ApplicationSuggestion.waves, .izotope, .production, .office].map(\.rawValue))
    @State private var draftName = ""
    @State private var editingID: String?
    @State private var dropTargetID: String?
    @State private var draggedCategory: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var reflow: Animation? { motionEnabled && !reduceMotion ? LauncherMotion.landing : nil }
    private func shift(_ id: String) -> CGFloat {
        guard let draggedCategory, let dropTargetID else { return 0 }
        let order = library.orderedCategoryIDs
        guard let from = order.firstIndex(of: draggedCategory),
              let to = order.firstIndex(of: dropTargetID), let row = order.firstIndex(of: id) else { return 0 }
        if from < row && row <= to { return -7 }
        if from > row && row >= to { return 7 }
        return 0
    }
    private func reorder(_ id: String, by offset: Int) {
        let order = library.orderedCategoryIDs
        guard let i = order.firstIndex(of: id), order.indices.contains(i + offset) else { return }
        withAnimation(reflow) { _ = library.drop(["han-category:" + id], to: order[i + offset]) }
    }
    @FocusState private var nameFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { store.chooseCategory(.all); store.focusToken = UUID() } label: {
                    Image(systemName: "arrow.left").frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(LauncherButtonStyle()).help(L.text("返回搜尋"))
                Text(L.text("應用程式")).font(.headline)
                Spacer()
                AppLayoutPicker(list: $library.listView).frame(width: 76)
                Button { library.refresh(force: true) } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(LauncherButtonStyle()).disabled(library.loading).help(L.text("更新 App 清單"))
            }.padding(.horizontal, 18).padding(.vertical, 8)
            Divider().padding(.horizontal, 18)
            HStack(spacing: 0) {
                BrowserSection(section: .sidebar, mount: mount) { sidebar }.frame(width: 176)
                Divider().padding(.vertical, 12)
                BrowserSection(section: .apps, mount: mount) { browser }
            }
            Divider().padding(.horizontal, 18)
            HStack(spacing: 8) {
                if library.loading { ProgressView().controlSize(.mini) }
                Text(library.error.isEmpty ? (library.feedback.isEmpty ? L.text("拖動 App 到左側分類；分類可拖動排序，自訂分類可右鍵編輯。") : L.text(library.feedback)) : L.text(library.error))
                    .font(.system(size: 11)).foregroundStyle(library.error.isEmpty ? Color.secondary : .red).lineLimit(2)
                Spacer(minLength: 0)
            }.padding(.horizontal, 18).padding(.vertical, 10)
        }
        .environment(\.locale, locale)
        .environment(\.launcherMotionEnabled, motionEnabled)
        .onAppear { library.refresh() }
        .onDisappear {
            if library.isEditingCategory { library.isEditingCategory = false }
            if library.isPreviewingSuggestions { library.isPreviewingSuggestions = false }
        }
        .onChange(of: library.selectedCustomGroupID) { _, _ in library.selectFirst(query: query) }
        .onChange(of: library.isEditingCategory) { _, editing in if !editing { nameFocused = false } }
        .onChange(of: library.group) { _, _ in library.selectFirst(query: query) }
        .onChange(of: query) { _, _ in library.isPreviewingSuggestions = false; library.selectFirst(query: query) }
    }
    private var sidebar: some View {
        let order = library.orderedCategoryIDs
        let counts = library.counts(query: query)
        return ScrollView {
            VStack(spacing: 3) {
                Button { beginEditing(nil) } label: {
                    Label(L.text("新增分類"), systemImage: "folder.badge.plus").font(.system(size: 11.5, weight: library.isEditingCategory ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                        .background(library.isEditingCategory ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }.buttonStyle(LauncherButtonStyle())
                Button { library.isPreviewingSuggestions.toggle(); library.isEditingCategory = false } label: {
                    Label(L.text("建議分類"), systemImage: "sparkles").font(.system(size: 11.5, weight: library.isPreviewingSuggestions ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                        .background(library.isPreviewingSuggestions ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }.buttonStyle(LauncherButtonStyle())
                Divider().padding(.vertical, 5)
                ForEach(order, id: \.self) { id in
                    if let group = library.customGroups.first(where: { $0.id == id }) {
                        sidebarRow(id: group.id, title: group.name, symbol: group.symbol, count: counts[group.id, default: 0], selected: !library.isPreviewingSuggestions && library.selectedCustomGroupID == group.id) {
                            library.isPreviewingSuggestions = false
                            library.selectCustom(group.id)
                        }.contextMenu {
                            Button(L.text("編輯分類名稱與圖示")) { beginEditing(group) }
                            Button(L.text("刪除分類")) { library.deleteCategory(group.id) }
                            reorderButtons(id, order: order)
                        }
                    } else if let group = ApplicationGroup(rawValue: id) {
                        sidebarRow(id: group.rawValue, title: L.text(group.title), symbol: group.symbol, count: counts[group.rawValue, default: 0], selected: !library.isPreviewingSuggestions && library.selectedCustomGroupID == nil && library.group == group) {
                            library.isPreviewingSuggestions = false
                            library.select(group)
                        }.contextMenu { reorderButtons(id, order: order) }
                    }
                }
            }
            .animation(reflow, value: order)
            .launcherSelectionBackground(library.isPreviewingSuggestions ? nil : (library.selectedCustomGroupID ?? library.group.rawValue), cornerRadius: 8)
            .padding(10)
        }
    }
    @ViewBuilder private func reorderButtons(_ id: String, order: [String]) -> some View {
        Button(L.text("上移分類")) { reorder(id, by: -1) }.disabled(order.first == id)
        Button(L.text("下移分類")) { reorder(id, by: 1) }.disabled(order.last == id)
    }
    private func sidebarRow(id: String, title: String, symbol: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        AppLibraryCategoryRow(id: id, title: title, symbol: symbol, count: count, selected: selected,
                              targeted: dropTargetID == id, shift: shift(id), action: action,
                              dragging: { active in draggedCategory = active ? id : nil },
                              acceptsDrop: { library.acceptsDrop($0, to: id) }, drop: { values in
                                  withAnimation(reflow) {
                                      library.drop(values, to: id)
                                  }
                              },
                              targetChanged: { active in
                                  if active { dropTargetID = id } else if dropTargetID == id { dropTargetID = nil }
                              })
            .accessibilityAction(named: Text(L.text("上移分類"))) { reorder(id, by: -1) }
            .accessibilityAction(named: Text(L.text("下移分類"))) { reorder(id, by: 1) }

    }

    private func beginEditing(_ group: UserApplicationGroup?) {
        library.isPreviewingSuggestions = false; draftSymbol = group?.symbol ?? "folder"
        editingID = group?.id; draftName = group?.name ?? ""; library.clearCategoryError()
        library.isEditingCategory = true
        DispatchQueue.main.async { nameFocused = true }
    }
    private func saveCategory() {
        let saved = editingID.map { library.renameCategory($0, name: draftName, symbol: draftSymbol) } ?? (library.createCategory(draftName, symbol: draftSymbol) != nil)
        if saved { library.isEditingCategory = false; library.selectFirst(query: query) }
    }
    private var categoryEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L.text(editingID == nil ? "新增分類" : "重新命名分類")).font(.callout.weight(.medium))
            HStack {
                TextField(L.text("分類名稱"), text: $draftName).textFieldStyle(.roundedBorder).focused($nameFocused).onSubmit { saveCategory() }
                Button(L.text("儲存")) { saveCategory() }
                Button(L.text("取消")) { library.isEditingCategory = false }
            }
            HStack {
                Text(L.text("分類圖示")).font(.caption)
                Picker(L.text("分類圖示"), selection: $draftSymbol) {
                    ForEach(UserApplicationGroup.icons, id: \.self) { symbol in Image(systemName: symbol).tag(symbol) }
                }.labelsHidden().frame(width: 90)
                Image(systemName: draftSymbol).foregroundStyle(.secondary)
                Spacer()
            }
            if !library.categoryError.isEmpty { Text(L.text(library.categoryError)).font(.caption).foregroundStyle(.red) }
        }.padding(12).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 14)
    }
    private var suggestionsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L.text("依已安裝 App 建議分類")).font(.headline)
                Spacer()
                Button(L.text("返回 App")) { library.isPreviewingSuggestions = false }
            }
            Text(L.text("勾選分類，展開可查看全部 App。建立時會保留原本手動分類。" )).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ApplicationSuggestion.allCases.filter { !library.suggestedApps($0).isEmpty }) { suggestion in
                        let apps = library.suggestedApps(suggestion)
                        HStack(alignment: .top, spacing: 10) {
                            Toggle(L.text(suggestion.title), isOn: Binding(get: { selectedSuggestions.contains(suggestion.rawValue) }, set: { if $0 { selectedSuggestions.insert(suggestion.rawValue) } else { selectedSuggestions.remove(suggestion.rawValue) } }))
                                .labelsHidden().toggleStyle(.checkbox).padding(.top, 3)
                            DisclosureGroup(isExpanded: Binding(get: { expandedSuggestions.contains(suggestion.rawValue) }, set: { if $0 { expandedSuggestions.insert(suggestion.rawValue) } else { expandedSuggestions.remove(suggestion.rawValue) } })) {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(apps) { app in
                                        HStack(spacing: 8) {
                                            WorkspaceIcon(path: app.id, isApp: true).frame(width: 22, height: 22)
                                            Text(app.name).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10).padding(.top, 8)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack { Label(L.text(suggestion.title), systemImage: suggestion.symbol).font(.system(size: 14, weight: .medium)); Spacer(); Text(String(apps.count)).font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                                    if !expandedSuggestions.contains(suggestion.rawValue) {
                                        Text(apps.prefix(4).map(\.name).joined(separator: "、")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }.contentShape(Rectangle())
                            }
                        }.padding(12).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                    }
                }.padding(.trailing, 4)
            }.frame(maxHeight: .infinity)
            Text(L.text("音訊外掛本體不屬於可啟動的 App；此處整理獨立程式與管理工具。" )).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(L.text("建立所選分類")) {
                library.applySuggestions(ApplicationSuggestion.allCases.filter { selectedSuggestions.contains($0.rawValue) })
                library.isPreviewingSuggestions = false
            }.buttonStyle(.borderedProminent).disabled(selectedSuggestions.isEmpty)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private var browser: some View {
        let apps = library.items(query: query)
        return VStack(alignment: .leading, spacing: 10) {
            if !library.isPreviewingSuggestions {
            HStack {
                Text(library.selectedTitle).font(.system(size: 12, weight: .semibold))
                Text(String(apps.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Text(L.text(library.selectedCustomGroupID == nil && library.group == .recent ? "依開啟時間排列" : !query.isEmpty ? usesHabits ? "依相關性與開啟習慣排列" : "依相關性排列" : "依名稱排列")).font(.system(size: 10)).foregroundStyle(.secondary)
            }.padding(.horizontal, 16).padding(.top, 14)
            }
            if library.isEditingCategory { categoryEditor }
            if library.isPreviewingSuggestions { suggestionsPanel } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !settingsResults.isEmpty {
                            Text(L.text("系統設定")).font(.caption).foregroundStyle(.secondary)
                            ForEach(Array(settingsResults.enumerated()), id: \.element.id) { index, item in
                                let isReturnTarget = !gridFocused && index == 0
                                Button { store.selection = item.id; store.openSelection() } label: {
                                    HStack {
                                        SourceAppIcon(app: item.sourceApp, symbol: item.symbol, size: 24, showsPaneSymbol: item.id.hasPrefix("quick:system-settings:"))
                                        Text(L.text(item.title)).font(.callout)
                                        Spacer()
                                        Image(systemName: isReturnTarget ? "return" : "arrow.up.forward").font(.caption).foregroundStyle(.secondary)
                                    }.padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                                        .background(isReturnTarget ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }.buttonStyle(LauncherButtonStyle())
                            }
                        }
                        if library.loading && apps.isEmpty {
                            ProgressView(L.text("正在讀取 App 清單…")).frame(maxWidth: .infinity, minHeight: 170)
                        } else if apps.isEmpty && settingsResults.isEmpty {
                            VStack(spacing: 12) {
                                Text(L.text(library.selectedCustomGroupID != nil ? "把 App 拖到左側此分類，即可加入" : library.group == .pinned ? "右鍵 App 即可釘選常用項目" : library.group == .recent ? "從 Han 開啟 App 後會出現在這裡" : "沒有符合的 App"))
                                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                if library.selectedCustomGroupID != nil || library.group != .all { Button(L.text("查看全部 App")) { library.select(.all) } }
                                if !query.isEmpty { Button(L.text("清除搜尋，瀏覽全部")) { library.select(.all); store.query = "" } }
                            }.frame(maxWidth: .infinity, minHeight: 170)
                        } else if library.listView {
                            LazyVStack(spacing: 2) {
                                ForEach(apps) { app in tile(app, list: true) }
                            }.transition(layoutTransition)
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 5), alignment: .center, spacing: 10) {
                                ForEach(apps) { app in tile(app, list: false) }
                            }.transition(layoutTransition)
                        }
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                        .animation(motionEnabled ? LauncherMotion.results : nil, value: library.selectedTitle)
                }.focusable(false)
                    .onChange(of: apps.map(\.id), initial: true) { _, ids in
                        if !ids.contains(library.selection ?? ""), library.selection != ids.first { library.selection = ids.first }
                    }
                    .onChange(of: library.listView) { _, _ in
                        if let id = library.selection { proxy.scrollTo(id, anchor: .center) }
                    }
                    .background {
                        CursorRegion {
                            Color.clear.onChange(of: library.selection) { _, id in
                                guard gridFocused, let id else { return }
                                proxy.scrollTo(id)
                            }
                        }
                    }
            }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    // Fade the incoming layout without animating the scroll offset or keeping
    // a second grid of off-screen buttons alive for the outgoing transition.
    private var layoutTransition: AnyTransition {
        guard motionEnabled else { return .identity }
        return .asymmetric(insertion: .opacity.animation(LauncherMotion.results), removal: .identity)
    }
    private func tile(_ app: InstalledApplication, list: Bool) -> some View {
        AppLibraryTile(store: store, app: app, pinned: library.isPinned(app), row: library.cursor.row(app.id),
                       gridFocused: gridFocused, showReturn: settingsResults.isEmpty, list: list, query: query,
                       supplement: library.supplement(for: app, query: query))
        .equatable()
        .contextMenu { AppTileMenu(app: app, store: store, library: library) }
    }
}

// SwiftUI evaluates the contextMenu builder as it creates tiles. Defer commands
// and category options until the user actually requests the menu.
private struct AppTileMenu: View {
    let app: InstalledApplication
    let store: SearchStore
    let library: AppLibraryStore

    var body: some View {
        ResultMenu { store.commands(for: app.searchItem) }
        Menu(L.text("更改分類")) {
            ForEach(ApplicationGroup.assignable) { group in
                Button { library.setCategory(app, group: group) } label: {
                    if library.categoryID(app) == group.rawValue { Label(L.text(group.title), systemImage: "checkmark") }
                    else { Text(L.text(group.title)) }
                }
            }
            if !library.customGroups.isEmpty { Divider() }
            ForEach(library.customGroups) { group in
                Button { library.setCategory(app, id: group.id) } label: {
                    if library.categoryID(app) == group.id { Label(group.name, systemImage: "checkmark") }
                    else { Text(group.name) }
                }
            }
            Divider()
            Button(L.text("使用 App 原始分類")) { library.setCategory(app, group: nil) }
        }
        Button(L.text("在 Finder 顯示")) { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
    }
}

/// Local press state avoids recomputing every category count and App search
/// when the pointer goes down or up on just one row.
private struct AppLibraryCategoryRow: View {
    let id: String
    let title: String
    let symbol: String
    let count: Int
    let selected: Bool
    let targeted: Bool
    let shift: CGFloat
    let action: () -> Void
    let dragging: (Bool) -> Void
    @Environment(\.launcherMotionEnabled) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let acceptsDrop: ([String]) -> Bool
    let drop: ([String]) -> Bool
    let targetChanged: (Bool) -> Void
    @State private var pressed = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 17)
                Text(title).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                Text(String(count)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }.font(.system(size: 11, weight: selected ? .medium : .regular))
                .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                .background(targeted ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .offset(y: reduceMotion ? 0 : shift)
                .animation(motion && !reduceMotion ? LauncherMotion.landing : nil, value: shift)
                .animation(motion ? LauncherMotion.hover : nil, value: targeted)
        }.buttonStyle(LauncherButtonStyle(externalPressed: pressed)).help(title)
            .launcherSelectionAnchor(id)
            .overlay {
                AppLibraryDragSource(payload: "han-category:" + id,
                                     symbol: symbol,
                                     click: action, acceptsDrop: acceptsDrop, drop: drop, targeted: targetChanged,
                                     pressChanged: { pressed = $0 }, dragging: dragging, iconPlacement: .category).accessibilityHidden(true)
            }
    }
}

private struct AppLibraryTile: View, Equatable {
    // A library update, focus change or selection move should not rebuild
    // every visible button. Keep actions tied to the same store and item.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.row === rhs.row && lhs.gridFocused == rhs.gridFocused && lhs.showReturn == rhs.showReturn &&
        lhs.list == rhs.list && lhs.pinned == rhs.pinned && lhs.query == rhs.query &&
        lhs.supplement == rhs.supplement && lhs.app == rhs.app
    }
    let store: SearchStore
    let app: InstalledApplication
    let pinned: Bool
    let row: ResultCursor.Row
    let gridFocused: Bool
    let showReturn: Bool
    let list: Bool
    let query: String
    let supplement: SearchSupplement?
    private func open() {
        store.appLibrary.selection = app.id
        if store.appLibrary.open(app, query: query) { store.hideLauncher?() }
    }
    @State private var hovered = false
    @Environment(\.launcherMotionEnabled) private var motion
    @State private var pointerPressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let selected = gridFocused && row.selected
        let returnTarget = !gridFocused && showReturn && row.selected
        let fill: Color = selected
            ? Color.accentColor.opacity(0.20)
            : returnTarget ? Color.primary.opacity(0.10)
            : hovered ? Color.primary.opacity(0.06) : .clear
        Group {
            if query.isEmpty {
                // The drag target already owns pointer tracking. In the plain
                // browser it can also draw the icon and title in the same view.
                dragTarget(tile: .init(name: app.name, path: app.id, pinned: pinned, showsReturn: selected || returnTarget))
                    .frame(maxWidth: .infinity).frame(height: list ? 44 : 98)
                    .scaleEffect(pointerPressed && motion && !reduceMotion ? 0.97 : 1)
                    .opacity(pointerPressed ? 0.8 : 1)
                    .animation(LauncherMotion.feedback(enabled: motion, pressed: pointerPressed), value: pointerPressed)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open() }
            } else {
                Button(action: open) {
                    searchLabel(showsReturn: selected || returnTarget).contentShape(Rectangle())
                }.buttonStyle(LauncherButtonStyle(externalPressed: pointerPressed))
                    .overlay { dragTarget(tile: nil).accessibilityHidden(true) }
            }
        }
        .background(fill, in: shape)
        .animation(motion ? LauncherMotion.hover : nil, value: hovered)
        .animation(motion ? LauncherMotion.results : nil, value: pinned)
        .overlay {
            if selected || returnTarget {
                shape.strokeBorder(selected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.14), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
        }
        .focusable(false).onHover { hovered = $0 }
        .accessibilityAddTraits(selected || returnTarget ? .isSelected : [])
        .help(app.name + "\n" + app.id).accessibilityLabel(app.name)
    }
    private func dragTarget(tile: AppLibraryDragSource.Tile?) -> some View {
        AppLibraryDragSource(payload: "han-app:" + app.id, symbol: nil, click: open,
                             pressChanged: { pointerPressed = $0 }, iconPlacement: list ? .list : .grid, tile: tile)
    }
    @ViewBuilder private func searchLabel(showsReturn: Bool) -> some View {
        if list {
            HStack(spacing: 12) {
                icon.frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    HighlightedText(text: app.name, query: supplement?.query ?? query).font(.system(size: 13)).lineLimit(1)
                    if let match = supplement { SearchSupplementLabel(match: match) }
                }
                Spacer()
                if pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
                if showsReturn { Image(systemName: "return").font(.caption).foregroundStyle(.secondary) }
            }.padding(.horizontal, 10).frame(height: 44)
        } else {
            VStack(spacing: 7) {
                icon.frame(width: 44, height: 44)
                    .overlay(alignment: .bottomTrailing) { if pinned { Image(systemName: "pin.circle.fill").font(.system(size: 14)).symbolRenderingMode(.palette).foregroundStyle(Color.secondary, Color(nsColor: .windowBackgroundColor)) } }
                HighlightedText(text: app.name, query: supplement?.query ?? query).font(.system(size: 11)).multilineTextAlignment(.center).lineLimit(2).frame(height: 29, alignment: .top)
                if let match = supplement { SearchSupplementLabel(match: match) }
            }.padding(.horizontal, 4).padding(.vertical, 9).frame(maxWidth: .infinity)
        }
    }
    private var icon: some View { WorkspaceIcon(path: app.id, isApp: true) }
}

/// A fixed pair of native segments for the first layout of the Apps toolbar.
private struct AppLayoutPicker: NSViewRepresentable {
    @Binding var list: Bool

    @MainActor final class Coordinator: NSObject {
        var list: Binding<Bool>
        init(_ list: Binding<Bool>) { self.list = list }

        @objc func selectLayout(_ control: NSSegmentedControl) {
            let index = control.selectedSegment
            guard index == 0 || index == 1 else { return }
            if list.wrappedValue != (index == 1) { list.wrappedValue = index == 1 }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($list) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.controlSize = .small
        control.segmentCount = 2
        control.segmentDistribution = .fillEqually
        control.trackingMode = .selectOne
        control.setAccessibilityLabel(L.text("顯示方式"))
        for (index, spec) in [("square.grid.2x2", "圖示"), ("list.bullet", "列表")].enumerated() {
            let title = L.text(spec.1)
            control.setImage(NSImage(systemSymbolName: spec.0, accessibilityDescription: title), forSegment: index)
            control.setToolTip(title, forSegment: index)
        }
        control.target = context.coordinator
        control.action = #selector(Coordinator.selectLayout(_:))
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.list = $list
        let index = list ? 1 : 0
        if control.selectedSegment != index { control.selectedSegment = index }
    }
}
