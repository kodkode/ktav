import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Word features that Ktav cannot keep when it opens and saves a .docx made by another app.
///
/// `DocxInspector` reports only comments, tracked changes, text boxes, equations and drawings
/// (shapes, charts, SmartArt without a picture). The other cases are kept for compatibility:
/// `DocxReader` reads footnotes, headers and footers, fields, sections and content controls.
public enum DocxFeature: String, CaseIterable, Sendable {
    case comments
    case trackedChanges
    case footnotes
    case headersFooters
    case textBoxes
    case fields
    case multipleSections
    case contentControls
    case equations
    case drawings
    case embeddedObjects

    /// English description, used as the localisation key.
    public var englishName: String {
        switch self {
        case .comments: return "comments"
        case .trackedChanges: return "tracked changes"
        case .footnotes: return "footnotes"
        case .headersFooters: return "Word headers and footers"
        case .textBoxes: return "text boxes"
        case .fields: return "fields (such as a table of contents)"
        case .multipleSections: return "multiple sections"
        case .contentControls: return "content controls"
        case .equations: return "equations"
        case .drawings: return "shapes and charts"
        case .embeddedObjects: return "embedded objects (such as Excel tables)"
        }
    }
}

/// What Ktav learns from looking inside a .docx before importing it.
public struct DocxInfo: Equatable, Sendable {
    /// `<Application>` in docProps/app.xml: "Ktav", "Microsoft Office Word", "LibreOffice/…".
    public var application: String?
    /// Ktav's header/footer settings stored in docProps/custom.xml, if any.
    public var headerFooter: HeaderFooterSettings?
    /// Default body font from word/styles.xml (docDefaults).
    public var defaultFontFamily: String?
    public var defaultFontSize: Double?
    /// Things the file contains that Ktav's import would drop.
    public var features: [DocxFeature] = []

    /// The file says that Ktav saved it last. Informational: anyone can write that, so it is no
    /// proof that opening and saving the file loses nothing (`features` tells).
    public var writtenByKtav: Bool { application == DocxWriter.applicationName }
}

public enum DocxInspector {

    public static func inspect(_ data: Data) -> DocxInfo? {
        guard let zip = ZipReader(data: data) else { return nil }
        return inspect(zip: zip)
    }

    /// The same for an archive that is already open: opening a .docx, the inspector and
    /// `DocxReader.read(zip:)` share one `ZipReader` (it is read-only, so they may run side by side).
    ///
    /// Parts are found the way `DocxReader` finds them (the package's relationships, names
    /// compared without case), so whatever the reader opens is inspected: the main part is not
    /// always `word/document.xml`. A part without a relationship is looked for under Word's name.
    public static func inspect(zip: ZipReader) -> DocxInfo? {
        let package = DocxPackage(zip: zip)
        let rootRels = package.relationships(of: "")
        var documentPath = DocxPackage.first(rootRels, kind: "officeDocument")?.target ?? "word/document.xml"
        if !package.contains(documentPath) { documentPath = "word/document.xml" }
        guard let documentData = package.data(documentPath) else { return nil }
        let rels = package.relationships(of: documentPath)
        func part(_ kind: String, in rels: [String: DocxPackage.Relationship], else path: String) -> Data? {
            package.data(DocxPackage.first(rels, kind: kind)?.target ?? path)
        }
        var info = DocxInfo()
        info.features = features(document: documentData, package: package, rels: rels)

        if let app = part("extended-properties", in: rootRels, else: "docProps/app.xml") {
            info.application = PropertiesParser.parse(app).application
        }
        if let custom = part("custom-properties", in: rootRels, else: "docProps/custom.xml"),
           let json = PropertiesParser.parse(custom).properties[DocxWriter.headerFooterProperty],
           let settings = try? JSONDecoder().decode(HeaderFooterSettings.self, from: Data(json.utf8)) {
            info.headerFooter = settings.validatedForDocument
        }
        if let styles = part("styles", in: rels, else: "word/styles.xml") {
            let defaults = defaultFont(inStyles: String(decoding: styles, as: UTF8.self))
            info.defaultFontFamily = defaults.family
            info.defaultFontSize = defaults.size
            if defaults.family == nil, let root = XMLDOMBuilder.parse(styles) {
                // Theme fonts (w:asciiTheme="minorHAnsi" …) need theme1.xml.
                let theme = DocxTheme(part("theme", in: rels, else: "word/theme/theme1.xml").flatMap(XMLDOMBuilder.parse))
                let parser = DocxPropertyParser(theme: theme)
                let sheet = DocxStyleSheet(root, parser: parser)
                let formatter = DocxFormatter(theme: theme)
                info.defaultFontFamily = formatter.font(sheet.defaultsR.ascii) ?? formatter.font(sheet.defaultsR.hAnsi)
            }
        }
        return info
    }

