import SwiftUI
import HanSearchCore

struct OnboardingShortcutPage: View {
    @ObservedObject var store: SearchStore
    @Environment(\.launcherMotionEnabled) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 26) {
            HanKeycaps(text: store.hotkeyNotice, size: 26)
                .scaleEffect(pulse ? 1.04 : 1)
                .padding(.vertical, 18)
                .id(store.hotkeyNotice)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            HStack(spacing: 10) {
                ShortcutRecorder(title: L.text("更改快捷鍵…")) { store.changeHotkey?($0) }
                    .frame(width: 150, height: 28)
                if store.hotkeyNotice != ShortcutBinding.commandSpace.display {
                    Button(L.text("改用 ⌘Space")) { store.changeHotkey?(.commandSpace) }.buttonStyle(.hanSecondary)
                }
                if store.hotkeyNotice != ShortcutBinding.standard.display {
                    Button(L.text("恢復預設")) { store.changeHotkey?(.standard) }.buttonStyle(.hanQuiet)
                }
            }
            if !store.hotkeyError.isEmpty {
                VStack(spacing: 8) {
                    Label(L.text(store.hotkeyError), systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange).multilineTextAlignment(.center)
                    Button(L.text("開啟 Spotlight 快捷鍵開關")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Spotlight")!)
                    }.buttonStyle(.hanQuiet)
                }
                .transition(.opacity)
            }
            OnboardingHint(text: "Return 開啟結果，Esc 收起。", symbol: "return")
                .padding(.top, 6)
        }
        .animation(HanControlMotion.allowed(motion, reduceMotion) ? HanControlMotion.content : nil, value: store.hotkeyNotice)
        .animation(motion ? HanControlMotion.content : nil, value: store.hotkeyError)
        .task {
            guard HanControlMotion.allowed(motion, reduceMotion) else { return }
            // One gentle "press" to show the keys are the thing to remember.
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.easeOut(duration: 0.12)) { pulse = true }
            try? await Task.sleep(for: .milliseconds(130))
            withAnimation(HanControlMotion.release) { pulse = false }
        }
    }
}
