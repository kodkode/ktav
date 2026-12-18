import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Word features that Ktav cannot keep when it opens and saves a .docx made by another app.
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

    /// Informational only: document metadata is not proof of origin or lossless import.
    public var writtenByKtav: Bool { application == "Ktav" }
}

public enum DocxInspector {

    public static func inspect(_ data: Data) -> DocxInfo? {
        guard let zip = ZipReader(data: data) else { return nil }
        return inspect(zip)
    }

    public static func inspect(_ zip: ZipReader) -> DocxInfo? {
        guard let documentData = zip.contents(of: "word/document.xml") else { return nil }
        let doc = String(decoding: documentData, as: UTF8.self)
        var info = DocxInfo()
        info.features = features(in: doc, zip: zip)

        if let app = zip.contents(of: "docProps/app.xml") {
            info.application = PropertiesParser.parse(app).application
        }
        if let custom = zip.contents(of: "docProps/custom.xml"),
           let json = PropertiesParser.parse(custom).properties[DocxWriter.headerFooterProperty],
           let settings = try? JSONDecoder().decode(HeaderFooterSettings.self, from: Data(json.utf8)) {
            info.headerFooter = settings.validatedForDocument
        }
        if let styles = zip.contents(of: "word/styles.xml") {
            let defaults = defaultFont(inStyles: String(decoding: styles, as: UTF8.self))
            info.defaultFontFamily = defaults.family
            info.defaultFontSize = defaults.size
        }
        return info
    }

    static func features(in doc: String, zip: ZipReader) -> [DocxFeature] {
        var found: [DocxFeature] = []
        func has(_ s: String) -> Bool { doc.range(of: s) != nil }
        if zip.contains("word/comments.xml") || has("<w:commentReference") { found.append(.comments) }
        if has("<w:ins ") || has("<w:del ") || has("<w:moveFrom") || has("<w:moveTo") || has("PrChange") {
            found.append(.trackedChanges)
        }
        if has("<w:footnoteReference") || has("<w:endnoteReference") { found.append(.footnotes) }
        if zip.names.contains(where: { $0.hasPrefix("word/header") || $0.hasPrefix("word/footer") }) {
            found.append(.headersFooters)
        }
        if has("<w:txbxContent") { found.append(.textBoxes) }
        if has("<w:fldChar") || has("<w:fldSimple") { found.append(.fields) }
        if doc.components(separatedBy: "<w:sectPr").count > 2 { found.append(.multipleSections) }
        if has("<w:sdt>") || has("<w:sdt ") { found.append(.contentControls) }
        if has("<m:oMath") { found.append(.equations) }
        if has("<c:chart") || has("<wps:") || has("<wpg:") || has("<v:shape") || has("<dgm:") || has("<w:pict") {
            found.append(.drawings)
        }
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
        let size = attribute("w:sz", "w:val").flatMap(Double.init).flatMap { value -> Double? in
            guard value.isFinite, (2...3276).contains(value) else { return nil }
            return value / 2
        }
        return (family, size)
    }
}

/// Reads `<Application>` (app.xml) and named `<property>` values (custom.xml).
final class PropertiesParser: NSObject, XMLParserDelegate {
    var application: String?
    var properties: [String: String] = [:]
    private var currentProperty: String?
    private var text = ""

    static func parse(_ data: Data) -> PropertiesParser {
        let delegate = PropertiesParser()
        // Metadata parts should be small and must not define entities. Decode solely to
        // detect DTD declarations in UTF-8 or UTF-16 before passing XML to Foundation.
        guard data.count <= 1024 * 1024 else { return delegate }
        let encodings: [String.Encoding] = [.utf8, .utf16LittleEndian, .utf16BigEndian]
        guard !encodings.contains(where: { String(data: data, encoding: $0)?.contains("<!DOCTYPE") == true }) else { return delegate }
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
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
