import AppKit
import os

/// Opens apps, files and links without waiting for the target to launch.
/// The synchronous `NSWorkspace.open(_:)` holds its caller until the target app
/// checks in, so one slow app would freeze the launcher and the menu bar item.
enum WorkspaceOpener {
    private static let log = Logger(subsystem: "local.hansearch.mac", category: "open")

    /// False only for problems known up front: a missing file, or a link no app
    /// handles. macOS presents its own alert when a later launch step fails.
    @discardableResult static func open(_ url: URL) -> Bool {
        if url.isFileURL {
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
        } else {
            guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return false }
        }
        let configuration = NSWorkspace.OpenConfiguration()
        let finished: @Sendable (NSRunningApplication?, Error?) -> Void = { _, error in
            if let error { log.error("Open failed: \(error.localizedDescription, privacy: .private)") }
        }
        if url.isFileURL, url.pathExtension.lowercased() == "app" {
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: finished)
        } else {
            NSWorkspace.shared.open(url, configuration: configuration, completionHandler: finished)
        }
        return true
    }
}
