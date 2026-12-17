import SwiftUI
import HanSearchCore

struct SourceSettingsView: View {
    @ObservedObject var store: SearchStore
    private let sources: [SearchMode] = [.notes, .contacts, .calendar, .reminders, .mail, .shortcuts, .alarms]
    var body: some View {
        Form {
            Section {
                ForEach(sources, id: \.self) { source in
                    HStack(spacing: 12) {
                        SourceAppIcon(app: SystemSourceApp(source), symbol: "app", size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L.text(source.rawValue)).fontWeight(.medium)
                            TimelineView(.periodic(from: Date(), by: 30)) { context in
                                SourceHealthView(health: store.sourceHealth[source], now: context.date, compact: true)
                            }
                        }
                        Spacer()
                        SourceRowAction(store: store, source: source)
                    }
                    .padding(.vertical, 2)
                    .help(L.text(store.personalStatus[source] ?? Self.scope(source)))
                }
            }
            Section {
                Toggle(L.text("背景自動更新已連接來源"), isOn: $store.autoRefreshEnabled)
                    .onChange(of: store.autoRefreshEnabled) { _, enabled in if enabled { store.refreshAuthorizedSources() } }
                LabeledContent(L.text(store.setupStatus.isEmpty ? "所有來源" : store.setupStatus)) {
                    HStack(spacing: 8) {
                        if store.setupRunning || !store.connecting.isEmpty {
                            ProgressView().controlSize(.small)
                            Button(L.text("停止連接")) { store.cancelConnections() }
                        } else {
                            PendingSourceConnectionsButton(store: store)
                            Menu {
                                Button(L.text("一次設定所有資料來源")) { store.setupAllSources() }
                                Button(L.text("全部重新讀取")) { store.refreshAllConnectedSources() }.disabled(store.refreshableSources.isEmpty)
                            } label: { Text(L.text("更多選項")) }
                                .fixedSize()
                                .disabled(store.authorizationInFlight || store.actionInFlight)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .hanFormAnimation(store.motionEnabled, value: store.connecting)
    }
    static func scope(_ mode: SearchMode) -> String {
        switch mode {
        case .notes: return "標題與純文字內文，最多 2,000 則；不讀取受密碼保護的備忘錄"
        case .contacts: return "你允許取用的聯絡人姓名、電話與電子郵件"
        case .calendar: return "前後各一年行程，最多 10,000 筆；包含標題、地點與備註"
        case .reminders: return "未完成提醒事項，最多 10,000 筆；亦可依輸入指令新增"
        case .alarms: return "Apple 系統時鐘橋接捷徑；首次加入一次，之後輸入指令即可"
        case .mail: return "系統 Mail 收件匣前 200 封，內文每封前 16,000 字；不是所有信箱"
        case .shortcuts: return "列出捷徑；執行選取的捷徑前會請你確認"
        default: return ""
        }
    }
}

/// One trailing control per row, in a fixed-width column so every row lines up:
/// a spinner while connecting, a single button when something is needed,
/// otherwise a quiet "…" menu for re-reading or removing.
private struct SourceRowAction: View {
    @ObservedObject var store: SearchStore
    let source: SearchMode
    private var needsConnect: Bool {
        guard let health = store.sourceHealth[source] else { return true }
        return health.phase == .needsPermission && !health.hasSnapshot
    }
    var body: some View {
        Group {
            if store.connecting.contains(source) {
                ProgressView().controlSize(.small)
            } else if store.shouldOfferSourcePrivacy(source) {
                Button(L.text("開啟隱私權設定")) { store.openSourcePrivacy(source) }
            } else if needsConnect {
                Button(L.text(source == .alarms ? "檢查連接" : "連接")) { store.refreshSource(source) }
                    .disabled(store.sourceActionDisabled(source))
            } else {
                Menu {
                    Button(L.text(source == .alarms ? "檢查連接" : "重新讀取")) { store.refreshSource(source) }
                        .disabled(store.sourceActionDisabled(source))
                    if store.personalStatus[source] != nil {
                        Divider()
                        Button(L.text("移除"), role: .destructive) { store.disconnect(source) }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L.text("只在本機搜尋已授權資料；移除來源不會刪除原始內容。"))
            }
        }
        .frame(width: 140, alignment: .trailing)
        .animation(store.motionEnabled ? HanControlMotion.content : nil, value: store.connecting.contains(source))
    }
}
