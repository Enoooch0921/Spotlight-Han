import Foundation

/// Each search inherits an immutable dictionary. User rules stay local to this query/store.
public struct SearchLexicon: Sendable {
    public struct Pair: Codable, Hashable, Sendable {
        public let first: String
        public let second: String
        public init?(_ left: String, _ right: String) {
            let values = [left, right].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard values.allSatisfy({ (2...32).contains($0.count) && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }),
                  ChineseSearch.normalized(values[0]) != ChineseSearch.normalized(values[1]) else { return nil }
            first = values[0]; second = values[1]
        }
    }

    @TaskLocal public static var current = SearchLexicon()
    private let rules: [(String, String)]
    public init(pairs: [Pair] = []) {
        rules = pairs.prefix(200).compactMap { Pair($0.first, $0.second) }.flatMap { pair in
            let a = ChineseSearch.normalized(pair.first), b = ChineseSearch.normalized(pair.second)
            return [(a,b), (b,a)]
        }.sorted { $0.0.count > $1.0.count }
    }

    private static let common: [(String, String)] = [
        ("影片","視頻"), ("資料夾","文件夾"), ("記錄","紀錄"), ("網路","網絡"),
        ("記憶體","內存"), ("硬碟","硬盤"), ("鍵盤快速鍵","快捷鍵"), ("伺服器","服務器"),
        ("電子郵件","電子郵箱"), ("螢幕","屏幕"), ("晶片","芯片"), ("網際網路","互聯網"),
        ("程式碼","代碼"), ("音訊","音頻"), ("數位","數碼"), ("使用者","用戶")
    ].flatMap { pair in
        let a = ChineseSearch.normalized(pair.0), b = ChineseSearch.normalized(pair.1)
        return [(a,b), (b,a)]
    }.sorted { $0.0.count > $1.0.count }

    private static let corrections: [(String, String)] = [
        ("復活結","復活節"), ("復活捷","復活節"), ("聖誕結","聖誕節"), ("感恩結","感恩節"),
        ("會意記錄","會議記錄"), ("主日講張","主日講章"), ("報價丹","報價單"),
        ("連絡人","聯絡人"), ("聯落人","聯絡人"), ("行是曆","行事曆"), ("備忘路","備忘錄"),
        ("計劃書","計畫書"), ("投引機","投影機"), ("檔安","檔案"), ("剪接軟提","剪接軟體"),
        ("音響設被","音響設備"), ("資料夾夾","資料夾"), ("週抱","週報"), ("信仰告白書書","信仰告白書")
    ].map { (ChineseSearch.normalized($0.0), ChineseSearch.normalized($0.1)) }

    // Bounded spelling vocabulary for non-App sources. App titles are checked directly as well.
    private static let english = "final cut logic pro photoshop illustrator premiere keynote numbers pages safari calculator terminal finder notes microsoft office word excel powerpoint outlook calendar chrome firefox preview music garageband capture camera project presentation report meeting invoice document download backup video audio manual spotlight settings davinci resolve compressor contacts password shortcuts".split(separator: " ").map(String.init)

