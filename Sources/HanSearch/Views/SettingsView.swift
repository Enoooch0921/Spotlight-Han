import SwiftUI

/// Laid out like macOS System Settings: tinted icon tiles in the sidebar,
/// the page name in the window toolbar, and a content column of a readable width.
struct SettingsView: View {
    @ObservedObject var store: SearchStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: SettingsPage? = .general
    @Environment(\.openWindow) private var openWindow
    private var current: SettingsPage { page ?? .general }

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: $page) { item in
                Label { Text(L.text(item.title)) } icon: { SettingsIconTile(page: item) }
                    .padding(.vertical, 2)
                    .tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 240)
            .toolbar(removing: .sidebarToggle)
            .safeAreaInset(edge: .bottom) {
                Button { openWindow(id: "usage-guide") } label: {
                    Label(L.text("使用說明…"), systemImage: "questionmark.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.hanQuiet)
                .padding(.horizontal, 10).padding(.bottom, 12)
            }
        } detail: {
            Group {
                switch current {
                case .general: GeneralSettingsView(store: store)
                case .search: SearchPreferencesView(store: store)
                case .files: FileSearchSettingsView(store: store)
                case .sources: SourceSettingsView(store: store)
                case .tools: UtilitySettingsView(store: store)
                case .about: AboutSettingsView(store: store)
                }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(page)
            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 8).combined(with: .opacity), removal: .opacity))
            .animation(store.motionEnabled ? (reduceMotion ? LauncherMotion.results : HanControlMotion.page) : nil, value: page)
            .navigationTitle(L.text(current.title))
        }
        .environment(\.launcherMotionEnabled, store.motionEnabled)
        .environment(\.locale, store.interfaceLanguage.locale)
        .id(store.interfaceLanguage.rawValue)
        .onChange(of: page) { _, value in store.settingsPage = value ?? .general }
        .onChange(of: store.settingsPage) { _, value in page = value }
        .onAppear { page = store.settingsPage }
        .background(AuxiliaryWindowLifecycle { visible in
            store.settingsPresented = visible
            store.settingsVisibilityChanged?(visible || store.helpPresented || store.onboardingPresented)
            if visible { store.reconcileSourcePermissions() }
        })
    }
}

/// System Settings style icon: white glyph on a tinted rounded square.
struct SettingsIconTile: View {
    let page: SettingsPage
    var size: CGFloat = 22
    var body: some View {
        Image(systemName: page.filledSymbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(page.tint.gradient)
            )
            .overlay(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
    }
}

extension SettingsPage {
    var tint: Color {
        switch self {
        case .general: return .gray
        case .search: return .blue
        case .files: return Color(red: 0.20, green: 0.62, blue: 0.95)
        case .sources: return .orange
        case .tools: return .green
        case .about: return .indigo
        }
    }
    var filledSymbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .search: return "magnifyingglass"
        case .files: return "folder.fill"
        case .sources: return "square.stack.3d.up.fill"
        case .tools: return "character.bubble.fill"
        case .about: return "info"
        }
    }
}
