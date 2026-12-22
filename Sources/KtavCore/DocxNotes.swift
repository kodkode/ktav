import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

extension DocxWriter {
    func addNoteParts(_ ctx: Context) {
        for kind in DocNote.Kind.allCases {
            guard let bodies = ctx.notes[kind], !bodies.isEmpty else { continue }
            let name = kind.rawValue
            let part = name + "s"
            var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:\(part) xmlns:w=\"\(Self.wNS)\">"
            for (id, type) in [(-1, "separator"), (0, "continuationSeparator")] {
                xml += "<w:\(name) w:type=\"\(type)\" w:id=\"\(id)\"><w:p><w:r><w:\(type)/></w:r></w:p></w:\(name)>"
            }
            for (i, body) in bodies.enumerated() {
                let rtl = BidiDetector.firstStrongDirection(body) == .rightToLeft
                xml += "<w:\(name) w:id=\"\(i + 1)\"><w:p>"
                if rtl { xml += "<w:pPr><w:bidi/></w:pPr>" }
                xml += "<w:r><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr><w:\(name)Ref/></w:r><w:r><w:tab/></w:r>"
                var run = DocRun(body)
                run.fontSize = max(8, ctx.model.defaultFontSize - 2)
                xml += runXML(run, ctx, paragraphRTL: rtl, linkStyle: false)
                xml += "</w:p></w:\(name)>"
            }
            xml += "</w:\(part)>"
            _ = ctx.addRel(type: part, target: part + ".xml")
            ctx.relatedParts.append(.init(file: part + ".xml", xml: xml,
                contentType: "application/vnd.openxmlformats-officedocument.wordprocessingml.\(part)+xml"))
        }
    }
}

final class NoteReader: NSObject, XMLParserDelegate {
    let kind: DocNote.Kind
    var notes: [Int: String] = [:]
    private var id: Int?
    private var text = ""
    private var stack: [String] = []
    init(kind: DocNote.Kind) { self.kind = kind }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        guard stack.count < 64 else { parser.abortParsing(); return }
        let n = namespaceURI == DocxWriter.wNS ? elementName : ""
        stack.append(n)
        if n == kind.rawValue {
            id = a.first { $0.key.split(separator: ":").last == "id" }.flatMap { Int($0.value) }
            text = ""
        } else if id != nil {
            if n == "br" || (n == "p" && !text.isEmpty) { text += "\n" }
            if n == "tab" && !text.isEmpty { text += "\t" }
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if id != nil, stack.last == "t" { text += string }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if stack.popLast() == kind.rawValue, let id {
            if id >= 0, !text.isEmpty { notes[id] = text }
            self.id = nil
        }
    }
}
