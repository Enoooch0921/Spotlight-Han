import Foundation

enum SubtitleText {
    private static let timestamp = try! NSRegularExpression(pattern: #"^(?:(\d{1,4}):)?([0-5]\d):([0-5]\d)[,.](\d{3})$"#)
    private static func milliseconds(_ token: String) -> Int? {
        guard let match = timestamp.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)) else { return nil }
        func number(_ i: Int) -> Int {
            guard let range = Range(match.range(at: i), in: token) else { return 0 }
            return Int(token[range]) ?? 0
        }
        return ((number(1) * 60 + number(2)) * 60 + number(3)) * 1000 + number(4)
    }

    static func read(_ url: URL, cancellation: ProcessCancellation?) throws -> LocatedText {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 20_000_000 else { throw DocumentReadReason.tooLarge }
        let utf16 = data.starts(with: [255,254]) || data.starts(with: [254,255])
        guard let raw = String(data: data, encoding: utf16 ? .utf16 : .utf8) else { throw DocumentReadReason.readFailed }
        let lines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var result = LocatedText(), start: Int?, text = "", skip = false
        func flush() {
            if let start, !text.isEmpty { result.append(text, at: start) }
            start = nil; text = ""
        }
        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 64), cancellation?.isCancelled == true || Task.isCancelled { throw CancellationError() }
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.isEmpty { flush(); skip = false; continue }
            if skip { continue }
            if start == nil, value == "NOTE" || value.hasPrefix("NOTE ") || value == "STYLE" || value == "REGION" { skip = true; continue }
            if let arrow = value.range(of: "-->") {
                flush()
                guard let a = milliseconds(value[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)),
                      let second = value[arrow.upperBound...].split(whereSeparator: \.isWhitespace).first,
                      let b = milliseconds(String(second)), b > a else { continue }
                start = a
                continue
            }
            guard start != nil else { continue }
            let clean = value.replacingOccurrences(of: #"<[^<>]{1,256}>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&nbsp;", with: " ")
            if !text.isEmpty { text += "\n" }
            text += clean
            guard result.anchors.count <= 200_000 else { throw DocumentReadReason.indexWorkLimit }
        }
        flush()
        if result.text.isEmpty { throw DocumentReadReason.noText }
        return result
    }

    static func pairedVideo(for subtitle: URL) -> URL? {
        let stem = subtitle.deletingPathExtension()
        for ext in ["mp4","mov","m4v","mkv","webm","avi","mxf","mts","m2ts","mpg","mpeg","wmv","flv","3gp","ts"] {
            for suffix in [ext, ext.uppercased()] {
                let url = stem.appendingPathExtension(suffix)
                guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                return url
            }
        }
        return nil
    }
}
