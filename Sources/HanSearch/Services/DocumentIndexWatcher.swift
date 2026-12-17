import Foundation
import CoreServices

/// Native watcher setup can wait on filesystem providers. Keep all setup/teardown
/// on its own queue so a selected folder can never block the Settings window.
final class DocumentIndexWatcher {
    private let queue = DispatchQueue(label: "local.hansearch.document-events", qos: .utility)
    private let state = State()
    private final class State: @unchecked Sendable {
        var stream: FSEventStreamRef?
        var rootKey: [String] = []
        func stop() {
            if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
            stream = nil
            rootKey = []
        }
        deinit { stop() }
    }
    private final class Context: @unchecked Sendable {
        let changed: @Sendable (Set<String>?) -> Void
        let excluded: String
        init(excluded: String, changed: @escaping @Sendable (Set<String>?) -> Void) { self.excluded = excluded; self.changed = changed }
    }
    func start(roots: [URL], excluded: URL, reconcile: Bool = true, changed: @escaping @Sendable () -> Void) {
        startChanges(roots: roots, excluded: excluded, reconcile: reconcile) { _ in changed() }
    }

    /// nil signals a discontinuity that needs a complete scan.
    func startChanges(roots: [URL], excluded: URL, reconcile: Bool = true, includeSelf: Bool = false,
                      changed: @escaping @Sendable (Set<String>?) -> Void) {
        // Capture the cursor before queuing setup so edits during the first scan are replayed.
        let since = FSEventsGetCurrentEventId()
        queue.async { [state, queue] in
            let paths = roots.map { $0.resolvingSymlinksInPath().path }.sorted()
            let key = paths + [excluded.resolvingSymlinksInPath().path]
            if state.stream != nil && state.rootKey == key { return }
            state.stop()
            guard !roots.isEmpty else { return }
            let box = Context(excluded: excluded.resolvingSymlinksInPath().path, changed: changed)
            var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: { pointer in
                guard let pointer else { return nil }; _ = Unmanaged<Context>.fromOpaque(pointer).retain(); return pointer
            }, release: { pointer in if let pointer { Unmanaged<Context>.fromOpaque(pointer).release() } }, copyDescription: nil)
            let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
                guard let info else { return }
                let box = Unmanaged<Context>.fromOpaque(info).takeUnretainedValue()
                let reset = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped |
                    kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged |
                    kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
                guard let list = unsafeBitCast(paths, to: NSArray.self) as? [String], list.count == count,
                      !(0..<count).contains(where: { flags[$0] & reset != 0 }) else { box.changed(nil); return }
                // FSEvents reports physical paths. Foundation uses /var and /tmp for
                // existing paths, but cannot normalize the deleted half of a rename.
                let canonical = list.map { path in
                    if path.hasPrefix("/private/var/") || path.hasPrefix("/private/tmp/") {
                        return String(path.dropFirst("/private".count))
                    }
                    return path
                }
                let changes = Set(canonical.filter { $0 != box.excluded && !$0.hasPrefix(box.excluded + "/") })
                if !changes.isEmpty { box.changed(changes) }
            }
            var flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
            if !includeSelf { flags |= FSEventStreamCreateFlags(kFSEventStreamCreateFlagIgnoreSelf) }
            state.stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray, since, 0.5, flags)
            if let stream = state.stream {
                FSEventStreamSetDispatchQueue(stream, queue)
                if FSEventStreamStart(stream) {
                    state.rootKey = key
                    // Reconcile edits made while native watcher setup was waiting.
                    if reconcile { box.changed(nil) }
                } else { state.stop() }
            }
        }
    }
    func stop() { queue.async { [state] in state.stop() } }
    deinit { stop() }
}
