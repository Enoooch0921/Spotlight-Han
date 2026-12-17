import Foundation

public enum SearchMode: String, CaseIterable, Sendable {
    case all = "全部", apps = "App", names = "檔名", videos = "影片", contents = "文件內容"
    case notes = "備忘錄", contacts = "聯絡人", calendar = "行事曆", mail = "郵件", shortcuts = "捷徑", clipboard = "剪貼板"
    case reminders = "提醒事項", alarms = "鬧鐘"
}

public enum ChineseSearch {
    public static func simplified(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
    }

    public static func traditional(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text
    }

    public static func normalized(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 128 }) { return text.lowercased() }
        return simplified(text.precomposedStringWithCompatibilityMapping).lowercased()
    }

    public static func variants(_ text: String) -> [String] {
        let candidates = [text, simplified(text), traditional(text), traditional(simplified(text))]
        var seen = Set<String>()
        return candidates.filter { seen.insert($0).inserted }
    }

    /// Bounded script combinations also find titles/body text that mix scripts.
    public static func indexedVariants(_ text: String) -> [String] {
        if text.utf8.allSatisfy({ $0 < 128 }) { return [text] }
        let alternatives: [Character: String] = ["发": "發髮", "后": "後后", "里": "裡裏里", "台": "臺檯颱台", "干": "乾幹干", "钟": "鐘鍾", "面": "面麵", "复": "復複", "只": "只隻", "谷": "谷穀", "斗": "斗鬥", "余": "余餘", "制": "制製", "系": "系係繫", "松": "松鬆", "板": "板闆"]
        var combinations = [""]
        for character in text {
            let original = String(character), folded = simplified(original)
            var choices = variants(original)
            if folded.count == 1, let values = alternatives[Character(folded)] {
                choices += values.map(String.init).filter { simplified($0) == folded }
            }
            choices = Array(Set(choices)).sorted()
            if combinations.count * choices.count > 60 { break }
            combinations = combinations.flatMap { prefix in choices.map { prefix + $0 } }
        }
        let full = combinations.filter { $0.count == text.count }
        var seen = Set<String>()
        return (variants(text) + full).filter { seen.insert($0).inserted }
    }

    /// App names commonly omit word separators when typed into a launcher.
    public static func applicationKey(_ text: String) -> String {
        compactKey(normalized: normalized(text))
    }

    static func compactKey(normalized: String) -> String {
        normalized.filter { !$0.isWhitespace && !"-_.".contains($0) }
    }

    public static func terms(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Keep periods in filenames, apostrophes and programming language names
    /// intact. Split CJK/Latin joins and typographic separators in free text.
    static func matchingTerms(_ folded: String) -> [String] {
        let ordinary = terms(folded)
        guard folded.utf8.count <= 1200 else { return ordinary }
        var words = [String]()
        for word in ordinary {
            var start = word.startIndex
            var previousHan: Bool?
            for i in word.indices {
                let c = word[i]
                if "-_—–‐‑·・，,、。:：()「」【】".contains(c) {
                    if start < i { words.append(String(word[start..<i])) }
                    start = word.index(after: i); previousHan = nil
                    continue
                }
                let han = c.unicodeScalars.first.map { (0x3400...0x9fff).contains($0.value) } ?? false
                if let previousHan, previousHan != han, start < i, c.isLetter || c.isNumber {
                    words.append(String(word[start..<i])); start = i
                }
                previousHan = han || c.isASCII && (c.isLetter || c.isNumber) ? han : nil
            }
            if start < word.endIndex { words.append(String(word[start...])) }
        }
        return words.isEmpty || words.count > 16 ? ordinary : words
    }

    /// Amortize Foundation's transform setup across short, independent titles.
    /// A control delimiter breaks linguistic context. Unexpected output falls
    /// back to per-title conversion, including any literal delimiter in a name.
    static func normalizeTitles(_ names: [String]) -> [String] {
        guard names.count > 1 else { return names.map(normalized) }
        var output = [String]()
        output.reserveCapacity(names.count)
        for i in stride(from: 0, to: names.count, by: 128) {
            let group = names[i..<min(names.count, i+128)]
            let joined = group.joined(separator: "\u{1F}")
            let parts = normalized(joined).split(separator: "\u{1F}", omittingEmptySubsequences: false)
            if parts.count == group.count { output.append(contentsOf: parts.map(String.init)) }
            else { output.append(contentsOf: group.map(normalized)) }
        }
        return output
    }

    public static func matches(_ text: String, query: String) -> Bool {
        let needle = terms(normalized(query))
        let haystack = normalized(text)
        return !needle.isEmpty && needle.allSatisfy { haystack.contains($0) }
    }

    // Values are data in Spotlight's query grammar, never shell commands.
    public static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "\\*")
            .replacingOccurrences(of: "?", with: "\\?")
    }

    public static func predicate(_ text: String, mode: SearchMode) -> String {
        let fields: [String]
        switch mode {
        case .contents: fields = ["kMDItemTextContent"]
        case .apps, .names, .videos: fields = ["kMDItemDisplayName", "kMDItemFSName"]
        default: fields = ["kMDItemDisplayName", "kMDItemFSName", "kMDItemTextContent"]
        }
        let clauses = terms(text).map { term in
            "(" + (mode == .contents ? indexedVariants(term) : variants(term)).flatMap { variant in
                fields.map { "\($0) == \"*\(escape(variant))*\"cd" }
            }.joined(separator: " || ") + ")"
        }
        guard !clauses.isEmpty else { return "kMDItemFSName == \"\"" }
        var predicate = clauses.joined(separator: " && ")
        if mode == .apps {
            predicate = "(\(predicate)) && kMDItemContentTypeTree == \"com.apple.application-bundle\""
        }
        return predicate
    }

}