    public func alternatives(for query: String) -> [SearchSupplement] {
        let text = ChineseSearch.normalized(String(query.prefix(200))).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        var output = TaiwanVocabulary.alternatives(for: text)
        var seen = Set(output.map(\.query) + [text])
        func add(_ value: String, _ kind: SearchSupplement.Kind) {
            guard output.count < 7, value.count <= 200, seen.insert(value).inserted else { return }
            output.append(SearchSupplement(kind: kind, query: value))
        }
        func expand(_ rules: [(String, String)], _ kind: SearchSupplement.Kind) {
            for (word, replacement) in rules where output.count < 7 {
                guard let range = text.range(of: word, options: .literal) else { continue }
                if word.first?.isASCII == true, range.lowerBound > text.startIndex,
                   text[text.index(before: range.lowerBound)].isASCII && text[text.index(before: range.lowerBound)].isLetter { continue }
                if word.last?.isASCII == true, range.upperBound < text.endIndex,
                   text[range.upperBound].isASCII && text[range.upperBound].isLetter { continue }
                add(text.replacingCharacters(in: range, with: replacement), kind)
            }
        }
        expand(rules, .custom)
        if !text.utf8.allSatisfy({ $0 < 128 }) {
            expand(Self.common, .taiwanVocabulary)
            expand(Self.corrections, .spelling)
        }
        let words = ChineseSearch.terms(text)
        if words.count <= 5 && !words.isEmpty && words.allSatisfy(Self.asciiWord) {
            for (index, word) in words.enumerated() where word.count >= 5 && !Self.english.contains(word) {
                for candidate in Self.english where Self.near(word, candidate) {
                    var corrected = words
                    corrected[index] = candidate
                    add(corrected.joined(separator: " "), .spelling)
                }
            }
        }
        return output
    }

    private static func asciiWord(_ text: String) -> Bool {
        (1...32).contains(text.utf8.count) && text.utf8.allSatisfy { (97...122).contains($0) }
    }

    /// Single edit or adjacent transposition. Keep the first character as an anchor.
    static func near(_ lhs: String, _ rhs: String) -> Bool {
        guard lhs != rhs, lhs.utf8.first == rhs.utf8.first, min(lhs.utf8.count, rhs.utf8.count) >= 4,
              abs(lhs.utf8.count - rhs.utf8.count) <= 1 else { return false }
        let a = Array(lhs.utf8), b = Array(rhs.utf8)
        let n = min(a.count, b.count)
        var i = 0
        while i < n, a[i] == b[i] { i += 1 }
        if a.count != b.count {
            let longer = a.count > b.count ? a : b, shorter = a.count > b.count ? b : a
            return longer.dropFirst(i+1).elementsEqual(shorter.dropFirst(i))
        }
        guard i < n else { return false }
        if a.dropFirst(i+1).elementsEqual(b.dropFirst(i+1)) { return true }
        return i+1 < n && a[i] == b[i+1] && b[i] == a[i+1] && a.dropFirst(i+2).elementsEqual(b.dropFirst(i+2))
    }

    public struct TitleQuery: Sendable {
        let latin: [String]
        let han: String
        let sound: String
        public init(_ query: String) {
            let folded = ChineseSearch.normalized(query)
            let words = ChineseSearch.terms(folded)
            latin = words.count <= 4 && words.contains(where: { $0.utf8.count >= 5 }) && words.allSatisfy(asciiWord) ? words : []
            han = (3...12).contains(folded.count) && folded.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) }) ? folded : ""
            sound = han.isEmpty ? "" : PhoneticSearch(han).pinyin
        }
        public func correction(for title: String, phonetics: PhoneticSearch, allowEnglish: Bool = true) -> SearchSupplement? {
            if !sound.isEmpty, phonetics.pinyin.hasPrefix(sound) {
                let original = String(title.prefix(han.count))
                let candidate = ChineseSearch.normalized(original)
                if candidate.count == han.count && zip(candidate, han).filter({ $0 != $1 }).count == 1 &&
                    PhoneticSearch(candidate).pinyin == sound {
                    return SearchSupplement(kind: .homophone, query: original)
                }
            }
            guard allowEnglish, !latin.isEmpty, title.utf8.first.map({ $0 | 32 }) == latin[0].utf8.first else { return nil }
            let tokens = title.lowercased().split { !$0.isLetter }.prefix(latin.count).map(String.init)
            guard tokens.count == latin.count else { return nil }
            var edits = 0
            for (word, token) in zip(latin, tokens) where word != token {
                guard edits == 0, word.count >= 5, asciiWord(token), near(word, token) else { return nil }
                edits += 1
            }
            return edits == 1 ? SearchSupplement(kind: .spelling, query: tokens.joined(separator: " ")) : nil
        }
    }
}
