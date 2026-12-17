import SwiftUI
import HanSearchCore

struct OnboardingReadyPage: View {
    @ObservedObject var store: SearchStore
    let jump: (OnboardingStep) -> Void
    @Environment(\.launcherMotionEnabled) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var folderCount: Int { Set((store.catalogRoots + store.documentRoots).map(\.path)).count }
    private var connectedSources: [SearchMode] {
        [SearchMode.notes, .contacts, .calendar, .reminders, .mail, .shortcuts, .alarms].filter { store.sourceHealth[$0]?.hasSnapshot == true }
    }
    private var moves: Bool { HanControlMotion.allowed(motion, reduceMotion) }

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle().fill(Color.green.opacity(0.14)).frame(width: 84, height: 84)
                    .scaleEffect(appeared || !moves ? 1 : 0.6)
                Image(systemName: "checkmark").font(.system(size: 36, weight: .bold)).foregroundStyle(.green)
                    .scaleEffect(appeared || !moves ? 1 : 0.3)
                    .opacity(appeared || !moves ? 1 : 0)
            }
            .padding(.top, 8)
            VStack(spacing: 8) {
                Text(L.text(OnboardingStep.ready.heading)).font(.system(size: 30, weight: .semibold))
                Text(L.text(OnboardingStep.ready.subtitle)).font(.title3).foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                HanKeycaps(text: store.hotkeyNotice, size: 18)
                Text(L.text("隨時叫出 Han")).font(.title3.weight(.medium))
            }
            OnboardingPanel {
                VStack(spacing: 0) {
                    item(done: folderCount > 0, title: "資料夾",
                         value: folderCount > 0 ? L.format("已加入 %@ 個", String(folderCount)) : L.text("尚未選擇"), step: .files)
                    Divider().padding(.leading, 46)
                    item(done: !connectedSources.isEmpty, title: "資料來源",
                         value: connectedSources.isEmpty ? L.text("尚未連接") : connectedSources.map { L.text($0.rawValue) }.joined(separator: "、"),
                         step: .sources)
                }.padding(.vertical, 4)
            }
            .frame(maxWidth: 520)
        }
        .onAppear {
            withAnimation(moves ? .spring(response: 0.45, dampingFraction: 0.6).delay(0.08) : nil) { appeared = true }
        }
    }

    private func item(done: Bool, title: String, value: String, step: OnboardingStep) -> some View {
        HStack(spacing: 12) {
            OnboardingStatusMark(done: done)
            Text(L.text(title)).font(.body.weight(.medium))
            Spacer(minLength: 12)
            Text(value).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Button(L.text(done ? "更改" : "設定")) { jump(step) }.buttonStyle(.hanQuiet).controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}
