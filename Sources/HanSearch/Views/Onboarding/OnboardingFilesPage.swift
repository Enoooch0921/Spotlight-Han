import SwiftUI
import HanSearchCore

struct OnboardingFilesPage: View {
    @ObservedObject var store: SearchStore
    @State private var selected = Set(CommonSearchFolder.allCases)
    @Environment(\.launcherMotionEnabled) private var motion

    private var roots: [URL] {
        var seen = Set<String>()
        return (store.catalogRoots + store.documentRoots).filter { seen.insert($0.standardizedFileURL.path).inserted }
    }
    private var busy: Bool { store.indexing || store.catalogRefreshing }
    private var unavailable: [URL] { store.unavailableCatalogRoots + store.unavailableDocumentRoots }

    var body: some View {
        VStack(spacing: 18) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(CommonSearchFolder.allCases) { folder in
                    let on = selected.contains(folder)
                    Button { toggle(folder) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: Self.symbol(folder)).font(.system(size: 17))
                                .foregroundStyle(on ? Color.accentColor : .secondary).frame(width: 22)
                            Text(L.text(folder.title)).font(.body.weight(.medium))
                            Spacer(minLength: 4)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Color.accentColor : Color.secondary.opacity(0.5))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .padding(.horizontal, 14).frame(height: 48)
                    }
                    .buttonStyle(HanTileButtonStyle(selected: on))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 10) {
                Button { store.chooseCommonSearchFolders(selected) } label: {
                    Label(L.text("授權所選資料夾…"), systemImage: "lock.open")
                }
                .buttonStyle(.hanPrimary).disabled(selected.isEmpty || busy)
                Button(L.text("選擇其他資料夾…")) { store.chooseSearchFolders() }
                    .buttonStyle(.hanSecondary).disabled(busy)
            }
            .controlSize(.large)
            .padding(.top, 4)

            if !roots.isEmpty || busy || !unavailable.isEmpty {
                OnboardingPanel {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            OnboardingStatusMark(done: !roots.isEmpty)
                            Text(L.format("已加入 %@ 個資料夾", String(roots.count))).font(.headline)
                                .contentTransition(.numericText())
                            Spacer()
                            if busy { ProgressView().controlSize(.small) }
                            else { SourceHealthView(health: store.sourceHealth[.contents] ?? store.sourceHealth[.names], compact: true) }
                        }
                        if !roots.isEmpty {
                            Text(roots.map(\.lastPathComponent).joined(separator: "、"))
                                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        }
                        ForEach(unavailable, id: \.path) { root in
                            Label(L.format("無法恢復授權：%@", root.lastPathComponent), systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }.padding(16)
                }
                .transition(.opacity.combined(with: .offset(y: 8)))
            } else {
                OnboardingHint(text: "索引在背景進行，不影響你使用 Mac。")
                    .padding(.top, 6)
                    .transition(.opacity)
            }
        }
        .animation(motion ? HanControlMotion.content : nil, value: roots.count)
        .animation(motion ? HanControlMotion.content : nil, value: busy)
    }

    private func toggle(_ folder: CommonSearchFolder) {
        if selected.contains(folder) { selected.remove(folder) } else { selected.insert(folder) }
    }

    static func symbol(_ folder: CommonSearchFolder) -> String {
        switch folder {
        case .downloads: return "arrow.down.circle"
        case .desktop: return "menubar.dock.rectangle"
        case .movies: return "film"
        case .music: return "music.note"
        case .pictures: return "photo"
        case .documents: return "doc"
        }
    }
}
