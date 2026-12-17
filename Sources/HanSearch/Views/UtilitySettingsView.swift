import SwiftUI
import HanSearchCore

struct UtilitySettingsView: View {
    @ObservedObject var store: SearchStore
    @State private var editingCurrencies = false
    var body: some View {
        Form {
            Section(L.text("翻譯")) {
                Toggle(L.text("顯示查詢翻譯"), isOn: $store.translationEnabled)
                if #available(macOS 15.0, *) { TranslationLanguageSettingsView(store: store) }
            }
            Section(L.text("換算")) {
                LabeledContent(L.text("預設換算貨幣")) {
                    HStack(spacing: 8) {
                        Text(CurrencyQuery.supportedCodes.filter { store.currencyTargets.contains($0) }.joined(separator: "、"))
                            .foregroundStyle(.secondary).lineLimit(1)
                        Button(L.text("編輯…")) { editingCurrencies = true }
                            .popover(isPresented: $editingCurrencies, arrowEdge: .bottom) { CurrencyTargetPicker(store: store) }
                    }
                }
                Picker(L.text("未寫明溫標時"), selection: $store.temperaturePreference) {
                    ForEach(TemperaturePreference.allCases, id: \.rawValue) { preference in Text(L.text(preference.title)).tag(preference) }
                }
                .help(L.format("目前按 %@ 解讀「37度」；明寫攝氏或華氏時，以輸入為準。", store.temperaturePreference.resolved().symbol))
            }
            Section(L.text("行程與鬧鐘")) {
                EventCalendarPicker(store: store, selection: $store.defaultEventCalendarID, label: "Han 預設行事曆")
                    .help(L.text("新行程會先選這個行事曆；確認預覽時仍可更改。此設定只影響 Han。"))
                LabeledContent(L.text("系統時鐘")) {
                    HStack(spacing: 8) {
                        SourceHealthView(health: store.sourceHealth[.alarms], compact: true)
                        if store.sourceHealth[.alarms]?.hasSnapshot != true {
                            Button(L.text("連接系統時鐘")) { store.beginClockSetup() }
                        }
                        Menu {
                            Button(L.text("檢查連接")) { store.connect(.alarms) }
                            Button(L.text("開啟時鐘")) { SystemClockService.openClock() }
                        } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help(L.text("更多選項"))
                    }
                }
            }
            Section(L.text("剪貼板")) {
                Toggle(L.text("僅在本次執行時記錄剪貼板文字"), isOn: $store.clipboardEnabled)
                    .help(L.text("預設關閉。啟用後只在記憶體保留最近 50 筆、每筆最多 2,000 字；略過標示為隱藏／暫存的內容及常見密碼管理器。其他 App 未標示的敏感文字仍可能被記錄。"))
                if store.clipboardAccessDenied {
                    HStack {
                        Label(L.text("系統已封鎖剪貼板存取"), systemImage: "lock.fill").foregroundStyle(.orange)
                        Spacer()
                        Button(L.text("開啟隱私權設定")) { store.openSourcePrivacy(.clipboard) }
                    }
                }
                if store.clipboardEnabled {
                    LabeledContent(L.text("記錄")) {
                        Button(L.text("清除記錄")) { store.clearClipboard() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .hanFormAnimation(store.motionEnabled, value: store.clipboardEnabled)
    }
}

private struct CurrencyTargetPicker: View {
    @ObservedObject var store: SearchStore
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L.text("預設換算貨幣")).font(.headline)
                Spacer()
                Link("ExchangeRate-API", destination: URL(string: "https://www.exchangerate-api.com")!).font(.caption)
                    .help(L.text("只下載公開的 USD 匯率表並在本機換算，金額與搜尋文字不會傳送。"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(150), alignment: .leading), count: 3), alignment: .leading, spacing: 8) {
                ForEach(CurrencyQuery.supportedCodes, id: \.self) { code in
                    Toggle((store.interfaceLanguage.locale.localizedString(forCurrencyCode: code) ?? code) + " " + code, isOn: Binding(get: { store.currencyTargets.contains(code) }, set: { store.setCurrencyTarget(code, enabled: $0) }))
                        .toggleStyle(.checkbox).lineLimit(1)
                        .disabled(store.currencyTargets.count == 1 && store.currencyTargets.contains(code))
                }
            }
        }
        .padding(16)
        .environment(\.locale, store.interfaceLanguage.locale)
    }
}
