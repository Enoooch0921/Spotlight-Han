import SwiftUI
import AppKit

struct OnboardingView: View {
    @ObservedObject var store: SearchStore
    let finish: () -> Void
    @State private var step: OnboardingStep
    @State private var forward = true
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: SearchStore, initialStep: OnboardingStep = .welcome, finish: @escaping () -> Void) {
        self.store = store
        self.finish = finish
        _step = State(initialValue: initialStep)
    }

    private var moves: Bool { HanControlMotion.allowed(store.motionEnabled, reduceMotion) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                page(step)
                    .id(step)
                    .transition(pageTransition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            bottomBar
        }
        .background(.background)
        .environment(\.locale, store.interfaceLanguage.locale)
        .environment(\.launcherMotionEnabled, store.motionEnabled)
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
                    .resizable().frame(width: 22, height: 22)
                Text("Spotlight Han").font(.callout.weight(.semibold))
            }
            Spacer()
            OnboardingProgressBar(current: step) { go(to: $0) }
            Spacer()
            Button { openWindow(id: "usage-guide") } label: { Image(systemName: "questionmark.circle") }
                .buttonStyle(.hanQuiet).help(L.text("使用說明"))
            Button(L.text("略過"), action: finish).buttonStyle(.hanQuiet)
                .opacity(step == .ready ? 0 : 1).disabled(step == .ready)
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 6)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button { go(to: OnboardingStep(rawValue: step.rawValue - 1) ?? .welcome) } label: {
                Label(L.text("上一步"), systemImage: "chevron.left")
            }
            .buttonStyle(.hanQuiet).keyboardShortcut("[", modifiers: .command)
            .opacity(step == .welcome ? 0 : 1).disabled(step == .welcome)
            Spacer()
            if step.optional {
                Button(L.text("稍後再說")) { advance() }.buttonStyle(.hanQuiet)
                    .transition(.opacity)
            }
            Button(L.text(primaryTitle)) { advance() }
                .buttonStyle(.hanPrimary).keyboardShortcut(.defaultAction)
                .contentTransition(.opacity)
        }
        .controlSize(.large)
        .padding(.horizontal, 28).padding(.vertical, 20)
        .animation(moves ? HanControlMotion.content : nil, value: step)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: return "開始設定"
        case .ready: return "開始搜尋"
        default: return "繼續"
        }
    }

    private var pageTransition: AnyTransition {
        guard moves else { return .opacity }
        let distance: CGFloat = 36
        return .asymmetric(
            insertion: .offset(x: forward ? distance : -distance).combined(with: .opacity),
            removal: .offset(x: forward ? -distance : distance).combined(with: .opacity)
        )
    }

    private func advance() {
        if step == .ready { finish(); return }
        go(to: OnboardingStep(rawValue: step.rawValue + 1) ?? .ready)
    }

    private func go(to target: OnboardingStep) {
        guard target != step else { return }
        forward = target.rawValue > step.rawValue
        withAnimation(store.motionEnabled ? HanControlMotion.page : nil) { step = target }
    }

    // MARK: Pages

    @ViewBuilder private func page(_ step: OnboardingStep) -> some View {
        OnboardingPage(step: step) {
            switch step {
            case .welcome: OnboardingWelcomePage()
            case .shortcuts: OnboardingShortcutPage(store: store)
            case .files: OnboardingFilesPage(store: store)
            case .sources: OnboardingSourcesPage(store: store, settings: settings)
            case .tools: OnboardingToolsPage(settings: settings)
            case .ready: OnboardingReadyPage(store: store, jump: { go(to: $0) })
            }
        }
    }

    private func settings(_ page: SettingsPage) { store.settingsPage = page; openSettings() }
}

/// Shared page layout: icon, heading, one-line subtitle, then content.
private struct OnboardingPage<Content: View>: View {
    let step: OnboardingStep
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if step != .welcome && step != .ready {
                    HanIconBadge(symbol: step.symbol, size: 46).padding(.bottom, 16)
                }
                if step != .ready && step != .welcome {
                    Text(L.text(step.heading))
                        .font(.system(size: 28, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 8)
                    Text(L.text(step.subtitle))
                        .font(.title3).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 28)
                }
                content()
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32).padding(.top, step == .welcome || step == .ready ? 12 : 20).padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// Segmented progress; finished steps are filled and every step can be revisited.
private struct OnboardingProgressBar: View {
    let current: OnboardingStep
    let select: (OnboardingStep) -> Void
    @Environment(\.launcherMotionEnabled) private var motionEnabled
    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases) { item in
                Button { select(item) } label: {
                    Capsule()
                        .fill(item.rawValue <= current.rawValue ? Color.accentColor : Color.primary.opacity(0.12))
                        .frame(width: item == current ? 28 : 14, height: 6)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L.text(item.title))
                .accessibilityLabel(Text(L.text(item.title)))
                .accessibilityAddTraits(item == current ? .isSelected : [])
            }
        }
        .animation(motionEnabled ? HanControlMotion.page : nil, value: current)
    }
}
