import Foundation

/// Writes Office Open XML (.docx) files from a `DocModel`.
///
/// Why our own writer instead of Apple's built-in one: Apple's exporter drops headers, footers and
/// page numbers, and does not emit the complex-script properties Word relies on for Hebrew
/// (`<w:bidi/>`, `<w:rtl/>`, `w:cs` fonts, `w:szCs`, `w:bCs`, `w:lang w:bidi`). This writer emits
/// all of them so documents look right when opened in Microsoft Word, Pages, LibreOffice or
/// Google Docs.
///
/// What it writes:
/// * `styles.xml` from `DocModel.styles` (or `WordStyles.builtIn`); paragraphs and runs carry only
///   the formatting that differs from their style, so Word's style gallery and "Update style" work.
/// * `numbering.xml` from `DocModel.lists` (real Word lists).
/// * Rich headers/footers (default, first, even) with PAGE / NUMPAGES complex fields, or Ktav's
///   simple `HeaderFooterSettings` for older documents.
/// * Footnotes and endnotes, tables with grids, borders and row heights, bookmarks.
/// * Every section's own page setup, numbering, columns and headers/footers (identical header and
///   footer contents share one part).
/// * Other Word fields (`DocRun.complexField`: TOC, REF, DATE …) around their result runs, and
///   properties kept verbatim from the file: floating table positions, page borders, line
///   numbering, section vertical alignment.
///
/// Conventions (ECMA-376 transitional): in a `bidi` paragraph the `left`/`right` values of `w:jc`,
/// `w:ind` and `w:tab` are logical (left = start = right-hand side), so we write logical values.
/// Child elements are emitted in schema order (Word rejects files whose elements are out of order).
///
/// The writer is split over several files: `DocxWriter+Styles`, `+Properties`, `+Body`, `+Tables`,
/// `+Numbering`, `+Sections` and `+Notes`.
public struct DocxWriter {
    public init() {}

    static let wNS = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    static let rNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let wpNS = "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
    static let aNS = "http://schemas.openxmlformats.org/drawingml/2006/main"
    static let picNS = "http://schemas.openxmlformats.org/drawingml/2006/picture"

    static let xmlDeclaration = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"

    /// Namespace declarations of parts with document content (body, headers, footers, notes).
    static let contentNamespaces = "xmlns:w=\"\(wNS)\" xmlns:r=\"\(rNS)\" xmlns:wp=\"\(wpNS)\" xmlns:a=\"\(aNS)\" xmlns:pic=\"\(picNS)\""

    static let wordContentType = "application/vnd.openxmlformats-officedocument.wordprocessingml"

    public func write(_ model: DocModel, now: Date = Date()) -> Data {
        let ctx = Context(model: model)
        let document = bodyXML(model, ctx)
        let numbering = numberingXML(ctx)
        let hasNotes = ctx.hasNotes
        if numbering != nil { ctx.documentRels.add(id: "rId3", type: "numbering", target: "numbering.xml") }
        if hasNotes {
            ctx.documentRels.add(id: "rId4", type: "footnotes", target: "footnotes.xml")
            ctx.documentRels.add(id: "rId5", type: "endnotes", target: "endnotes.xml")
        }
        let custom = customXML(model)

        var zip = ZipWriter()
        zip.add("[Content_Types].xml", string: contentTypes(ctx, hasCustomProperties: custom != nil,
                                                            hasNumbering: numbering != nil, hasNotes: hasNotes))
        zip.add("_rels/.rels", string: rootRels(hasCustomProperties: custom != nil))
        zip.add("docProps/core.xml", string: coreXML(model, now: now))
        zip.add("docProps/app.xml", string: appXML)
        if let custom { zip.add("docProps/custom.xml", string: custom) }
        zip.add("word/document.xml", string: document)
        zip.add("word/styles.xml", string: stylesXML(ctx))
        zip.add("word/settings.xml", string: settingsXML(model, ctx))
        if let numbering { zip.add("word/numbering.xml", string: numbering) }
        if hasNotes {
            zip.add("word/footnotes.xml", string: notesXML(ctx, kind: .footnote))
            zip.add("word/endnotes.xml", string: notesXML(ctx, kind: .endnote))
            if !ctx.footnoteRels.list.isEmpty {
                zip.add("word/_rels/footnotes.xml.rels", string: relationshipsXML(ctx.footnoteRels.list))
            }
            if !ctx.endnoteRels.list.isEmpty {
                zip.add("word/_rels/endnotes.xml.rels", string: relationshipsXML(ctx.endnoteRels.list))
            }
        }
        for part in ctx.parts {
            zip.add("word/\(part.file)", string: part.xml)
            if !part.rels.isEmpty { zip.add("word/_rels/\(part.file).rels", string: relationshipsXML(part.rels)) }
        }
        zip.add("word/_rels/document.xml.rels", string: relationshipsXML(ctx.documentRels.list))
        for media in ctx.media { zip.add("word/media/\(media.name)", data: media.data) }
        return zip.finalize()
    }

