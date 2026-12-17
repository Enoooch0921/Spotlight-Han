import SwiftUI
import HanSearchCore

struct OnboardingSourcesPage: View {
    @ObservedObject var store: SearchStore
    let settings: (SettingsPage) -> Void
    @Environment(\.launcherMotionEnabled) private var motion
    private let sources: [SearchMode] = [.notes, .contacts, .calendar, .reminders]

    private var remaining: [SearchMode] {
        SearchStore.personalPermissionSources.filter {
            sources.contains($0) && store.sourceHealth[$0]?.hasSnapshot != true && !store.shouldOfferSourcePrivacy($0) && !store.connecting.contains($0)
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(sources, id: \.self) { source in
                    OnboardingSourceTile(store: store, source: source)
                }
                clipboardTile
                Button { settings(.sources) } label: {
                    tileBody(icon: AnyView(Image(systemName: "ellipsis.circle").font(.system(size: 24)).foregroundStyle(.secondary)),
                             title: L.text("更多來源"), status: AnyView(Text(L.text("Mail、捷徑、時鐘")).font(.caption).foregroundStyle(.secondary)))
                }
                .buttonStyle(HanTileButtonStyle())
            }
            if remaining.count > 1 {
                Button { store.connectSources(remaining) } label: {
                    Label(L.text("全部連接"), systemImage: "link")
                }
                .buttonStyle(.hanSecondary).controlSize(.large)
                .disabled(store.authorizationInFlight || store.setupRunning || store.actionInFlight)
                .help(remaining.map { L.text($0.rawValue) }.joined(separator: "、"))
                .transition(.opacity)
            }
            OnboardingHint(text: "資料只在本機搜尋，不會上傳或修改。")
        }
        .animation(motion ? HanControlMotion.content : nil, value: remaining.count)
    }

    private var clipboardTile: some View {
        Button {
            if store.clipboardAccessDenied { store.openSourcePrivacy(.clipboard) } else { store.clipboardEnabled.toggle() }
        } label: {
            tileBody(icon: AnyView(Image(systemName: "doc.on.clipboard").font(.system(size: 24)).foregroundStyle(Color.accentColor)),
                     title: L.text("剪貼板"),
                     status: AnyView(OnboardingTileStatus(done: store.clipboardEnabled,
                                                          text: store.clipboardAccessDenied ? "需要授權" : (store.clipboardEnabled ? "本次啟用" : "未啟用"))))
        }
        .buttonStyle(HanTileButtonStyle(selected: store.clipboardEnabled))
        .help(L.text("只記錄啟用後新複製的文字，最多 50 筆，僅存於本機記憶體。關閉或結束 App 就會清空。未標記的敏感文字也可能被記錄。"))
    }
}

private func tileBody(icon: AnyView, title: String, status: AnyView) -> some View {
    VStack(alignment: .leading, spacing: 10) {
        icon.frame(height: 28)
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline).foregroundStyle(.primary)
            status
        }
    }
    .frame(maxWidth: .infinity, minHeight: 70, alignment: .topLeading)
    .padding(.horizontal, 14).padding(.vertical, 12)
}

private struct OnboardingTileStatus: View {
    let done: Bool
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).transition(.scale.combined(with: .opacity)) }
            Text(L.text(text)).foregroundStyle(done ? .primary : .secondary)
        }.font(.caption.weight(.medium))
    }
}

private struct OnboardingSourceTile: View {
    @ObservedObject var store: SearchStore
    let source: SearchMode
    private var connected: Bool { store.sourceHealth[source]?.hasSnapshot == true }
    private var statusText: String {
        if store.connecting.contains(source) { return "正在連接…" }
        if store.shouldOfferSourcePrivacy(source) { return "需要授權" }
        if connected { return "已連接" }
        return "點一下連接"
    }
    var body: some View {
        Button { store.performSourceAction(source) } label: {
            tileBody(icon: AnyView(
                        HStack {
                            SourceAppIcon(app: SystemSourceApp(source), symbol: "app", size: 30)
                            Spacer()
                            if store.connecting.contains(source) { ProgressView().controlSize(.small) }
                        }),
                     title: L.text(source.rawValue),
                     status: AnyView(OnboardingTileStatus(done: connected && !store.connecting.contains(source), text: statusText)))
        }
        .buttonStyle(HanTileButtonStyle(selected: connected))
        .disabled(store.sourceActionDisabled(source) && !store.connecting.contains(source))
        .allowsHitTesting(!store.connecting.contains(source))
        .help(L.text(SourceSettingsView.scope(source)))
    }
}
