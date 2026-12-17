import AppKit
import AVKit
import HanSearchCore

/// Playback is an explicit command. Merely selecting or previewing a subtitle
/// must never interrupt a recording session.
@MainActor final class SubtitlePlayback: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var player: AVPlayer?
    private var preparation: Task<Void, Never>?
    private var generation = UUID()
    func play(_ video: URL, milliseconds: Int, failed: @escaping @MainActor () -> Void) {
        stop()
        let token = generation
        preparation = Task { [weak self] in
            guard let self else { return }
            let start = CMTime(value: Int64(milliseconds), timescale: 1000)
            do {
                let values = try video.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.isUbiquitousItemKey,.ubiquitousItemDownloadingStatusKey])
                guard video.isFileURL, values.isRegularFile == true, values.isSymbolicLink != true,
                      values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus != .notDownloaded else {
                    failed(); return
                }
                let asset = AVURLAsset(url: video)
                let (playable, duration) = try await asset.load(.isPlayable, .duration)
                guard token == generation, !Task.isCancelled else { return }
                guard playable, duration.isNumeric, start < duration else { failed(); return }
                let playback = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                let view = AVPlayerView(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
                view.player = playback; view.controlsStyle = .floating
                let panel = NSWindow(contentRect: view.frame, styleMask: [.titled,.closable,.resizable,.miniaturizable], backing: .buffered, defer: false)
                panel.title = video.lastPathComponent
                panel.isReleasedWhenClosed = false; panel.delegate = self; panel.contentView = view
                window = panel; player = playback
                guard await playback.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) else {
                    if token == generation { stop(); failed() }
                    return
                }
                guard token == generation, !Task.isCancelled else { return }
                panel.center(); panel.makeKeyAndOrderFront(nil); playback.play()
            } catch { if token == generation && !Task.isCancelled { failed() } }
        }
    }
    func windowWillClose(_ notification: Notification) { stop() }
    private func stop() {
        generation = UUID()
        preparation?.cancel(); preparation = nil
        player?.pause(); player?.replaceCurrentItem(with: nil); player = nil
        window?.orderOut(nil); window?.delegate = nil; window = nil
    }
}

extension SearchStore {
    func playSubtitle(_ item: SearchItem) {
        guard case let .subtitle(ms, video?) = item.location else { return }
        subtitlePlayback.play(video, milliseconds: ms) { [weak self] in
            self?.notice = "無法從此時間播放，請檢查影片格式或下載狀態。"
        }
    }
}
