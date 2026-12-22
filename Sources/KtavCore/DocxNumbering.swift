import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

extension DocxWriter {
    /// Emit one numbering definition per sequence, with its actual start number. A restart or
    /// a change of direction gets a new numId; consecutive items share one editable Word list.
    func numberingXML(_ ctx: Context) -> String {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:numbering xmlns:w=\"\(Self.wNS)\">"
        for sequence in ctx.numbering {
            let item = sequence.item
            let format: String
            switch item.kind {
            case .decimal: format = "decimal"
            case .hebrew: format = "hebrew1"
            case .bullet: format = "bullet"
            }
            let font = Self.esc(ctx.model.defaultFontFamily)
            let maximum = sequence.starts.keys.max() ?? 0
            let type = maximum == 0 ? "singleLevel" : "multilevel"
            xml += "<w:abstractNum w:abstractNumId=\"\(sequence.id)\"><w:multiLevelType w:val=\"\(type)\"/>"
            for depth in 0...maximum {
                let label = item.kind == .bullet ? Self.esc(item.bullet) : "%\(depth + 1)."
                let indent = (depth + 1) * 720
                xml += "<w:lvl w:ilvl=\"\(depth)\"><w:start w:val=\"\(sequence.starts[depth] ?? 1)\"/><w:numFmt w:val=\"\(format)\"/><w:suff w:val=\"tab\"/><w:lvlText w:val=\"\(label)\"/><w:lvlJc w:val=\"\(sequence.rtl ? "right" : "left")\"/>"
                xml += "<w:pPr><w:tabs><w:tab w:val=\"num\" w:pos=\"\(indent)\"/></w:tabs><w:ind w:left=\"\(indent)\" w:hanging=\"480\"/></w:pPr>"
                xml += "<w:rPr><w:rFonts w:ascii=\"\(font)\" w:hAnsi=\"\(font)\" w:cs=\"\(font)\"/>"
                if sequence.rtl { xml += "<w:rtl/>" }
                xml += "</w:rPr></w:lvl>"
            }
            xml += "</w:abstractNum>"
        }
        for sequence in ctx.numbering {
            xml += "<w:num w:numId=\"\(sequence.id)\"><w:abstractNumId w:val=\"\(sequence.id)\"/></w:num>"
        }
        return xml + "</w:numbering>"
    }
}

/// Recover the three supported list formats directly from OOXML, since AppKit can import all
/// three as generic bullets. Match paragraph text before applying to the editor; unsupported
/// numbering patterns are intentionally left to AppKit rather than guessed.
public enum DocxNumberingReader {
    public struct Link: Equatable, Sendable {
        public let range: NSRange
        public let url: URL
    }

    public struct Reference: Equatable, Sendable {
        public let offset: Int
        public let note: DocNote
    }

    public struct Paragraph: Equatable, Sendable {
        public let text: String
        public let item: DocListItem?
        public let isRTL: Bool?
        public let links: [Link]
        public let references: [Reference]
        public let styleID: String?
    }

    public static func read(_ zip: ZipReader) -> [Paragraph]? {
        let definitions = NumberingParser()
        let relationships = RelationshipParser()
        if let numbering = zip.contents(of: "word/numbering.xml"),
           !parse(numbering, delegate: definitions, limit: 8 * 1024 * 1024) { return nil }
        if let data = zip.contents(of: "word/_rels/document.xml.rels"),
           !parse(data, delegate: relationships, limit: 4 * 1024 * 1024) { return nil }
        guard let document = zip.contents(of: "word/document.xml") else { return nil }
        let paragraphs = ParagraphParser()
        for kind in DocNote.Kind.allCases {
            if let part = zip.contents(of: "word/" + kind.rawValue + "s.xml") {
                let reader = NoteReader(kind: kind)
                if parse(part, delegate: reader, limit: 8 * 1024 * 1024) { paragraphs.notes[kind] = reader.notes }
            }
        }
        if definitions.nums.isEmpty && relationships.targets.isEmpty && paragraphs.notes.isEmpty &&
            document.range(of: Data("pStyle".utf8)) == nil { return nil }
        paragraphs.targets = relationships.targets
        guard parse(document, delegate: paragraphs, limit: 32 * 1024 * 1024) else { return nil }
        var counters: [Int: [Int: Int]] = [:]
        return paragraphs.paragraphs.map { para in
            var item: DocListItem?
            if let id = para.numID, id != 0, (0...8).contains(para.level),
               let num = definitions.nums[id], let abstract = num.abstract,
               let level = num.overrides[para.level] ?? definitions.abstracts[abstract]?[para.level],
               let kind = level.kind {
                let start = num.starts[para.level] ?? level.start
                let index = counters[id]?[para.level] ?? start
                if index <= 1_000_000 {
                    item = DocListItem(kind: kind, index: kind == .bullet ? 1 : index, bullet: level.label, level: para.level)
                    counters[id] = counters[id]?.filter { $0.key < para.level } ?? [:]
                    counters[id]?[para.level] = index + 1
                }
            }
            return Paragraph(text: para.text, item: item, isRTL: para.isRTL, links: para.links, references: para.references, styleID: para.styleID)
        }
    }


