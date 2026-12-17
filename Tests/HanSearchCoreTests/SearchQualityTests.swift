import Foundation
import HanSearchCore

extension ChineseSearchTests {
    func testSearchQuality() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var cases = Set<String>()
        func expect(_ id: String, _ value: @autoclosure () -> Bool) {
            guard cases.insert(id).inserted, value() else {
                FileHandle.standardError.write(Data("FAILED search case \(id)\n".utf8))
                preconditionFailure(id)
            }
        }
        func entry(_ title: String) -> CatalogEntry { CatalogEntry(url: root.appendingPathComponent(title)) }
        let wording = [("軟體","软件"), ("硬體","硬件"), ("隨身碟","U盘"), ("列印","打印"), ("滑鼠","鼠标"),
                       ("印表機","打印机"), ("資料夾","文件夹"), ("影片","视频"), ("記錄","纪录"), ("網路","网络"),
                       ("記憶體","内存"), ("硬碟","硬盘"), ("伺服器","服务器"), ("螢幕","屏幕"), ("晶片","芯片"),
                       ("使用者","用户"), ("音訊","音频"), ("數位","数码"), ("程式碼","代码"), ("網際網路","互联网")]
        for (a, b) in wording {
            for (query, other) in [(a,b), (b,a)] {
                let primary = entry(query + "-2026.txt"), related = entry(other + "-2026.txt")
                let wrong = entry(other + "-2025.txt")
                let hits = FileCatalog.search([wrong, related, primary], query: query + " 2026", mode: .names)
                expect("files-\(query)", hits.map(\.id) == [primary.path, related.path] && hits.last?.supplement?.kind == .taiwanVocabulary)
                let doc = IndexedDocument(url: root.appendingPathComponent("data.txt"), text: "關鍵字 \(other) 更新")
                expect("body-\(query)", doc.match(query: query + " 更新", mode: .contents)?.excerpt.contains(other) == true)
                expect("missing-term-\(query)", doc.match(query: query + " 財務", mode: .contents) == nil)
                let note = PersonalRecord(id: "note", title: "使用說明", subtitle: "", text: "備份 \(other)", symbol: "note", mode: .notes, action: .details(""))
                expect("personal-\(query)", note.result(query: query, mode: .notes)?.supplement != nil)
                expect("rank-\(query)", SearchService.merge(hits.reversed(), query: query).map(\.id) == [primary.path, related.path])
            }
        }
        for (key, number) in [("DL","32"), ("X","32"), ("M","32"), ("ATEM","4"), ("FX","30"), ("EOS","90"),
                               ("A","7"), ("RX","100"), ("iPhone","17"), ("USB","3"), ("HDMI","2"), ("RTX","5090")] {
            let model = key + number
            for separator in ["", " ", "-", "_", ".", "–"] {
                let target = key + separator + number
                expect("model-\(target)", ModelSearch.matches("器材 \(target) 使用說明", query: model))
                expect("model-long-\(target)", !ModelSearch.matches(target + "0", query: model))
            }
            expect("prefix-\(model)", !ModelSearch.matches("bad" + model, query: model))
        }
        for (query, title) in [("復活結","復活節"), ("聖誕結","聖誕節"), ("行是曆","行事曆"), ("備忘路","備忘錄"),
                               ("Fianl Cut","Final Cut Pro"), ("Phottoshop","Photoshop"), ("Calclator","Calculator"),
                               ("Microsfot Office","Microsoft Office"), ("AirDropp","AirDrop"), ("Sptolight","Spotlight Han")] {
            let app = InstalledApplication(url: root.appendingPathComponent(title + ".app"), name: title)
            expect("correction-\(query)", app.supplement(for: query)?.kind == .spelling)
            expect("negative-\(query)", !app.matches(query + " Missing"))
            let hits = FileCatalog.search([entry(title + ".txt")], query: query, mode: .names)
            expect("corrected-file-\(query)", hits.count == 1 && hits[0].supplement != nil)
        }
        for value in ["ＤＬ３２", "ＤＬ－３２", "ＤＬ ３２"] {
            expect("width-\(value)", ModelSearch.matches("ＤＬ－３２ 手冊", query: value))
        }
        let name = entry("主日崇拜.pdf")
        expect("homophone-title", FileCatalog.search([name], query: "主日崇敗", mode: .names).first?.supplement?.kind == .homophone)
        expect("short-guard", FileCatalog.search([name], query: "煮日", mode: .names).isEmpty)
        let pair = SearchLexicon.Pair("敬拜團", "Worship Team")!
        let lexicon = SearchLexicon(pairs: [pair])
        SearchLexicon.$current.withValue(lexicon) {
            let team = entry("Worship Team.pdf")
            let hits = FileCatalog.search([team], query: "敬拜團", mode: .names)
            expect("custom-pair", hits.first?.supplement?.kind == .custom)
            expect("custom-reverse", FileCatalog.search([entry("敬拜團.txt")], query: "worship team", mode: .names).count == 1)
        }
        expect("custom-isolated", SearchLexicon.current.alternatives(for: "敬拜團").isEmpty)
        for term in ["主日Final Cut", "主日・Final—Cut", "主日，Ｆｉｎａｌ－Ｃｕｔ", "主日_Final Cut"] {
            let title = "主日 Final-Cut 剪輯"
            let file = entry(title)
            expect("mixed-file-\(term)", FileCatalog.search([file], query: term, mode: .names).count == 1)
            expect("mixed-highlight-\(term)", SearchHighlight.ranges(in: title, query: term).count >= 2)
            expect("mixed-absent-\(term)", FileCatalog.search([entry("主日 Final 剪輯")], query: term, mode: .names).isEmpty)
        }
        let traditional = SearchItem(url: root.appendingPathComponent("Z"), name: "軟體", source: "檔名")
        let simplified = SearchItem(url: root.appendingPathComponent("A"), name: "软件", source: "檔名")
        expect("script-raw-before-folded", SearchService.merge([simplified, traditional], query: "軟體").first == traditional)
        let ties = ["中文É", "中文E\u{301}a", "中文abc", "中文Ａ", "中文中", "中文🙂"].map { entry($0) }
        let sorted = ties.map(\.path).sorted()
        let tied = FileCatalog.search(ties, query: "中文", mode: .names)
        expect("canonical-path-file-order", tied.map(\.id) == sorted)
        expect("canonical-path-merge-order", SearchService.merge(Array(tied.reversed()), query: "中文").map(\.id) == sorted)
        // Match the old NFC byte order, including prefix ties. The sort key
        // must never replace a decomposed name in a filesystem action.
        let prefix = "資料" + String(repeating: "錄音", count: 20)
        let longEntries = ["éa", "é", "E\u{301}Z", "Ａ", "a", "ab", "📁", "一"].map { entry(prefix + $0) }
        let expectedPaths = longEntries.map(\.path).sorted {
            $0.precomposedStringWithCanonicalMapping.utf8.lexicographicallyPrecedes($1.precomposedStringWithCanonicalMapping.utf8)
        }.map { Array($0.utf8) }
        let ordered = FileCatalog.search(longEntries, query: "資料", mode: .names)
        expect("long-path-prefix-order", ordered.map { Array($0.id.utf8) } == expectedPaths)
        expect("long-path-merge-order", SearchService.merge(ordered.reversed(), query: "資料").map { Array($0.id.utf8) } == expectedPaths)
        expect("long-path-original-bytes", ordered.allSatisfy { $0.url.path.utf8.elementsEqual($0.id.utf8) })
        let appearance = "quick:system-settings:com.apple.Appearance-Settings.extension"
        for term in ["主", "題", "题", "深"] {
            expect("no-single-alias-pane-\(term)", !QuickProvider.results(query: term).contains { $0.id == appearance })
        }
        for term in ["主題", "主题", "外", "深色", "主設定", "系統設定主"] {
            expect("explicit-pane-\(term)", QuickProvider.results(query: term).contains { $0.id == appearance })
        }
        expect("single-alias-apps", SystemSettingsCatalog.results(query: "主").contains { $0.id == appearance })
        let dense = (0..<4123).map { entry("測試\(($0 * 127) % 4123)") } + [entry("測試")]
        let best = FileCatalog.search(dense, query: "測試", mode: .names)
        expect("dense-late-exact", best.first?.name == "測試" && best.count == 2000)
        expect("dense-stable-cut", best.dropFirst().map(\.id) == Array(dense.dropLast().map(\.path).sorted().prefix(1999)))
        precondition(cases.count >= 200)
        print("PASS: \(cases.count) unique quality cases including bilingual results, hierarchy, spelling, sound, model boundaries, exclusions and isolated user synonyms")
    }
}