    // MARK: - Context

    /// State shared while one document is written: styles, numbering, relationships of the part
    /// being written, media, header/footer parts and notes.
    final class Context {
        struct Rel: Equatable { var id: String; var type: String; var target: String; var external: Bool }
        struct Media { var name: String; var data: Data; var ext: String; var contentType: String }
        struct Part { var file: String; var kind: String; var xml: String; var contentType: String; var rels: [Rel] }

        /// The relationships of one part (document.xml, header1.xml, footnotes.xml …).
        final class Relationships {
            private(set) var list: [Rel] = []
            private var next: Int
            private var links: [String: String] = [:]
            private var images: [String: String] = [:]

            init(firstId: Int = 1) { next = firstId }

            @discardableResult
            func add(id: String? = nil, type: String, target: String, external: Bool = false) -> String {
                let rid: String
                if let id { rid = id } else { rid = "rId\(next)"; next += 1 }
                list.append(Rel(id: rid, type: "\(DocxWriter.rNS)/\(type)", target: target, external: external))
                return rid
            }

            /// An external hyperlink (one relationship per distinct URL).
            func link(_ url: String) -> String {
                if let id = links[url] { return id }
                let id = add(type: "hyperlink", target: DocxWriter.sanitizedURL(url), external: true)
                links[url] = id
                return id
            }

            /// An image part (one relationship per media file).
            func image(_ target: String) -> String {
                if let id = images[target] { return id }
                let id = add(type: "image", target: target)
                images[target] = id
                return id
            }
        }

        /// Where content is being written. Notes and section breaks only exist in the body.
        enum Location { case body, header, note }

        let model: DocModel
        let styles: StyleSheet
        let numbering: NumberingPlan
        let documentRels = Relationships(firstId: 10)
        let footnoteRels = Relationships()
        let endnoteRels = Relationships()
        private(set) var rels: Relationships
        private(set) var location: Location = .body
        var media: [Media] = []
        var parts: [Part] = []
        /// `<w:footnote>` / `<w:endnote>` elements; the note with id N is at index N − 1.
        var footnotes: [String] = []
        var endnotes: [String] = []
        /// Legacy (`HeaderFooterSettings`) header/footer references, shared by every section.
        var legacyReferences: String?
        /// Rich header/footer parts already written: identical contents share one part.
        var headerFooterParts: [(header: Bool, type: String, blocks: [DocBlock], rid: String)] = []
        /// Rich headers/footers (`DocModel.headers`/`footers` or any section's) win over the legacy
        /// `HeaderFooterSettings`.
        let richHeaders: Bool
        /// Header/footer types ("default", "first", "even") that some section has, per kind.
        let headerTypes: Set<String>
        let footerTypes: Set<String>
        private var nextDocPr = 1
        private var runBases: [String: RunBase] = [:]
        private var mediaNames: [Data: String] = [:]
        private var nextBookmark = 0
        private var bookmarkNames: Set<String> = []

        init(model: DocModel) {
            self.model = model
            styles = StyleSheet(model: model)
            numbering = NumberingPlan(lists: model.lists)
            rels = documentRels
            documentRels.add(id: "rId1", type: "styles", target: "styles.xml")
            documentRels.add(id: "rId2", type: "settings", target: "settings.xml")
            var headerSets = [model.headers], footerSets = [model.footers]
            for case .paragraph(let p) in model.blocks where p.sectionBreak != nil {
                if let s = p.section { headerSets.append(s.headers); footerSets.append(s.footers) }
            }
            func types(_ sets: [DocHeaderFooterSet]) -> Set<String> {
                var t = Set<String>()
                for set in sets {
                    if set.primary != nil { t.insert("default") }
                    if set.first != nil { t.insert("first") }
                    if set.even != nil { t.insert("even") }
                }
                return t
            }
            headerTypes = types(headerSets)
            footerTypes = types(footerSets)
            richHeaders = !headerTypes.isEmpty || !footerTypes.isEmpty
        }

