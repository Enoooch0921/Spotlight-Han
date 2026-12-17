import SwiftUI
import HanSearchCore

struct AboutSettingsView: View {
    @ObservedObject var store: SearchStore
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
                        .resizable().frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Spotlight Han " + version).font(.title3.weight(.semibold))
                        Text(L.text("繁簡中文搜尋")).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L.text("重新查看新手引導…")) { store.showOnboarding?() }
                }
                .padding(.vertical, 4)
            }
            Section(L.text("軟體更新")) { AppUpdateSettingsView(updater: store.appUpdater) }
            Section {
                Link(destination: URL(string: "https://github.com/Enoooch0921/Spotlight-Han")!) {
                    Label(L.text("GitHub 專案與原始碼"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Link(destination: URL(string: "https://github.com/Enoooch0921/Spotlight-Han/issues")!) {
                    Label(L.text("回報問題"), systemImage: "exclamationmark.bubble")
                }
            }
        }.formStyle(.grouped)
    }
}
