import Foundation
import ImageIO

/// Explicit phrases only. Store original spelling for removable and editable chips.
public struct FileQueryFilter: Sendable {
    public enum Kind: Hashable, Sendable { case folder, date, type, size, excluded }
    public enum DateField: Sendable { case modified, created, captured }
    public struct Chip: Sendable {
        public let kind: Kind
        public let phrase: String
    }
    public private(set) var text: String
    public private(set) var chips: [Chip] = []
    public private(set) var folder: CommonSearchFolder?
    public private(set) var extensions: Set<String> = []
    public private(set) var excludedExtensions: Set<String> = []
    public private(set) var excludedKeyword: String?
    public private(set) var interval: DateInterval?
    public private(set) var dateField: DateField = .modified
    public private(set) var sizeBytes: Int64?
    public private(set) var larger = false
    private var folderPrefix: String?
    private var timeZone: TimeZone
    public var created: Bool { dateField == .created }
    public var active: Bool { !chips.isEmpty }
    public var suggestedWeek: String? {
        guard interval == nil else { return nil }
        return ["上週", "上周"].first { text.hasPrefix($0) && text.count > $0.count }
    }

    private static let kinds: [(String, Set<String>)] = [
        ("powerpoint", ["ppt","pptx","pps","ppsx","pptm","pot","potx"]),
        ("簡報", ["ppt","pptx","pps","ppsx","pptm","pot","potx","key"]),
        ("ppt", ["ppt","pptx","pps","ppsx","pptm","pot","potx"]),
        ("word", ["doc","docx","docm"]), ("excel", ["xls","xlsx","xlsm","xlsb","xltx","xltm"]),
        ("pdf", ["pdf"]), ("影片", FileCatalog.videoExtensions), ("視頻", FileCatalog.videoExtensions),
        ("圖片", VisionTextRecognizer.imageExtensions.union(["gif","avif"])),
        ("照片", VisionTextRecognizer.imageExtensions.union(["gif","avif"]))
    ]
    private static let datePattern = try! NSRegularExpression(pattern:
        #"^((?:去年|今年|前年|[0-9]{4}\s*年)(?:\s*([一二三四五六七八九十0-9]{1,3})\s*月)?|最近\s*([一二兩三四五六七八九十0-9]{1,3})\s*(天|日|週|周|個月)|上週|上周|本週|本周|昨天|今天|上個月|上月|本月)\s*(修改|更新|建立|創建|拍攝|下載)?的"#)
    private static let sizePattern = try! NSRegularExpression(pattern:
        #"^(超過|大於|小於|少於)\s*([0-9]{1,9}(?:\.[0-9]{1,3})?)\s*(kb|mb|gb|tb|b)\s*的"#)
    private static func number(_ word: String) -> Int? {
        if let integer = Int(word) { return integer }
        let digits = ["一":1, "二":2, "兩":2, "三":3, "四":4, "五":5, "六":6, "七":7, "八":8, "九":9]
        let parts = word.components(separatedBy: "十")
        if parts.count == 1 { return digits[word] }
        guard parts.count == 2, let tens = parts[0].isEmpty ? 1 : digits[parts[0]],
              let ones = parts[1].isEmpty ? 0 : digits[parts[1]] else { return nil }
        return tens * 10 + ones
    }
    private static func range(_ period: String, month: String, amount: String, unit: String,
                              now: Date, calendar: Calendar) -> DateInterval? {
        if !amount.isEmpty {
            guard let count = number(amount), (1...365).contains(count) else { return nil }
            let component: Calendar.Component = unit == "個月" ? .month : ["週", "周"].contains(unit) ? .weekOfYear : .day
            guard let start = calendar.date(byAdding: component, value: -count, to: now) else { return nil }
            return DateInterval(start: start, end: now)
        }
        if period.contains("年") {
            let base = calendar.component(.year, from: now)
            let year = period.hasPrefix("去年") ? base-1 : period.hasPrefix("前年") ? base-2 : period.hasPrefix("今年") ? base : Int(period.prefix(4))
            guard let year, (1000...9999).contains(year), let value = month.isEmpty ? 1 : number(month),
                  (1...12).contains(value), let date = calendar.date(from: DateComponents(year: year, month: value, day: 1)) else { return nil }
            return calendar.dateInterval(of: month.isEmpty ? .year : .month, for: date)
        }
        let component: Calendar.Component = period.contains("月") ? .month : period.hasSuffix("天") ? .day : .weekOfYear
        let offset = period.hasPrefix("上") || period == "昨天" ? -1 : 0
        guard let date = calendar.date(byAdding: component, value: offset, to: now) else { return nil }
        return calendar.dateInterval(of: component, for: date)
    }
    private mutating func setFolder(_ scope: CommonSearchFolder) {
        folder = scope; folderPrefix = scope.url.standardizedFileURL.path + "/"
    }

    public init(_ raw: String, now: Date = Date(), calendar: Calendar = .current) {
        text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        timeZone = calendar.timeZone
        guard !text.isEmpty, text.count <= 200 else { return }
        var calendar = calendar
        calendar.firstWeekday = 2
        // A complete filename (including a suffix) is literal unless explicitly separated.
        if !text.contains(where: \.isWhitespace), !(text as NSString).pathExtension.isEmpty,
           (text as NSString).pathExtension.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) { return }
        if let split = text.range(of: "但排除", options: .backwards) {
            let excluded = text[split.upperBound...].trimmingCharacters(in: .whitespaces)
            let head = text[..<split.lowerBound].trimmingCharacters(in: .whitespaces)
            if !excluded.isEmpty, !head.isEmpty, head != "包含" {
                let token = ChineseSearch.traditional(excluded).lowercased()
                if let type = Self.kinds.first(where: { $0.0 == token }) { excludedExtensions = type.1 }
                else { excludedKeyword = ChineseSearch.normalized(excluded) }
                chips.append(Chip(kind: .excluded, phrase: String(text[split.lowerBound...])))
                text = head.hasPrefix("包含") ? String(head.dropFirst(2)) : head
            }
        }
        while !text.isEmpty {
            let original = text
            let normalized = ChineseSearch.traditional(original).lowercased()
            let full = NSRange(normalized.startIndex..., in: normalized)
            func part(_ match: NSTextCheckingResult, _ i: Int) -> String {
                Range(match.range(at: i), in: normalized).map { String(normalized[$0]) } ?? ""
            }
            var length = 0
            var kind: Kind?
            if folder == nil {
                for scope in CommonSearchFolder.allCases {
                    let names = [scope.title + "資料夾", scope.title + "文件夾"]
                    let suffixes = ["裡面的", "裏面的", "裡的", "裏的", "里的", "中的", "的"]
                    let options = names.flatMap { name in suffixes.map { name + $0 } } + [scope.title + "上的", scope.title + "裡的", scope.title + "中的"]
                    if let phrase = options.first(where: normalized.hasPrefix) {
                        setFolder(scope); kind = .folder; length = phrase.count; break
                    }
                }
            }
            if kind == nil, interval == nil, let match = Self.datePattern.firstMatch(in: normalized, range: full),
               let range = Self.range(part(match, 1), month: part(match, 2), amount: part(match, 3), unit: part(match, 4), now: now, calendar: calendar) {
                let field = part(match, 5)
                if field == "下載" && folder != nil { break }
                interval = range
                if field == "下載" { setFolder(.downloads) }
                dateField = field == "拍攝" ? .captured : ["建立","創建","下載"].contains(field) ? .created : .modified
                kind = .date; length = part(match, 0).count
            }
            if kind == nil, sizeBytes == nil, let match = Self.sizePattern.firstMatch(in: normalized, range: full),
               let number = Double(part(match, 2)), let factor = ["b":1.0, "kb":1e3, "mb":1e6, "gb":1e9, "tb":1e12][part(match, 3)],
               number * factor < Double(Int64.max) {
                sizeBytes = Int64(number * factor)
                larger = ["超過","大於"].contains(part(match, 1))
                kind = .size; length = part(match, 0).count
            }
            if kind == nil && extensions.isEmpty {
                for (name, exts) in Self.kinds where normalized.hasPrefix(name) {
                    let tail = normalized.dropFirst(name.count)
                    let suffix = tail.trimmingCharacters(in: .whitespaces)
                    if ["檔案", "文件"].contains(suffix) {
                        extensions = exts; kind = .type; length = original.count; break
                    }
                    if tail.first?.isWhitespace == true || (tail.isEmpty && active) {
                        extensions = exts; kind = .type; length = name.count; break
                    }
                }
            }
            guard let kind else { break }
            chips.append(Chip(kind: kind, phrase: String(original.prefix(length))))
            text = String(original.dropFirst(length)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Allow noun suffixes after a scope, e.g. 今年三月的教會簡報, without
        // stealing ordinary literal titles like 教會簡報 when no scope is present.
        if active && extensions.isEmpty && !text.isEmpty {
            let normalized = ChineseSearch.traditional(text).lowercased()
            if let (name, exts) = Self.kinds.first(where: { normalized.hasSuffix($0.0) }) {
                let head = text.dropLast(name.count)
                if !name.first!.isASCII || head.last?.isWhitespace == true {
                    chips.append(Chip(kind: .type, phrase: String(text.suffix(name.count))))
                    text = head.trimmingCharacters(in: .whitespaces)
                    extensions = exts
                }
            }
        }
    }
    public func removing(_ kind: Kind) -> String { replacing(kind, with: "") }
    public func replacing(_ kind: Kind, with replacement: String) -> String {
        let kept = chips.filter { $0.kind != kind }
        var parts = kept.filter { $0.kind != .excluded }.map(\.phrase)
        if kind != .excluded, !replacement.isEmpty { parts.append(replacement) }
        if parts.count == 1, (kept.first(where: { $0.kind == .type }) != nil || (kind == .type && !replacement.isEmpty)), text.isEmpty,
           !["檔案","文件","档案"].contains(where: parts[0].hasSuffix) { parts[0] += "檔案" }
        if !text.isEmpty { parts.append(text) }
        if kind == .excluded {
            if !replacement.isEmpty { parts.append(replacement) }
        } else if let last = kept.first(where: { $0.kind == .excluded }) { parts.append(last.phrase) }
        return parts.joined(separator: " ")
    }

    public func accepts(_ url: URL) -> Bool {
        if let folderPrefix, !url.path.hasPrefix(folderPrefix) { return false }
        let ext = url.pathExtension.lowercased()
        if !extensions.isEmpty && !extensions.contains(ext) || excludedExtensions.contains(ext) { return false }
        if let excludedKeyword, ChineseSearch.normalized(url.lastPathComponent).contains(excludedKeyword) { return false }
        if let sizeBytes {
            guard let value = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  larger ? value > sizeBytes : value < sizeBytes else { return false }
        }
        if let interval {
            let date: Date?
            if dateField == .captured {
                guard VisionTextRecognizer.imageExtensions.contains(ext) else { return false }
                date = Self.captureDate(url, timeZone: timeZone)
            } else {
                let key: URLResourceKey = created ? .creationDateKey : .contentModificationDateKey
                guard let values = try? url.resourceValues(forKeys: [key]) else { return false }
                date = created ? values.creationDate : values.contentModificationDate
            }
            guard let date, date >= interval.start && date < interval.end else { return false }
        }
        return true
    }
    private static func captureDate(_ url: URL, timeZone: TimeZone) -> Date? {
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              !CloudFileAvailability.needsDownload(isUbiquitous: values.isUbiquitousItem == true, status: values.ubiquitousItemDownloadingStatus),
              let image = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let metadata = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any],
              let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let original = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let offset = exif["OffsetTimeOriginal"] as? String {
            formatter.dateFormat += "XXXXX"
            return formatter.date(from: original + offset)
        }
        return formatter.date(from: original)
    }
}