        var hasNotes: Bool { !footnotes.isEmpty || !endnotes.isEmpty }

        /// Runs `body` while writing another part (its own relationships).
        func inPart<T>(_ partRels: Relationships, _ where_: Location, _ body: () -> T) -> T {
            let savedRels = rels, savedLocation = location
            rels = partRels
            location = where_
            defer { rels = savedRels; location = savedLocation }
            return body()
        }

        /// The relationship id of an image in the current part. Identical pictures share one media
        /// part (and one relationship per part).
        func addImage(_ img: DocImage) -> String {
            let name: String
            if let existing = mediaNames[img.data] {
                name = existing
            } else {
                let type = DocxWriter.imageType(extension: img.fileExtension, data: img.data)
                name = "image\(media.count + 1).\(type.ext)"
                media.append(Media(name: name, data: img.data, ext: type.ext, contentType: type.contentType))
                mediaNames[img.data] = name
            }
            return rels.image("media/\(name)")
        }

        /// A unique bookmark id, or nil when a bookmark of that name was already written.
        func bookmarkId(_ name: String) -> Int? {
            guard !bookmarkNames.contains(name) else { return nil }
            bookmarkNames.insert(name)
            defer { nextBookmark += 1 }
            return nextBookmark
        }

        /// Unique drawing ids across the whole package (body, headers and notes).
        func docPrId() -> Int { defer { nextDocPr += 1 }; return nextDocPr }

        /// The formatting a run inherits from its paragraph style and character style (cached).
        func runBase(paragraphStyle: DocStyle, characterStyle: DocStyle?) -> RunBase {
            let key = paragraphStyle.id + "\u{1}" + (characterStyle?.id ?? "")
            if let b = runBases[key] { return b }
            let b = styles.runBase(paragraph: paragraphStyle, character: characterStyle)
            runBases[key] = b
            return b
        }
    }

    // MARK: - Escaping and units

