import SwiftUI
import HanSearchCore
import QuickLookThumbnailing

enum LauncherTheme {
    static let titleSize: CGFloat = 14
    static let rowTitle = Font.system(size: titleSize, weight: .medium)
    static let rowInset: CGFloat = 12
    static let rowRadius: CGFloat = 11
    static let iconSide: CGFloat = 30
    static let sectionFont = Font.system(size: 11, weight: .semibold)
}

struct ResultMenu: View {
    let commands: () -> [ResultCommand]
    var body: some View {
        ForEach(commands()) { action in
            Button { action.run() } label: { Label(L.text(action.title), systemImage: action.symbol) }
        }
    }
}

struct SplitPreview: View {
    let file: SearchItem?
    let quick: QuickResult?
    let excerpt: String
    let query: String
    @State private var image: NSImage?
    @State private var imageURL: URL?
    @Environment(\.displayScale) private var scale
    @Environment(\.launcherMotionEnabled) private var motion
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let file {
                    if imageURL == file.url, let image {
                        Image(nsImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 128).accessibilityHidden(true)
                    } else {
                        WorkspaceIcon(path: file.url.path, isApp: file.isApplication)
                            .frame(width: 42, height: 42).accessibilityHidden(true)
                    }
                    HighlightedText(text: file.name, query: query).font(LauncherTheme.rowTitle)
                    if let location = file.location { DocumentLocationLabel(location: location) }
                    if !excerpt.isEmpty { HighlightedText(text: excerpt, query: query).font(.callout) }
                    Text(file.url.path).font(.caption).foregroundStyle(.secondary)
                } else if let quick {
                    SourceAppIcon(app: quick.sourceApp, symbol: quick.symbol, size: 32)
                    HighlightedText(text: quick.title, query: query).font(LauncherTheme.rowTitle)
                    HighlightedText(text: quick.noteText ?? quick.subtitle, query: query).font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).textSelection(.enabled)
        }
        .task(id: file?.url) {
            guard let url = file?.url, file?.isApplication == false else { image = nil; imageURL = nil; return }
            do {
                try await Task.sleep(for: .milliseconds(90))
                let available = try await Task.detached(priority: .utility) {
                    let info = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
                    return info.isUbiquitousItem != true || info.ubiquitousItemDownloadingStatus != .notDownloaded
                }.value
                guard !Task.isCancelled, available else { return }
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 260, height: 128), scale: scale, representationTypes: .thumbnail)
                let result = try await withTaskCancellationHandler {
                    try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
                } onCancel: { QLThumbnailGenerator.shared.cancel(request) }
                try Task.checkCancellation()
                withAnimation(motion ? LauncherMotion.results : nil) { imageURL = url; image = result.nsImage }
            } catch { if !Task.isCancelled { imageURL = nil; image = nil } }
        }
    }
}
