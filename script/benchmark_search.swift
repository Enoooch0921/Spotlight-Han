import Foundation
import Darwin
import HanSearchCore

@main enum SearchBenchmark {
    static func measure(_ label: String, expected: Int, _ run: () throws -> Int) rethrows {
        var samples: [Double] = []
        var cpu: [Double] = []
        for i in 0...20 {
            let start = DispatchTime.now().uptimeNanoseconds, ticks = clock()
            let hits = try autoreleasepool(invoking: run)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            guard hits == expected else { fputs("\(label): \(hits), expected \(expected)\n", stderr); exit(1) }
            if i > 0 {
                samples.append(elapsed)
                cpu.append(Double(clock() - ticks) * 1000 / Double(CLOCKS_PER_SEC))
            }
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        samples.sort(); cpu.sort()
        print(String(format: "%@,%d,%.3f,%.3f,%.3f,%.1f", label, expected, (samples[9] + samples[10])/2,
                     samples[18], (cpu[9] + cpu[10])/2, Double(usage.ru_maxrss) / 1048576))
        fflush(stdout)
    }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let docs = root.appendingPathComponent("docs")
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        print("case,hits,median_ms,p95_ms,cpu_median_ms,process_peak_MiB")
        if CommandLine.arguments.contains("--scanned-paths") {
            // Build IDs through FileManager enumeration. Constructing paths from
            // string literals alone misses the bridged representation on macOS.
            for i in 0..<200 {
                let file = docs.appendingPathComponent("主日講章 \(i) · 信心與盼望.txt")
                try Data().write(to: file)
            }
            let entries = FileCatalog.scan(roots: [docs]).entries
            let items = FileCatalog.search(entries, query: "主日", mode: .names)
            let ids = items.map(\.id)
            measure("scanned-path-set-200", expected: 200) { Set(ids).count }
            measure("scanned-search-merge-200", expected: 200) {
                let hits = FileCatalog.search(entries, query: "主日", mode: .names)
                return SearchService.merge(hits, query: "主日").count
            }
            measure("scanned-single-han-200", expected: 200) {
                let hits = FileCatalog.search(entries, query: "主", mode: .names)
                return SearchService.merge(hits, query: "主").count
            }
            return
        }
        #if PREPARED_APPS
        if CommandLine.arguments.contains("--app-pipeline") {
            // Include hit materialization and merge, not just the predicate.
            let catalog = (0..<500).map { i in
                InstalledApplication(url: root.appendingPathComponent("Studio Tool \(i).app", isDirectory: true),
                                     name: i == 18 ? "計算機" : "影音工具 \(i)", bundleID: "fixture.tool.\(i)")
            }
            for (query, expected) in [("计算机", 1), ("影音工具", 200)] {
                measure("app-pipeline-500-\(expected)", expected: expected) {
                    let matches = SearchService.searchApplications(query: query, in: catalog)
                    return SearchService.merge(matches, query: query).count
                }
            }
            return
        }
        #endif
        let candidates = (0..<2000).map { i in
            SearchItem(url: root.appendingPathComponent("會議紀錄-\((i * 113) % 2000).pdf", isDirectory: false), source: "檔名")
        }
        for size in [200, 2000] {
            let batch = Array(candidates.prefix(size))
            measure("merge-\(size)", expected: 200) { SearchService.merge(batch, query: "會議").count }
        }
        let apps = (0..<500).map { i in
            InstalledApplication(url: root.appendingPathComponent("App\(i).app"), name: i == 21 ? "計算機" : "工具 \(i)")
        }
        #if PREPARED_APPS
        measure("app-match-500", expected: 1) {
            let query = ApplicationQuery("计算机")
            return apps.filter { $0.match(query) != nil }.count
        }
        #else
        let terms = ChineseSearch.terms(ChineseSearch.normalized("计算机"))
        measure("app-match-500", expected: 1) {
            apps.filter { $0.matches(terms: terms) }.count
        }
        #endif
        let notes = (0..<10000).map { PersonalRecord(id: String($0), title: "Fixture \($0)", subtitle: "", text: "一般筆記", symbol: "note", mode: .notes, action: .details("")) }
        try measure("notes-10000", expected: 0) {
            try PersonalRecord.search(notes, query: "特別聚會", mode: .all).count
        }
        for i in 0..<300 {
            let body = String(repeating: "範例文字", count: 40) + (i % 10 == 0 ? "教会活动" : "例行活動")
            try body.write(to: docs.appendingPathComponent("\(i).txt"), atomically: false, encoding: .utf8)
        }
        let index = PersistentDocumentIndex(databaseURL: root.appendingPathComponent("index/search.sqlite"))
        _ = try index.synchronize(roots: [docs])
        try measure("fulltext-300", expected: 30) {
            try index.search(query: "教會活動", roots: [docs], mode: .contents).items.count
        }
        // Decode unique paths in batches, exercising the same schema as the disk cache.
        var entries: [CatalogEntry] = []
        entries.reserveCapacity(500_000)
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        let templates = try ["會議紀錄", "一般資料", "Media", "專案報告"].map { name -> String in
            let item = CatalogEntry(url: root.appendingPathComponent(name + "-999999.txt", isDirectory: false))
            return String(decoding: try encoder.encode(item), as: UTF8.self)
        }
        for size in [100_000, 500_000] {
            while entries.count < size {
                let start = entries.count
                let rows = (start..<(start+1000)).map { i in
                    templates[i % 1000 == 0 ? 0 : i % 3 + 1].replacingOccurrences(of: "999999", with: String(i))
                }
                entries += try decoder.decode([CatalogEntry].self, from: Data(("[" + rows.joined(separator: ",") + "]").utf8))
            }
            measure("names-\(size)", expected: size/1000) {
                FileCatalog.search(entries, query: "会议纪录", mode: .names).count
            }
            measure("names-miss-\(size)", expected: 0) {
                FileCatalog.search(entries, query: "青少年營會", mode: .names).count
            }
        }
    }
}