    static func esc(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                let v = u.value
                // XML 1.0 forbids most C0 controls and U+FFFE/U+FFFF.
                if (v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D) || v == 0xFFFE || v == 0xFFFF { continue }
                out.unicodeScalars.append(u)
            }
        }
        return out
    }

    /// `esc` for an attribute value that may hold tabs or line breaks (alternative text): written
    /// as character references, because an XML parser turns literal ones into spaces.
    static func escAttribute(_ s: String) -> String {
        esc(s).replacingOccurrences(of: "\t", with: "&#9;").replacingOccurrences(of: "\n", with: "&#10;")
            .replacingOccurrences(of: "\r", with: "&#13;")
    }

    /// Rounds and clamps, treating NaN/infinity as 0 (Int(Double.nan) would trap).
    static func clampedInt(_ v: Double, _ lo: Int, _ hi: Int) -> Int {
        guard v.isFinite else { return max(lo, min(hi, 0)) }
        if v <= Double(lo) { return lo }
        if v >= Double(hi) { return hi }
        return Int(v.rounded())
    }

    /// Points → twentieths of a point (twips), within Word's ±22 inch range.
    static func tw(_ points: Double) -> Int { clampedInt(points * 20, -31680, 31680) }
    /// Points → twips for widths (non-negative).
    static func twWidth(_ points: Double) -> Int { clampedInt(points * 20, 0, 31680) }
    /// Font sizes; one that isn't a number becomes 12 pt, not Word's smallest.
    static func halfPoints(_ points: Double) -> Int { points.isFinite ? clampedInt(points * 2, 2, 3276) : 24 }
    static func emu(_ points: Double) -> Int { clampedInt(points * 12700, 12700, 2_147_483_647) }

    /// "#ff0000" / "FF0000" → "FF0000"; nil for "auto", empty or malformed values.
    static func hex(_ s: String?) -> String? {
        guard var v = s?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if v.hasPrefix("#") { v.removeFirst() }
        if v.count == 3 { v = v.map { "\($0)\($0)" }.joined() }
        guard v.count == 6, v.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }) else {
            return nil
        }
        return v.uppercased()
    }

    /// Word's 16 named highlight colours (`w:highlight`); other colours use `w:shd`.
    static let namedHighlights: [String: String] = [
        "FFFF00": "yellow", "00FF00": "green", "00FFFF": "cyan", "FF00FF": "magenta", "0000FF": "blue",
        "FF0000": "red", "000080": "darkBlue", "008080": "darkCyan", "008000": "darkGreen",
        "800080": "darkMagenta", "800000": "darkRed", "808000": "darkYellow", "808080": "darkGray",
        "C0C0C0": "lightGray", "000000": "black", "FFFFFF": "white",
    ]

    /// `w:rFonts`: `family` for Latin and East Asian text, `cs` (default: `family`) for complex scripts.
    static func rFonts(_ family: String, cs: String? = nil) -> String {
        let e = esc(family)
        let c = nonEmpty(cs).map(esc) ?? e
        return "<w:rFonts w:ascii=\"\(e)\" w:hAnsi=\"\(e)\" w:eastAsia=\"\(e)\" w:cs=\"\(c)\"/>"
    }

    static func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s
    }

    /// Hyperlink targets must be valid URIs or Word reports the file as damaged: percent-encode
    /// spaces, non-ASCII characters and other characters not allowed in a URI.
    static func sanitizedURL(_ url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~:/?#[]@!$&'()*+,;=%")
        return trimmed.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmed
    }

    // MARK: - Images

    /// Normalised file extension and content type of an image (sniffed from the data when the
    /// extension is unknown).
    static func imageType(extension rawExt: String, data: Data) -> (ext: String, contentType: String) {
        func known(_ e: String) -> (String, String)? {
            switch e {
            case "png": return ("png", "image/png")
            case "jpg", "jpeg", "jpe": return ("jpeg", "image/jpeg")
            case "gif": return ("gif", "image/gif")
            case "bmp", "dib": return ("bmp", "image/bmp")
            case "tif", "tiff": return ("tiff", "image/tiff")
            case "emf": return ("emf", "image/x-emf")
            case "wmf": return ("wmf", "image/x-wmf")
            case "svg": return ("svg", "image/svg+xml")
            default: return nil
            }
        }
        if let k = known(rawExt.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))) { return k }
        let b = [UInt8](data.prefix(44))
        func at(_ i: Int, _ bytes: [UInt8]) -> Bool {
            b.count >= i + bytes.count && Array(b[i..<(i + bytes.count)]) == bytes
        }
        if at(0, [0x89, 0x50, 0x4E, 0x47]) { return ("png", "image/png") }
        if at(0, [0xFF, 0xD8, 0xFF]) { return ("jpeg", "image/jpeg") }
        if at(0, [0x47, 0x49, 0x46]) { return ("gif", "image/gif") }
        if at(0, [0x42, 0x4D]) { return ("bmp", "image/bmp") }
        if at(0, [0x49, 0x49, 0x2A, 0x00]) || at(0, [0x4D, 0x4D, 0x00, 0x2A]) { return ("tiff", "image/tiff") }
        if at(0, [0xD7, 0xCD, 0xC6, 0x9A]) || at(0, [0x01, 0x00, 0x09, 0x00]) { return ("wmf", "image/x-wmf") }
        if at(0, [0x01, 0x00, 0x00, 0x00]) && at(40, [0x20, 0x45, 0x4D, 0x46]) { return ("emf", "image/x-emf") }
        var ext = ""
        for s in rawExt.lowercased().unicodeScalars where s.isASCII && CharacterSet.alphanumerics.contains(s) {
            ext.unicodeScalars.append(s)
        }
        if ext.isEmpty || ext == "rels" || ext == "xml" { return ("bin", "application/octet-stream") }
        return (ext, "image/\(ext)")
    }

    // MARK: - Package parts

    func contentTypes(_ ctx: Context, hasCustomProperties: Bool, hasNumbering: Bool, hasNotes: Bool) -> String {
        let wml = Self.wordContentType
        var x = Self.xmlDeclaration + """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>
        """
        var imageTypes: [String: String] = ["png": "image/png", "jpeg": "image/jpeg", "gif": "image/gif"]
        for m in ctx.media { imageTypes[m.ext] = m.contentType }
        for ext in imageTypes.keys.sorted() {
            x += "<Default Extension=\"\(ext)\" ContentType=\"\(imageTypes[ext]!)\"/>"
        }
        x += "<Override PartName=\"/word/document.xml\" ContentType=\"\(wml).document.main+xml\"/>"
        x += "<Override PartName=\"/word/styles.xml\" ContentType=\"\(wml).styles+xml\"/>"
        x += "<Override PartName=\"/word/settings.xml\" ContentType=\"\(wml).settings+xml\"/>"
        if hasNumbering { x += "<Override PartName=\"/word/numbering.xml\" ContentType=\"\(wml).numbering+xml\"/>" }
        if hasNotes {
            x += "<Override PartName=\"/word/footnotes.xml\" ContentType=\"\(wml).footnotes+xml\"/>"
            x += "<Override PartName=\"/word/endnotes.xml\" ContentType=\"\(wml).endnotes+xml\"/>"
        }
        for part in ctx.parts {
            x += "<Override PartName=\"/word/\(part.file)\" ContentType=\"\(part.contentType)\"/>"
        }
        x += "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>"
        x += "<Override PartName=\"/docProps/app.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.extended-properties+xml\"/>"
        if hasCustomProperties {
            x += "<Override PartName=\"/docProps/custom.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.custom-properties+xml\"/>"
        }
        return x + "</Types>"
    }

    func rootRels(hasCustomProperties: Bool) -> String {
        var x = Self.xmlDeclaration + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>\
        <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
        <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
        """
        if hasCustomProperties {
            x += "<Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/custom-properties\" Target=\"docProps/custom.xml\"/>"
        }
        return x + "</Relationships>"
    }

    /// Name of the custom document property that stores Ktav's header/footer settings, so a .docx
    /// keeps them when it is emailed or synced (Word preserves custom properties as well).
    public static let headerFooterProperty = "KtavHeaderFooter"
    /// `Application` in docProps/app.xml: exactly what every version of Ktav has written.
    public static let applicationName = "Ktav"

    func customXML(_ model: DocModel) -> String? {
        guard !model.headerFooter.isDefault,
              let json = try? JSONEncoder().encode(model.headerFooter),
              let text = String(data: json, encoding: .utf8) else { return nil }
        return Self.xmlDeclaration + """
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/custom-properties" \
        xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">\
        <property fmtid="{D5CDD505-2E9C-101B-9397-08002B2CF9AE}" pid="2" name="\(Self.headerFooterProperty)">\
        <vt:lpwstr>\(Self.esc(text))</vt:lpwstr></property></Properties>
        """
    }

    func relationshipsXML(_ rels: [Context.Rel]) -> String {
        var x = Self.xmlDeclaration + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        for r in rels {
            x += "<Relationship Id=\"\(r.id)\" Type=\"\(r.type)\" Target=\"\(Self.esc(r.target))\""
            if r.external { x += " TargetMode=\"External\"" }
            x += "/>"
        }
        return x + "</Relationships>"
    }

    func coreXML(_ model: DocModel, now: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let stamp = f.string(from: now)
        var x = Self.xmlDeclaration + """
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
        xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
        """
        if let t = model.title, !t.isEmpty { x += "<dc:title>\(Self.esc(t))</dc:title>" }
        if let a = model.author, !a.isEmpty { x += "<dc:creator>\(Self.esc(a))</dc:creator>" }
        x += "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:created>"
        x += "<dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:modified>"
        return x + "</cp:coreProperties>"
    }

    /// `Application` = "Ktav" tells Ktav that it wrote the file (see `DocxInfo.writtenByKtav`).
    let appXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>\(DocxWriter.applicationName)</Application></Properties>
    """

    /// settings.xml, children in CT_Settings order.
    func settingsXML(_ model: DocModel, _ ctx: Context) -> String {
        var x = Self.xmlDeclaration + "<w:settings xmlns:w=\"\(Self.wNS)\">"
        x += "<w:zoom w:percent=\"100\"/>"
        x += "<w:defaultTabStop w:val=\"720\"/>"
        // Legacy headers have no even-page part: the setting would blank them on even pages.
        if model.evenAndOddHeaders && (ctx.richHeaders || model.headerFooter.isEmpty) { x += "<w:evenAndOddHeaders/>" }
        x += "<w:characterSpacingControl w:val=\"doNotCompress\"/>"
        if ctx.hasNotes {
            // Word requires the separator notes to be listed when the document has notes.
            x += "<w:footnotePr><w:footnote w:id=\"-1\"/><w:footnote w:id=\"0\"/></w:footnotePr>"
            x += "<w:endnotePr><w:endnote w:id=\"-1\"/><w:endnote w:id=\"0\"/></w:endnotePr>"
        }
        x += "<w:compat><w:compatSetting w:name=\"compatibilityMode\" w:uri=\"http://schemas.microsoft.com/office/word\" w:val=\"15\"/></w:compat>"
        return x + "</w:settings>"
    }
}
