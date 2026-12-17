import SwiftUI
import HanSearchCore

struct DocumentLocationLabel: View {
    let location: DocumentLocation
    private var title: String {
        switch location {
        case let .slide(number, notes): return L.format(notes ? "第 %@ 張投影片 · 講者備忘稿" : "第 %@ 張投影片", String(number))
        case let .spreadsheet(sheet, cell): return cell.isEmpty ? sheet : sheet + "!" + cell
        case let .paragraph(number): return L.format("第 %@ 段", String(number))
        case let .subtitle(_, video): return [location.timecode, video?.lastPathComponent].compactMap { $0 }.joined(separator: " · ")
        }
    }
    var body: some View {
        Text(title).font(.caption.monospacedDigit()).foregroundStyle(Color.accentColor)
            .lineLimit(1).truncationMode(.middle).help(title)
    }
}
