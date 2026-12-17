#if DEBUG
import AppKit
import SwiftUI

/// Development aid: renders onboarding and Settings pages to PNG files, then quits.
/// Run with HANSEARCH_UI_SNAPSHOT=<folder>. Never compiled into release builds.
@MainActor
enum UISnapshot {
    static func run(store: SearchStore, directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var jobs: [Job] = OnboardingStep.allCases.map { step in
            ("onboarding-\(step.rawValue)", { AnyView(OnboardingView(store: store, initialStep: step, finish: {})) }, NSSize(width: 920, height: 640))
        }
        jobs += SettingsPage.allCases.map { page in
            ("settings-\(page.rawValue)", { store.settingsPage = page; return AnyView(SettingsView(store: store)) }, NSSize(width: 760, height: 600))
        }
        render(jobs, into: directory)
    }

    typealias Job = (String, () -> AnyView, NSSize)
    private static func render(_ jobs: [Job], into directory: URL) {
        guard let (name, make, size) = jobs.first else { NSApp.terminate(nil); return }
        let view = make()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        let controller = NSHostingController(rootView: view.frame(width: size.width, height: size.height))
        controller.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = controller
        window.setContentSize(size)
        guard let host = window.contentView?.superview else { return }
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name + ".png"))
            }
            window.orderOut(nil)
            render(Array(jobs.dropFirst()), into: directory)
        }
    }
}
#endif
