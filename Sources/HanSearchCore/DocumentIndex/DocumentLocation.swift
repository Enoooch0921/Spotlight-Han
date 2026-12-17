import Foundation

/// Locations are separate from indexed text. A cue's timestamp or a slide number
/// should never cause an unrelated search for an equipment model to succeed.
public enum DocumentLocation: Hashable, Sendable {
    case slide(number: Int, notes: Bool)
    case spreadsheet(sheet: String, cell: String)
    case subtitle(milliseconds: Int, video: URL?)
    case paragraph(Int)
    public var timecode: String? {
        guard case let .subtitle(ms, _) = self else { return nil }
        return String(format: "%02d:%02d:%02d.%03d", ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
    }
}

struct LocatedText {
    var text = ""
    // Each pair stores a UTF-16 start and either subtitle milliseconds, a slide
    // number, its negative for notes, or zero for unattached chart text.
    var anchors = [Int]()
    private var offset = 0
    mutating func append(_ part: String, at location: Int) {
        guard !part.isEmpty else { return }
        if !text.isEmpty { text.append("\n"); offset += 1 }
        anchors.append(offset); anchors.append(location)
        text.append(part); offset += part.utf16.count
    }

    static let presentations: Set<String> = ["pptx","ppsx","potx","pptm"]
    static let subtitles: Set<String> = ["srt","vtt"]
    static func evidence(url: URL, body: String, anchors: String, query: String) -> (DocumentLocation, String)? {
        let ext = url.pathExtension.lowercased()
        let word = ["doc","docx","rtf","odt"].contains(ext)
        let sheet = ["xlsx","xlsm","xltx","xltm"].contains(ext)
        guard word || sheet || !anchors.isEmpty,
              let first = SearchHighlight.firstRange(in: body, query: query) else { return nil }
        let source = body as NSString
        if word || sheet {
            let line = source.paragraphRange(for: first)
            let text = source.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            if word {
                let count = source.substring(to: line.location).reduce(into: 1) { if $1.isNewline { $0 += 1 } }
                return (.paragraph(count), text)
            }
            if text.hasPrefix("【"), text.hasSuffix("】") { return (.spreadsheet(sheet: String(text.dropFirst().dropLast()), cell: ""), text) }
            guard let marker = text.range(of: #"![A-Z]{1,3}[1-9][0-9]{0,6}　"#, options: .regularExpression) else { return nil }
            let cell = String(text[marker].dropFirst().dropLast())
            return (.spreadsheet(sheet: String(text[..<marker.lowerBound]), cell: cell), text)
        }
        guard let array = try? JSONDecoder().decode([Int].self, from: Data(anchors.utf8)), array.count.isMultiple(of: 2) else { return nil }
        for i in stride(from: 0, to: array.count, by: 2) {
            let start = array[i], end = i + 2 < array.count ? array[i+2] : source.length
            guard start >= 0, start <= first.location, first.location < end, end <= source.length else { continue }
            let text = source.substring(with: NSRange(location: start, length: end-start)).trimmingCharacters(in: .whitespacesAndNewlines)
            let number = array[i+1]
            if subtitles.contains(ext), number >= 0 {
                return (.subtitle(milliseconds: number, video: SubtitleText.pairedVideo(for: url)), text)
            }
            if presentations.contains(ext), number != 0, number != Int.min {
                return (.slide(number: abs(number), notes: number < 0), text)
            }
        }
        return nil
    }
}