    /// Read explicit grid widths for top-level tables. Nested tables are not mapped by
    /// the simple AppKit table model; fail closed instead of assigning the wrong grid.
    public static func readTableGrids(_ zip: ZipReader) -> [[Double]]? {
        guard let data = zip.contents(of: "word/document.xml") else { return nil }
        let delegate = TableGridParser()
        guard parse(data, delegate: delegate, limit: 32 * 1024 * 1024), !delegate.nested else { return nil }
        return delegate.grids
    }

    private final class TableGridParser: NSObject, XMLParserDelegate {
        var grids: [[Double]] = []
        var stack: [String] = []
        var current: [Double]?
        var tableDepth = 0
        var nested = false

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes a: [String: String]) {
            guard stack.count < 64 else { parser.abortParsing(); return }
            let n = word(namespaceURI) ? elementName : "other"
            stack.append(n)
            if n == "tbl", stack.contains("body") {
                if current != nil { nested = true; parser.abortParsing(); return }
                current = []; tableDepth = stack.count
            }
            if current != nil, Array(stack.dropFirst(tableDepth)) == ["tblGrid", "gridCol"] {
                let width = integer(a, "w") ?? 0
                current?.append(Double(width))
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if stack.last == "tbl", stack.count == tableDepth, let current {
                grids.append(current); self.current = nil
            }
            _ = stack.popLast()
        }
    }

    private static func parse(_ data: Data, delegate: XMLParserDelegate, limit: Int) -> Bool {
        guard data.count <= limit else { return false }
        // OOXML uses UTF-8 or UTF-16; reject DTD declarations before invoking the XML parser.
        for encoding in [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian] {
            if String(data: data, encoding: encoding)?.contains("<!DOCTYPE") == true { return false }
        }
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        return parser.parse()
    }

    private static func word(_ ns: String?) -> Bool {
        ns == DocxWriter.wNS || ns == "http://purl.oclc.org/ooxml/wordprocessingml/main"
    }

    private static func val(_ attributes: [String: String], _ key: String = "val") -> String? {
        attributes.first { ($0.key.split(separator: ":").last ?? "") == Substring(key) }?.value
    }
    private static func integer(_ attributes: [String: String], _ key: String = "val") -> Int? {
        guard let raw = val(attributes, key), let value = Int(raw), (0...1_000_000).contains(value) else { return nil }
        return value
    }

    private struct Level {
        let depth: Int
        var format = ""
        var label = ""
        var start = 1
        var suffix = "tab"
        var kind: ListKind? {
            guard suffix == "tab" else { return nil }
            if format == "bullet", ["•", "◦", "▪", "–", "-"].contains(label) { return .bullet }
            guard label == "%\(depth + 1)." else { return nil }
            if format == "decimal" { return .decimal }
            if format == "hebrew1" { return .hebrew }
            return nil
        }
    }
    private struct Num {
        var abstract: Int?
        var starts: [Int: Int] = [:]
        var overrides: [Int: Level] = [:]
    }