    /// What `DocxReader` cannot keep: comments, tracked changes (insertions are accepted and
    /// deletions dropped), text boxes (flattened into paragraphs), equations (kept as plain text)
    /// drawings without a picture (shapes, charts, SmartArt) and embedded OLE objects (kept as
    /// their picture only). `rels`: the main document part's relationships, which name its
    /// headers, footers, notes and comments.
    static func features(document: Data, package: DocxPackage, rels: [String: DocxPackage.Relationship]) -> [DocxFeature] {
        let zip = package.zip
        var scan = DocxFeatureScanner()
        scan.scan(document)
        var storyParts = Set(zip.names.filter { name in
            let n = name.replacingOccurrences(of: "\\", with: "/").lowercased()
            guard n.hasPrefix("word/"), n.hasSuffix(".xml"), !n.contains("/_rels/") else { return false }
            let file = n.dropFirst(5)
            return file.hasPrefix("header") || file.hasPrefix("footer") || file == "footnotes.xml" || file == "endnotes.xml"
        })
        for rel in rels.values where !rel.isExternal && ["header", "footer", "footnotes", "endnotes"].contains(rel.kind) {
            if let name = package.entryName(rel.target) { storyParts.insert(name) }
        }
        for part in storyParts.sorted() {
            if let d = zip.contents(of: part) { scan.scan(d) }
        }
        if !scan.comments,
           let comments = package.data(DocxPackage.first(rels, kind: "comments")?.target ?? "word/comments.xml") {
            scan.comments = DocxFeatureScanner.contains(comments, "<w:comment ")
        }
        var found: [DocxFeature] = []
        if scan.comments { found.append(.comments) }
        if scan.trackedChanges { found.append(.trackedChanges) }
        if scan.textBoxes { found.append(.textBoxes) }
        if scan.equations { found.append(.equations) }
        if scan.drawings { found.append(.drawings) }
        if scan.embeddedObjects { found.append(.embeddedObjects) }
        return found
    }

    /// `w:rFonts`/`w:sz` inside `<w:docDefaults>`.
    static func defaultFont(inStyles styles: String) -> (family: String?, size: Double?) {
        guard let start = styles.range(of: "<w:docDefaults"),
              let end = styles.range(of: "</w:docDefaults>", range: start.upperBound..<styles.endIndex) else {
            return (nil, nil)
        }
        let block = String(styles[start.lowerBound..<end.upperBound])
        func attribute(_ element: String, _ name: String) -> String? {
            guard let e = block.range(of: "<\(element) ") ?? block.range(of: "<\(element)>"),
                  let close = block.range(of: ">", range: e.upperBound..<block.endIndex) else { return nil }
            let tag = block[e.lowerBound..<close.lowerBound]
            guard let a = tag.range(of: "\(name)=\"") else { return nil }
            guard let q = tag.range(of: "\"", range: a.upperBound..<tag.endIndex) else { return nil }
            return String(tag[a.upperBound..<q.lowerBound])
        }
        let family = attribute("w:rFonts", "w:ascii") ?? attribute("w:rFonts", "w:cs")
        // Half-points, within the sizes the reader accepts (never NaN, infinite or negative).
        let size = XVal.points(attribute("w:sz", "w:val"), divisor: 2).flatMap { $0 > 0 ? min($0, 1638) : nil }
        return (family, size)
    }
}

/// Reads `<Application>` (app.xml) and named `<property>` values (custom.xml). Nothing comes from
/// a part that is malformed, has a document type declaration or is larger than any real one.
final class PropertiesParser: NSObject, XMLParserDelegate {
    var application: String?
    var properties: [String: String] = [:]
    private var currentProperty: String?
    private var text = ""

    static let maximumSize = 1 << 20

    static func parse(_ data: Data) -> PropertiesParser {
        guard data.count <= maximumSize else { return PropertiesParser() }
        let data = XMLDOMBuilder.sanitized(data)
        guard !XMLDOMBuilder.hasDocumentType(data) else { return PropertiesParser() }
        let delegate = PropertiesParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { return PropertiesParser() }
        return delegate
    }

    private static func localName(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = Self.localName(elementName)
        if local == "property" { currentProperty = attributeDict["name"] }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = Self.localName(elementName)
        if local == "Application" {
            application = text.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if local == "property" {
            currentProperty = nil
        } else if let name = currentProperty, local == "lpwstr" || local == "lpstr" {
            properties[name] = text
        }
    }
}
