import Foundation

public enum PresentationText {
    public static func extract(_ url: URL, cancellation: ProcessCancellation? = nil) throws -> String {
        try located(url, cancellation: cancellation).text
    }

    static func located(_ url: URL, cancellation: ProcessCancellation?) throws -> LocatedText {
        // unzip -p concatenates in archive order. Bind each XML root to that
        // order, then resolve presentation order and notes via relationships.
        let list = try ProcessRunner.run("/usr/bin/unzip", ["-Z1", url.path], timeout: 10, cancellation: cancellation, outputLimit: 1_000_000)
        let pattern = #"^ppt/(presentation\.xml|_rels/presentation\.xml\.rels|slides/_rels/slide[0-9]+\.xml\.rels|(slides/slide[0-9]+|notesSlides/notesSlide[0-9]+|charts/chart[0-9]+|diagrams/data[0-9]+)\.xml)$"#
        let parts = String(decoding: list, as: UTF8.self).split(separator: "\n").map(String.init)
            .filter { $0.range(of: pattern, options: .regularExpression) != nil }
        guard !parts.isEmpty, parts.count <= 4002, Set(parts).count == parts.count else { throw DocumentReadReason.indexWorkLimit }
        let data = try ProcessRunner.run("/usr/bin/unzip", ["-p", url.path] + parts, timeout: 10, cancellation: cancellation, outputLimit: 8_000_000)
        guard let xml = String(data: data, encoding: .utf8),
              xml.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
              xml.range(of: "<!ENTITY", options: .caseInsensitive) == nil else { throw DocumentReadReason.readFailed }
        let body = xml.replacingOccurrences(of: #"<\?xml[^?]*\?>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{feff}", with: "")
        let parser = XMLParser(data: Data(("<han-root>" + body + "</han-root>").utf8))
        let delegate = SlideText(parts: parts, cancellation: cancellation)
        parser.delegate = delegate; parser.shouldProcessNamespaces = true; parser.shouldResolveExternalEntities = false
        let success = parser.parse()
        if cancellation?.isCancelled == true || Task.isCancelled { throw CancellationError() }
        guard success, delegate.index + 1 == parts.count else { throw DocumentReadReason.readFailed }
        return delegate.located()
    }
}

private final class SlideText: NSObject, XMLParserDelegate {
    let parts: [String], cancellation: ProcessCancellation?
    var index = -1
    private var depth = 0, reading = false, text = ""
    private var order = [String](), slides = [String:String](), notes = [String:String](), texts = [String:String]()
    init(parts: [String], cancellation: ProcessCancellation?) { self.parts = parts; self.cancellation = cancellation }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        if depth == 1 { index += 1; text = "" }
        depth += 1
        guard depth > 1 else { return }
        guard parts.indices.contains(index), cancellation?.isCancelled != true else { parser.abortParsing(); return }
        let path = parts[index]
        if path == "ppt/presentation.xml", elementName == "sldId",
           let id = attributes["r:id"] ?? attributes.first(where: { $0.key.hasSuffix(":id") })?.value { order.append(id) }
        if elementName == "Relationship", attributes["TargetMode"]?.lowercased() != "external",
           let id = attributes["Id"], let target = attributes["Target"] {
            let name = (target as NSString).lastPathComponent
            if path == "ppt/_rels/presentation.xml.rels", name.hasPrefix("slide") { slides[id] = name }
            if path.hasPrefix("ppt/slides/_rels/"), name.hasPrefix("notesSlide") {
                notes[name] = String((path as NSString).lastPathComponent.dropLast(5))
            }
        }
        reading = elementName == "t" || elementName == "v"
        if elementName == "br" { text += "\n" }
        if elementName == "tab" { text += "\t" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { if reading { text += string } }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { if reading { text += String(decoding: data, as: UTF8.self) } }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        depth -= 1
        if elementName == "t" || elementName == "v" { reading = false }
        if elementName == "v" || elementName == "p" { text += "\n" }
        if depth == 1 { texts[parts[index]] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    func located() -> LocatedText {
        var positions = [String:Int]()
        for (i, id) in order.enumerated() { if let name = slides[id] { positions[name] = i + 1 } }
        var result = LocatedText()
        for path in parts.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            guard let text = texts[path], !text.isEmpty else { continue }
            let name = (path as NSString).lastPathComponent
            let isNotes = path.hasPrefix("ppt/notesSlides/")
            let slide = isNotes ? notes[name] ?? name.replacingOccurrences(of: "notesSlide", with: "slide") : name
            let fallback = order.isEmpty && slide.hasPrefix("slide") ? Int(slide.filter(\.isNumber)) ?? 0 : 0
            let number = positions[slide] ?? fallback
            result.append(text, at: isNotes ? -number : number)
        }
        return result
    }
}
