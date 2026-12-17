import SwiftUI
import HanSearchCore

struct SearchPreferencesView: View {
    @ObservedObject var store: SearchStore
    var body: some View {
        Form {
            Section(L.text("快捷鍵")) {
                LabeledContent(L.text("喚出搜尋"), value: store.hotkeyNotice)
                HStack {
                    ShortcutRecorder(title: L.format("自訂：%@", store.hotkeyNotice)) { store.changeHotkey?($0) }.frame(width: 230, height: 26)
                    Button(L.text("使用 ⌘Space")) { store.changeHotkey?(.commandSpace) }
                    Button(L.text("恢復預設")) { store.changeHotkey?(.standard) }
                }
                if !store.hotkeyError.isEmpty { Label(L.text(store.hotkeyError), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
                Button(L.text("開啟 Spotlight 快捷鍵開關")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Spotlight")!)
                }
            }
            Section(L.text("搜尋結果")) {
                Toggle(L.text("雙欄預覽"), isOn: $store.splitPreview)
                if !store.favorites.isEmpty {
                    DisclosureGroup(L.format("收藏的檔案（%@）", String(store.favorites.count))) {
                        ForEach(store.favorites.sorted(), id: \.self) { path in
                            HStack {
                                Text(path).lineLimit(1).truncationMode(.middle).help(path)
                                Spacer()
                                Button(L.text("移除收藏")) { store.favorites.remove(path) }
                            }
                        }
                    }
                }
            }
            Section(L.text("自訂同義詞")) { SynonymEditor(store: store) }
            Section(L.text("搜尋習慣")) { SearchHabitSettingsView(habits: store.habits) }
            Section(L.text("拼音、注音與搜尋縮寫")) { Text(L.text("右鍵點搜尋結果，即可自訂搜尋縮寫。拼音、注音與 App 首字母的用法請見使用說明。" )).font(.callout).foregroundStyle(.secondary) }
        }.formStyle(.grouped)
    }
}

private struct SynonymEditor: View {
    @ObservedObject var store: SearchStore
    @State private var first = ""
    @State private var second = ""
    private var pair: SearchLexicon.Pair? {
        guard store.synonyms.count < 200, let pair = SearchLexicon.Pair(first, second) else { return nil }
        let words = Set([pair.first, pair.second].map { ChineseSearch.normalized($0) })
        guard !store.synonyms.contains(where: { Set([$0.first, $0.second].map { ChineseSearch.normalized($0) }) == words }) else { return nil }
        return pair
    }
    var body: some View {
        HStack {
            TextField(L.text("搜尋詞"), text: $first)
            Image(systemName: "arrow.left.arrow.right").foregroundStyle(.secondary)
            TextField(L.text("同義詞"), text: $second)
            Button(L.text("新增")) {
                guard let pair else { return }
                store.saveSynonyms(store.synonyms + [pair]); first = ""; second = ""
            }.disabled(pair == nil)
        }.textFieldStyle(.roundedBorder)
        Text(L.text("每詞 2–32 個字，最多 200 組。兩個詞可互搜，僅儲存在這台 Mac。")).font(.caption).foregroundStyle(.secondary)
        ForEach(store.synonyms, id: \.self) { pair in
            HStack {
                Text(pair.first + "  ↔  " + pair.second).lineLimit(2)
                Spacer()
                Button(L.text("移除")) { store.saveSynonyms(store.synonyms.filter { $0 != pair }) }
            }
        }
    }
}
