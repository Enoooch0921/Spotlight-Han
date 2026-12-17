import AppKit
import HanSearchCore

@MainActor final class AppIconCache {
    static let shared = AppIconCache()
    private let images = NSCache<NSString, NSImage>()
    private let reader = IconReader()
    private var sourcePaths: [SystemSourceApp: String] = [:]
    init() { images.countLimit = 384 }

    func cached(_ path: String) -> NSImage? { images.object(forKey: path as NSString) }

    // Cache hits are synchronous. Misses for visible rows share one serial
    // reader so a quick scroll cannot fan out hundreds of filesystem requests.
    func resolve(_ path: String) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        if let icon = cached(path) { return icon }
        guard let icon = await reader.read(path), !Task.isCancelled else { return nil }
        if let existing = cached(path) { return existing }
        images.setObject(icon, forKey: path as NSString)
        return icon
    }

    private actor IconReader {
        func path(for source: SystemSourceApp) -> String? {
            guard !Task.isCancelled else { return nil }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.rawValue)?.path
        }

        func read(_ path: String) -> sending NSImage? {
            guard !Task.isCancelled else { return nil }
            return NSWorkspace.shared.icon(forFile: path)
        }
    }

    func cached(for source: SystemSourceApp) -> NSImage? {
        sourcePaths[source].flatMap { cached($0) }
    }

    func resolve(for source: SystemSourceApp) async -> NSImage? {
        if let path = sourcePaths[source] { return await resolve(path) }
        guard let path = await reader.path(for: source), !Task.isCancelled else { return nil }
        sourcePaths[source] = path
        return await resolve(path)
    }
}
