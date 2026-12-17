import Foundation
import HanSearchCore

extension ChineseSearchTests {
    func testMediaEvidence() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let docs = root.appendingPathComponent("docs"), package = root.appendingPathComponent("package")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ value: String) throws {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try value.write(to: file, atomically: true, encoding: .utf8)
        }
        try write("docs/recording.srt","1\r\n00:00:01,050 --> 00:00:03,999\r\n歡迎\r\n\r\n2\r\n01:02:03,456 --> 01:02:06,000\r\n<i>盼望</i>與\r\n信心\r\n")
        try write("docs/recording.mov","synthetic pair, no playback")
        try write("docs/captions.vtt","WEBVTT\n\nNOTE private comment\nskip this\n\nchapter\n01:04.234 --> 01:05.777 align:left\n<v speaker>软体工程\n\n01:04.234 --> 00:05.777\n不要索引\n")
        try write("docs/equipment.txt","DL‑32")
        try write("input.txt","第一段\n設備配置測試\n第三段")
        _ = try ProcessRunner.run("/usr/bin/textutil", ["-convert","docx","-output",docs.appendingPathComponent("word.docx").path,root.appendingPathComponent("input.txt").path])
        try write("package/ppt/presentation.xml",#"<p:presentation xmlns:p="p" xmlns:r="r"><p:sldIdLst><p:sldId id="42" r:id="r2"/><p:sldId id="44" r:id="r1"/></p:sldIdLst></p:presentation>"#)
        try write("package/ppt/_rels/presentation.xml.rels",#"<Relationships><Relationship Id="r1" Target="slides/slide1.xml"/><Relationship Id="r2" Target="slides/slide2.xml"/></Relationships>"#)
        try write("package/ppt/slides/_rels/slide2.xml.rels",#"<Relationships><Relationship Id="n1" Target="../notesSlides/notesSlide7.xml"/></Relationships>"#)
        try write("package/ppt/slides/slide2.xml","<sld><p><t>第一張</t></p></sld>")
        try write("package/ppt/slides/slide1.xml","<sld><p><t>第二張</t></p></sld>")
        try write("package/ppt/notesSlides/notesSlide7.xml","<notes><p><t>講員提醒</t></p></notes>")
        _ = try ProcessRunner.run("/usr/bin/ditto",["-c","-k",package.path,docs.appendingPathComponent("slides.pptx").path])
        let index = PersistentDocumentIndex(databaseURL: root.appendingPathComponent("idx/db.sqlite"), ocrEnabled: false)
        _ = try index.synchronize(roots: [docs])
        func item(_ term: String) throws -> SearchItem? { try index.search(query: term, roots: [docs], mode: .contents).items.first }
        let srt = try item("盼望"), vtt = try item("軟體工程"), word = try item("配置")
        precondition(srt?.location == .subtitle(milliseconds: 3723456, video: docs.appendingPathComponent("recording.mov")))
        precondition(srt?.location?.timecode == "01:02:03.456" && srt?.excerpt.contains("歡迎") == false)
        precondition(vtt?.location == .subtitle(milliseconds: 64234, video: nil))
        precondition(word?.location == .paragraph(2) && word?.excerpt == "設備配置測試")
        for term in ["private comment","不要索引","01:04.234","DL32X"] {
            let none = try item(term); precondition(none == nil)
        }
        for (term, expected) in [("第一张", DocumentLocation.slide(number: 1, notes: false)),("第二張", .slide(number: 2, notes: false)),("讲员提醒", .slide(number: 1, notes: true))] {
            let actual = try item(term); precondition(actual?.location == expected, term)
        }
        let model = try item("DL32")
        precondition(model?.url.lastPathComponent == "equipment.txt")
        let second = try index.synchronize(roots: [docs])
        precondition(second.reused >= 5)
        // Emulate the previous v2 schema on this disposable index. An
        // upgrade must support immediate reads before the first refresh.
        _ = try ProcessRunner.run("/usr/bin/sqlite3", [root.appendingPathComponent("idx/db.sqlite").path,
            "ALTER TABLE documents DROP COLUMN anchors; UPDATE documents SET extraction=0 WHERE extraction=3;"])
        let beforeMigration = try item("配置")
        precondition(beforeMigration?.url.lastPathComponent == "word.docx")
        let migration = try index.synchronize(roots: [docs])
        let migrated = try item("盼望"), notes = try item("講員提醒")
        precondition(migration.reused >= 2 && migrated?.location == srt?.location && notes?.location == .slide(number: 1, notes: true))
        try index.retain(roots: [])
        let after = try item("盼望")
        precondition(after == nil)
        print("PASS: reordered slides and linked speaker notes, DOCX paragraph, SRT/VTT offsets, paired and missing media, Unicode model, v2 migration, reuse and removal")
    }
}