    private final class NumberingParser: NSObject, XMLParserDelegate {
        var abstracts: [Int: [Int: Level]] = [:]
        var nums: [Int: Num] = [:]
        var stack: [String] = []
        var abstractID: Int?
        var numID: Int?
        var overrideLevel: Int?
        var level: Level?
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes a: [String: String]) {
            guard stack.count < 64 else { parser.abortParsing(); return }
            let n = word(namespaceURI) ? elementName : "other"
            stack.append(n)
            let path = stack.joined(separator: "/")
            switch path {
            case "numbering/abstractNum": abstractID = integer(a, "abstractNumId")
            case "numbering/num":
                numID = integer(a, "numId")
                if let id = numID { nums[id] = Num() }
            case "numbering/num/abstractNumId": if let id = numID { nums[id]?.abstract = integer(a) }
            case "numbering/num/lvlOverride": overrideLevel = integer(a, "ilvl")
            case "numbering/num/lvlOverride/startOverride":
                if let depth = overrideLevel, depth <= 8, let id = numID { nums[id]?.starts[depth] = integer(a).map { max(1, $0) } }
            case "numbering/abstractNum/lvl", "numbering/num/lvlOverride/lvl":
                if let depth = integer(a, "ilvl"), depth <= 8, numID == nil || overrideLevel == depth {
                    level = Level(depth: depth)
                } else { level = nil }
            default:
                guard stack.count >= 2, stack[stack.count - 2] == "lvl", level != nil else { return }
                switch n {
                case "start": level?.start = integer(a).map { max(1, $0) } ?? 1
                case "numFmt": level?.format = val(a) ?? ""
                case "lvlText": level?.label = val(a) ?? ""
                case "suff": level?.suffix = val(a) ?? ""
                default: break
                }
            }
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let path = stack.joined(separator: "/")
            switch path {
            case "numbering/abstractNum/lvl": if let id = abstractID, let level { abstracts[id, default: [:]][level.depth] = level }; level = nil
            case "numbering/num/lvlOverride/lvl": if let id = numID, let level { nums[id]?.overrides[level.depth] = level }; level = nil
            case "numbering/abstractNum": abstractID = nil
            case "numbering/num/lvlOverride": overrideLevel = nil
            case "numbering/num": numID = nil
            default: break
            }
            _ = stack.popLast()
        }
    }

    private final class RelationshipParser: NSObject, XMLParserDelegate {
        var targets: [String: URL] = [:]
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            guard name == "Relationship", namespaceURI == "http://schemas.openxmlformats.org/package/2006/relationships",
                  a["Type"] == DocxWriter.rNS + "/hyperlink", a["TargetMode"] == "External",
                  let id = a["Id"], let raw = a["Target"], let url = URL(string: raw),
                  let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme),
                  scheme == "mailto" ? !url.path.isEmpty : !(url.host ?? "").isEmpty else { return }
            targets[id] = url
        }
    }

    private final class ParagraphParser: NSObject, XMLParserDelegate {
        struct Raw {
            var text = ""
            var numID: Int?
            var level = 0
            var isRTL: Bool?
            var links: [Link] = []
            var references: [Reference] = []
            var styleID: String?
        }
        var notes: [DocNote.Kind: [Int: String]] = [:]
        var remainingNoteBytes = 16 * 1024 * 1024
        var targets: [String: URL] = [:]
        var link: (depth: Int, start: Int, url: URL)?
        var paragraphs: [Raw] = []
        var stack: [String] = []
        var current: Raw?
        var depth = 0
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes a: [String: String]) {
            guard stack.count < 64 else { parser.abortParsing(); return }
            let n = word(namespaceURI) ? elementName : "other"
            stack.append(n)
            if n == "p", stack.contains("body"), current == nil {
                current = Raw(); depth = stack.count
            }
            guard current != nil, stack.count > depth else { return }
            if n == "hyperlink", link == nil, let id = val(a, "id"), let url = targets[id], let start = current?.text.utf16.count {
                link = (stack.count, start, url)
            }
            let path = Array(stack.dropFirst(depth))
            if path == ["pPr", "pStyle"], let id = val(a), ["Heading1", "Heading2", "Heading3", "KtavContents"].contains(id) {
                current?.styleID = id
            }
            if n == "footnoteReference" || n == "endnoteReference" {
                let kind: DocNote.Kind = n == "footnoteReference" ? .footnote : .endnote
                if let id = integer(a, "id"), let body = notes[kind]?[id], let offset = current?.text.utf16.count {
                    guard body.utf8.count <= remainingNoteBytes else { parser.abortParsing(); return }
                    remainingNoteBytes -= body.utf8.count
                    current?.references.append(Reference(offset: offset, note: DocNote(kind: kind, text: body)))
                }
            }
            if path == ["pPr", "numPr", "numId"] { current?.numID = integer(a) }
            if path == ["pPr", "numPr", "ilvl"] { current?.level = integer(a) ?? -1 }
            if path == ["pPr", "bidi"] { current?.isRTL = !["0", "false", "off"].contains(val(a) ?? "1") }
            // Preserve literal text and tabs for alignment with imported paragraph ranges.
            if n == "tab", path.contains("r") { current?.text += "\t" }
            if n == "br", path.contains("r") { current?.text += val(a, "type") == "page" ? "\u{000C}" : "\u{2028}" }
            if n == "drawing" { current?.text += "\u{FFFC}" }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if stack.last == "t", stack.count > depth { current?.text += string }
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if stack.last == "hyperlink", let link, link.depth == stack.count {
                if let end = current?.text.utf16.count, end > link.start {
                    current?.links.append(Link(range: NSRange(location: link.start, length: end - link.start), url: link.url))
                }
                self.link = nil
            }
            if stack.last == "p", stack.count == depth, let current {
                paragraphs.append(current); self.current = nil
            }
            _ = stack.popLast()
        }
    }
}
