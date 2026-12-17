import SwiftUI
import HanSearchCore

struct OCRIndexStatusView: View {
    @ObservedObject var store: SearchStore
    var body: some View {
        Form {
            Section {
                Toggle(L.text("使用 Apple Vision 辨識圖片與掃描 PDF"), isOn: $store.ocrEnabled).disabled(store.indexing)
                    .onChange(of: store.ocrEnabled) { _, _ in if !store.documentIndexRoots.isEmpty { store.rebuildIndex() } }
                    .help(L.text("在本機辨識文字，搜尋結果顯示命中片段與 PDF 頁碼。"))
            }
            if store.ocrEnabled {
                if !store.documentIndexRoots.isEmpty {
                    Section {
                        LabeledContent(L.text("目前狀態")) {
                            Label(L.text(store.indexPaused ? "已手動暫停文件索引" : store.ocrWorkDecision.title), systemImage: store.indexPaused ? "pause.circle" : "leaf")
                                .foregroundStyle(.secondary)
                        }
                        .help(L.format("OCR 已處理 %@ 頁，涵蓋 %@ 份檔案", String(store.indexSnapshot.ocrPages), String(store.indexSnapshot.ocrFiles)))
                    }
                }
                Section(L.text("工作保護")) { OCRWorkProtectionSettingsView(store: store) }
                Section(L.text("電源與閒置")) {
                    Toggle(L.text("只在閒置時辨識"), isOn: $store.ocrIdleOnly)
                    Toggle(L.text("允許使用電池辨識（僅閒置且電量高於 30%）"), isOn: $store.ocrAllowBattery)
                        .help(L.text("預設接電才辨識；使用中降速，閒置 90 秒後加快。低耗電模式或溫度升高時先等待。"))
                }
            }
        }
        .formStyle(.grouped)
        .hanFormAnimation(store.motionEnabled, value: store.ocrProtectWork)
        .hanFormAnimation(store.motionEnabled, value: store.ocrEnabled)
    }
}
