import Foundation

public enum DocxReadError: Error, Equatable {
    /// The data is not a ZIP archive.
    case notAZip
    /// The archive has no main document part (`word/document.xml`).
    case missingDocumentPart
    /// The main document part is not well-formed XML.
    case malformedXML(part: String)
}

/// Reads Office Open XML word-processing documents (.docx) into a `DocModel`.
///
/// What is kept: styles (basedOn chains and theme fonts resolved), direct paragraph and run
/// formatting (with Word's complex-script properties for Hebrew/Arabic), numbering, tables (grid,
/// spans, merges, shading, nested tables), images (inline, anchored and VML), hyperlinks, fields
/// (PAGE / NUMPAGES / SECTIONPAGES computed, HYPERLINK as links, others as their displayed result
/// with their instruction in `DocRun.complexField`; a field nested in another's result is plain
/// result text), footnotes and endnotes, headers and footers, sections and page setup, document
/// properties.
///
/// Conventions (shared with `DocxWriter`): paragraph alignment, indents and tab stops are
/// logical — in a `w:bidi` paragraph "left" is the start (right-hand) edge. A page break becomes
/// U+000C, a line break U+2028, a tab "\t". A column break becomes U+000C in a one-column section
/// and U+2028 in a multi-column one.
///
/// Every section's properties are kept (`DocParagraph.section`; the final section's on `DocModel`).
/// Hidden text (`w:vanish`) is kept with `DocRun.hidden`; bookmarks are kept per paragraph.
///
/// Content that has no place in the model: tracked deletions are dropped and insertions kept;
/// comments are ignored; text boxes are flattened into paragraphs that follow the paragraph that
/// anchors them; equations become plain text; shapes, charts and SmartArt without a picture are
/// skipped. In a table cell, paragraphs before the first nested table go to `paragraphs` and
/// everything from the first nested table on (tables and later paragraphs, in order) goes to
/// `nestedBlocks`.
public struct DocxReader {
    public init() {}

    public func read(_ data: Data) throws -> DocModel {
        guard let zip = ZipReader(data: data) else { throw DocxReadError.notAZip }
        return try read(zip: zip)
    }

    /// Reads an archive that is already open (shared with `DocxInspector.inspect(zip:)`, so a
    /// .docx is unzipped once).
    public func read(zip: ZipReader) throws -> DocModel {
        let session = try DocxReadSession(package: DocxPackage(zip: zip))
        return session.read()
    }
}

// MARK: - Session

final class DocxReadSession {
    struct Part {
        let path: String
        let rels: [String: DocxPackage.Relationship]
    }

    /// Per-story state (body, a header, a note, a text box): open complex fields.
    final class Story {
        let part: Part
        let allowNotes: Bool
        /// The main document story (and text boxes in it): column breaks depend on its sections.
        var isBody = false
        var fields: [FieldFrame] = []
        init(part: Part, allowNotes: Bool) { self.part = part; self.allowNotes = allowNotes }
    }

    struct FieldFrame {
        enum Kind: Equatable {
            case computed(DocField.Kind, DocNumberFormat?)
            case hyperlink(link: String?, anchor: String?)
            case other
        }
        var instruction = ""
        var inResult = false
        var kind: Kind = .other
        var resultText = ""
        var resultFormat: DocRun?
        var beginFormat: DocRun?
        /// A legacy check box form field (FORMCHECKBOX): checked or not.
        var checkBox: Bool?
        /// Another field began inside this field's instruction (`IF { MERGEFIELD x } = …`): the
        /// instruction text is incomplete, so the field is kept as its result only.
        var instructionHasField = false
        /// `DocComplexField.id` of the result runs, assigned when the first one is emitted.
        var complexId: Int?

        /// The field is kept as a `DocComplexField` around its result runs (set when its result
        /// starts, see `startResult()`).
        var keepsInstruction = false
        /// The paragraph ended inside the instruction (an IF field's text may hold paragraph
        /// marks): the field waits for its `separate`/`end` in a later paragraph; its instruction
        /// is not kept (the paragraph marks are gone from it). `resumed`: something of the field
        /// followed. Content right after the cut, or an end mark before anything of the field,
        /// shows that the field never ended (damaged input): it is dropped.
        var suspended = false
        var resumed = false

        /// The instruction is complete: classify the field. Kept as a `DocComplexField`: fields
        /// other than PAGE/NUMPAGES/SECTIONPAGES (`DocField`) and HYPERLINK (links) whose
        /// instruction is whole. Check boxes stay characters; EMBED (an OLE object's field) is not
        /// kept without its object.
        mutating func startResult() {
            inResult = true
            resumed = true
            kind = DocxReadSession.classify(instruction)
            guard kind == .other, checkBox == nil, !instructionHasField, !suspended else { return }
            let first = DocxReadSession.fieldTokens(instruction).first?.text.uppercased() ?? ""
            keepsInstruction = first == "FORMTEXT" || (!first.isEmpty && first != "EMBED" && !first.hasPrefix("FORM"))
        }
    }

    struct LinkContext {
        var link: String?
        var anchor: String?
    }

    /// Table-style formatting that applies to a cell's paragraphs.
    struct TableContext {
        var pPr = DocxPPr()
        var rPr = DocxRPr()
    }

    final class ParagraphBuilder {
        var runs: [DocRun] = []
        var extraBlocks: [DocBlock] = []
        /// Bookmarks that start in the paragraph (`bookmarkNames`: the same names, for lookup).
        var bookmarks: [String] = []
        var bookmarkNames = Set<String>()
        let isRTL: Bool
        let baseRPr: DocxRPr
        let story: Story
        let depth: Int
        init(isRTL: Bool, baseRPr: DocxRPr, story: Story, depth: Int) {
            self.isRTL = isRTL; self.baseRPr = baseRPr; self.story = story; self.depth = depth
        }
    }

    struct SectionMark {
        var node: XNode
        var blockIndex: Int?
    }

    static let maxDepth = 48

    let package: DocxPackage
    let documentPath: String
    let document: XNode
    let documentPart: Part
    let rootRels: [String: DocxPackage.Relationship]
    var theme: DocxTheme
    let parser: DocxPropertyParser
    let formatter: DocxFormatter
    let styles: DocxStyleSheet
    let numbering: DocxNumbering
    let settings: XNode?

    private var listCache: [Int: (list: DocList, indents: [Int: DocxPPr])?] = [:]
    private var usedLists = Set<Int>()
    private var notesRoots: [DocNote.Kind: (part: Part, byId: [String: XNode])?] = [:]
    private var noteCache: [String: [DocBlock]] = [:]
    var imageCache: [String: Data] = [:]
    private var headerCache: [String: [DocBlock]] = [:]
    private var rtlParagraphs = 0
    private var ltrParagraphs = 0
    /// Body sections in order: does each have more than one column? `sectionCursor` is the
    /// section being read.
    private var multiColumnSections: [Bool] = []
    private var sectionCursor = 0
    /// Bookmarks that start between paragraphs (or before a table): they go to the next paragraph.
    var pendingBookmarks: [String] = []
    /// The same names, for lookup (a document may have tens of thousands of bookmarks).
    private var pendingBookmarkNames = Set<String>()
    /// The last `DocComplexField.id` given out (ids are unique within the document).
    private var nextComplexFieldId = 0

    init(package: DocxPackage) throws {
        self.package = package
        rootRels = package.relationships(of: "")
        var docPath = DocxPackage.first(rootRels, kind: "officeDocument")?.target ?? "word/document.xml"
        if !package.contains(docPath) { docPath = "word/document.xml" }
        guard let docData = package.data(docPath) else { throw DocxReadError.missingDocumentPart }
        guard let doc = XMLDOMBuilder.parse(docData) else { throw DocxReadError.malformedXML(part: docPath) }
        documentPath = docPath
        document = doc
        let rels = package.relationships(of: docPath)
        documentPart = Part(path: docPath, rels: rels)

        func part(_ kind: String) -> XNode? {
            DocxPackage.first(rels, kind: kind).flatMap { package.xml($0.target) }
        }
        settings = part("settings")
        var theme = DocxTheme(part("theme"))
        if let map = settings?.child(.w, "clrSchemeMapping") {
            for a in map.attrs where a.ns == .w { theme.colorMapping[a.name] = a.value }
        }
        if let bidiLang = settings?.child(.w, "themeFontLang")?.w("bidi")?.lowercased() {
            if bidiLang.hasPrefix("ar") || bidiLang.hasPrefix("fa") || bidiLang.hasPrefix("ur") { theme.complexScript = "Arab" }
        }
        self.theme = theme
        var parser = DocxPropertyParser(theme: theme)
        let stylesRoot = part("styles")
        if let sz = stylesRoot?.child(.w, "docDefaults")?.child(.w, "rPrDefault")?.child(.w, "rPr")?.child(.w, "sz"),
           let v = XVal.points(sz.val, divisor: 2), v > 0 {
            parser.defaultFontSize = v
        }
        self.parser = parser
        formatter = DocxFormatter(theme: theme)
        styles = DocxStyleSheet(stylesRoot, parser: parser)
        numbering = DocxNumbering(part("numbering"))
    }

    // MARK: Whole document

    func read() -> DocModel {
        var model = DocModel()
        let body = document.child(.w, "body") ?? document
        let story = Story(part: documentPart, allowNotes: true)
        story.isBody = true
        multiColumnSections = Self.sectionProperties(in: body, depth: 0).map { Self.columns($0) != nil }
        var blocks: [DocBlock] = []
        var sections: [SectionMark]? = []
        readBlocks(body, story: story, table: nil, depth: 0, into: &blocks, sections: &sections)
        flushBookmarks(into: &blocks)
        var marks = sections ?? []
        if let final = body.child(.w, "sectPr") { marks.append(SectionMark(node: final, blockIndex: nil)) }

        // Ktav's own header/footer settings (docProps/custom.xml). When Ktav wrote the file, its
        // header and footer parts were generated from these settings, so they are not read again.
        var ktavOwnHeaders = false
        if let settings = ktavHeaderFooterSettings() {
            model.headerFooter = settings
            let appPath = DocxPackage.first(rootRels, kind: "extended-properties")?.target ?? "docProps/app.xml"
            if let app = package.data(appPath), PropertiesParser.parse(app).application == DocxWriter.applicationName {
                ktavOwnHeaders = true
            }
        }

        // Every section's properties, headers and footers inherited from earlier sections.
        var headerRefs: [String: String] = [:], footerRefs: [String: String] = [:]
        let docSections = marks.map { mark in
            section(mark.node, headerRefs: &headerRefs, footerRefs: &footerRefs, readHeaders: !ktavOwnHeaders)
        }
        // A paragraph that carries section N's properties is followed by the break into section
        // N + 1, whose own `w:type` says how it starts.
        for (i, mark) in marks.enumerated() where i + 1 < marks.count {
            guard let idx = mark.blockIndex, idx < blocks.count, case .paragraph(var p) = blocks[idx] else { continue }
            p.sectionBreak = Self.sectionType(marks[i + 1].node)
            p.section = docSections[i]
            blocks[idx] = .paragraph(p)
        }
        model.blocks = blocks

        // The final section's page setup and headers/footers are the document's.
        if let last = docSections.last {
            model.page = last.page
            model.headerDistance = last.headerDistance
            model.footerDistance = last.footerDistance
            model.pageNumberStart = last.pageNumberStart
            model.pageNumberFormat = last.pageNumberFormat
            model.differentFirstPage = last.differentFirstPage
            model.rtlSection = last.rtl
            model.columns = last.columns
            model.sectionExtraXML = last.extraXML
            model.headers = last.headers
            model.footers = last.footers
        }
        model.evenAndOddHeaders = XVal.bool(settings?.child(.w, "evenAndOddHeaders")) ?? false

        // Styles, lists and defaults.
        let normalId = styles.paragraphStyleId(nil)
        let normal = styles.paragraphStyle(normalId)
        let normalPPr = styles.defaultsP.applying(normal.pPr)
        let normalRPr = styles.defaultsR.applying(normal.rPr)
        let complexDefault = (normalPPr.bidi ?? false) || rtlParagraphs > ltrParagraphs
        let defaultRun = formatter.run(normalRPr, complex: complexDefault)
        model.defaultFontFamily = defaultRun.fontFamily ?? DocxFormatter.fallbackFont
        model.defaultFontSize = defaultRun.fontSize ?? DocxFormatter.fallbackSize
        model.defaultLanguage = styles.defaultsR.langBidi ?? styles.defaultsR.lang
        model.defaultLatinLanguage = styles.defaultsR.lang.flatMap { $0.isEmpty ? nil : $0 }
        model.defaultEastAsianLanguage = styles.defaultsR.langEastAsia.flatMap { $0.isEmpty ? nil : $0 }
        model.styles = styles.docStyles(formatter: formatter, lists: { [unowned self] id in self.list(id)?.list })
        for s in model.styles { if let l = s.paragraph.list { usedLists.insert(l.listId) } }
        model.lists = usedLists.sorted().compactMap { list($0)?.list }

        readProperties(into: &model)
        return model
    }

    static func sectionType(_ sectPr: XNode) -> DocSectionBreak {
        switch sectPr.child(.w, "type")?.val ?? "nextPage" {
        case "continuous", "nextColumn": return .continuous
        case "evenPage": return .evenPage
        case "oddPage": return .oddPage
        default: return .nextPage
        }
    }

    private func ktavHeaderFooterSettings() -> HeaderFooterSettings? {
        let path = DocxPackage.first(rootRels, kind: "custom-properties")?.target ?? "docProps/custom.xml"
        guard let data = package.data(path),
              let json = PropertiesParser.parse(data).properties[DocxWriter.headerFooterProperty] else { return nil }
        return (try? JSONDecoder().decode(HeaderFooterSettings.self, from: Data(json.utf8)))?.validatedForDocument
    }

    /// The `w:sectPr` elements of the body in document order (as `readBlocks` meets them).
    static func sectionProperties(in container: XNode, depth: Int) -> [XNode] {
        guard depth < maxDepth else { return [] }
        var out: [XNode] = []
        for c in container.children where c.ns == .w {
            switch c.name {
            case "p":
                if let s = c.child(.w, "pPr")?.child(.w, "sectPr") { out.append(s) }
            case "sdt":
                if let content = c.child(.w, "sdtContent") { out += sectionProperties(in: content, depth: depth + 1) }
            case "customXml", "ins", "moveTo", "smartTag":
                out += sectionProperties(in: c, depth: depth + 1)
            case "sectPr":
                if depth == 0 { out.append(c) }
            default:
                break
            }
        }
        return out
    }

    /// `w:cols` with more than one column (nil for a single column).
    static func columns(_ sectPr: XNode) -> DocColumns? {
        guard let c = sectPr.child(.w, "cols") else { return nil }
        let cols = c.children(.w, "col")
        let equalAttr = c.w("equalWidth").map(XVal.onOff)
        let separator = c.w("sep").map(XVal.onOff) ?? false
        if equalAttr == false || (equalAttr == nil && cols.count > 1), !cols.isEmpty {
            let widths = cols.prefix(63).map { max(0, XVal.twips($0.w("w")) ?? 0) }
            guard widths.count > 1 else { return nil }
            let space = max(0, XVal.twips(cols.first?.w("space")) ?? 0)
            return DocColumns(count: widths.count, space: space, separator: separator, widths: widths)
        }
        let count = max(1, min(63, XVal.int(c.w("num")) ?? 1))
        guard count > 1 else { return nil }
        return DocColumns(count: count, space: max(0, XVal.twips(c.w("space")) ?? 36), separator: separator)
    }

    /// Page size and margins of a section.
    func pageGeometry(_ sectPr: XNode) -> PageGeometry {
        var width = 612.0, height = 792.0
        if let sz = sectPr.child(.w, "pgSz") {
            if let w = XVal.twips(sz.w("w")), w > 36 { width = min(w, 4000) }
            if let h = XVal.twips(sz.w("h")), h > 36 { height = min(h, 4000) }
            if sz.w("orient") == "landscape" && width < height { swap(&width, &height) }
        }
        var margins = PageMargins.normal
        if let m = sectPr.child(.w, "pgMar") {
            if let v = XVal.twips(m.w("top")) { margins.top = abs(v) }
            if let v = XVal.twips(m.w("bottom")) { margins.bottom = abs(v) }
            if let v = XVal.twips(m.w("left") ?? m.w("start")) { margins.left = max(0, v) }
            if let v = XVal.twips(m.w("right") ?? m.w("end")) { margins.right = max(0, v) }
            if let g = XVal.twips(m.w("gutter")), g > 0 {
                if XVal.bool(sectPr.child(.w, "rtlGutter")) == true { margins.right += g } else { margins.left += g }
            }
        }
        if let paper = PaperSize.matching(width: width, height: height) {
            // Snap to the exact paper size (twips round A4 to 595.3 × 841.9).
            return PageGeometry(paper: paper, orientation: width > height ? .landscape : .portrait, margins: margins)
        }
        return PageGeometry(width: width, height: height, margins: margins)
    }

    /// One section's properties. Header/footer references a section does not state are inherited
    /// from the previous section (`headerRefs`/`footerRefs` carry them from section to section).
    private func section(_ sectPr: XNode, headerRefs: inout [String: String], footerRefs: inout [String: String],
                         readHeaders: Bool) -> DocSection {
        var s = DocSection(start: Self.sectionType(sectPr), page: pageGeometry(sectPr))
        if let m = sectPr.child(.w, "pgMar") {
            if let v = XVal.twips(m.w("header")) { s.headerDistance = max(0, v) }
            if let v = XVal.twips(m.w("footer")) { s.footerDistance = max(0, v) }
        }
        if let n = sectPr.child(.w, "pgNumType") {
            s.pageNumberStart = XVal.int(n.w("start")).map { max(0, $0) }
            if let fmt = n.w("fmt") {
                let f = DocxNumbering.format(fmt, custom: nil)
                s.pageNumberFormat = f == .decimal ? nil : f
            }
        }
        s.differentFirstPage = XVal.bool(sectPr.child(.w, "titlePg")) ?? false
        s.rtl = XVal.bool(sectPr.child(.w, "bidi")) ?? false
        s.columns = Self.columns(sectPr)
        s.extraXML = Self.sectionExtraXML(sectPr)

        guard readHeaders else { return s }
        for ref in sectPr.children(.w, "headerReference") { if let id = ref.attr(.r, "id") { headerRefs[ref.w("type") ?? "default"] = id } }
        for ref in sectPr.children(.w, "footerReference") { if let id = ref.attr(.r, "id") { footerRefs[ref.w("type") ?? "default"] = id } }
        func set(_ refs: [String: String]) -> DocHeaderFooterSet {
            var set = DocHeaderFooterSet()
            set.primary = refs["default"].flatMap(headerFooterBlocks)
            set.first = refs["first"].flatMap(headerFooterBlocks)
            set.even = refs["even"].flatMap(headerFooterBlocks)
            return set
        }
        s.headers = set(headerRefs)
        s.footers = set(footerRefs)
        return s
    }

    /// Section properties kept verbatim (`DocSection.extraXML`): page borders, line numbering and
    /// vertical alignment, in schema order.
    static let sectionExtraElements = ["pgBorders", "lnNumType", "vAlign"]

    static func sectionExtraXML(_ sectPr: XNode) -> String? {
        let xml = sectionExtraElements.compactMap { sectPr.child(.w, $0)?.wordprocessingXML() }.joined()
        return xml.isEmpty ? nil : xml
    }

    private func headerFooterBlocks(_ rid: String) -> [DocBlock]? {
        guard let rel = documentPart.rels[rid], !rel.isExternal else { return nil }
        if let cached = headerCache[rel.target] { return cached }
        guard let root = package.xml(rel.target) else { return nil }
        let part = Part(path: rel.target, rels: package.relationships(of: rel.target))
        let story = Story(part: part, allowNotes: false)
        var blocks: [DocBlock] = []
        var none: [SectionMark]?
        readBlocks(root, story: story, table: nil, depth: 1, into: &blocks, sections: &none)
        flushBookmarks(into: &blocks)
        headerCache[rel.target] = blocks
        return blocks
    }

    private func readProperties(into model: inout DocModel) {
        let corePath = DocxPackage.first(rootRels, kind: "core-properties")?.target ?? "docProps/core.xml"
        guard let core = package.xml(corePath) else { return }
        func value(_ name: String) -> String? {
            guard let n = core.children.first(where: { $0.name == name && ($0.ns == .dc || $0.ns == .cp) }) else { return nil }
            let t = n.allText.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        model.title = value("title")
        model.author = value("creator")
    }

    // MARK: Lists

    func list(_ numId: Int) -> (list: DocList, indents: [Int: DocxPPr])? {
        if let cached = listCache[numId] { return cached }
        let l = numbering.list(numId, styles: styles, parser: parser, formatter: formatter)
        listCache[numId] = l
        return l
    }

    // MARK: Blocks

    func readBlocks(_ container: XNode, story: Story, table: TableContext?, depth: Int,
                    into out: inout [DocBlock], sections: inout [SectionMark]?) {
        guard depth < Self.maxDepth else { return }
        for c in container.children where c.ns == .w {
            switch c.name {
            case "p":
                let (para, extra, sectPr) = readParagraph(c, story: story, table: table, depth: depth)
                if let sectPr, sections != nil {
                    // Text boxes anchored here go before the section break.
                    out.append(contentsOf: extra)
                    out.append(.paragraph(para))
                    sections?.append(SectionMark(node: sectPr, blockIndex: out.count - 1))
                    sectionCursor += 1
                } else {
                    out.append(.paragraph(para))
                    out.append(contentsOf: extra)
                }
            case "bookmarkStart":
                addPendingBookmark(c)
            case "tbl":
                if let t = readTable(c, story: story, depth: depth + 1) { out.append(.table(t)) }
            case "sdt":
                if let content = c.child(.w, "sdtContent") {
                    readBlocks(content, story: story, table: table, depth: depth + 1, into: &out, sections: &sections)
                }
            case "customXml", "ins", "moveTo", "smartTag":
                readBlocks(c, story: story, table: table, depth: depth + 1, into: &out, sections: &sections)
            default:
                break
            }
        }
    }

    func addPendingBookmark(_ node: XNode) {
        if let name = Self.bookmarkName(node), pendingBookmarkNames.insert(name).inserted { pendingBookmarks.append(name) }
    }

    /// Bookmarks still pending at the end of a story or container go to its last paragraph.
    func flushBookmarks(into blocks: inout [DocBlock]) {
        guard !pendingBookmarks.isEmpty else { return }
        defer { pendingBookmarks = []; pendingBookmarkNames = [] }
        guard let i = blocks.lastIndex(where: { if case .paragraph = $0 { return true } else { return false } }),
              case .paragraph(var p) = blocks[i] else { return }
        let present = Set(p.bookmarks)
        p.bookmarks += pendingBookmarks.filter { !present.contains($0) }
        blocks[i] = .paragraph(p)
    }

    /// The name of a `w:bookmarkStart` worth keeping (not Word's "_GoBack" cursor position).
    static func bookmarkName(_ node: XNode) -> String? {
        guard let name = node.w("name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
              name != "_GoBack" else { return nil }
        return name
    }

    // MARK: Paragraphs

    func readParagraph(_ p: XNode, story: Story, table: TableContext?, depth: Int) -> (DocParagraph, [DocBlock], XNode?) {
        let pPrNode = p.child(.w, "pPr")
        let direct = parser.pPr(pPrNode)
        let styleId = styles.paragraphStyleId(direct.styleId)
        let style = styles.paragraphStyle(styleId)

        var basePPr = styles.defaultsP
        var baseRPr = styles.defaultsR
        if let table {
            basePPr.apply(table.pPr)
            baseRPr.applyStyle(table.rPr)
        }
        basePPr.apply(style.pPr)
        baseRPr.applyStyle(style.rPr)

        var final = basePPr
        var listRef: DocListRef?
        let numId = direct.numId ?? basePPr.numId
        if let n = numId, n > 0, let info = list(n) {
            let level = max(0, min(8, direct.ilvl ?? basePPr.ilvl ?? 0))
            listRef = DocListRef(listId: n, level: level)
            usedLists.insert(n)
            // Word: direct indents > numbering level > paragraph style (unless the style itself
            // brings both the numbering and its own indents).
            if direct.numId != nil || !style.pPr.hasIndent {
                let key = info.indents[level] != nil ? level : (info.indents.keys.filter { $0 <= level }.max() ?? level)
                if let ind = info.indents[key] { final.applyIndent(ind) }
            }
        }
        final.apply(direct)

        var para = DocParagraph()
        formatter.apply(final, to: &para)
        para.styleId = direct.styleId != nil ? styleId : nil
        para.list = listRef

        let markDirect = parser.rPr(pPrNode?.child(.w, "rPr"))
        let markRPr = styles.runProperties(base: baseRPr, direct: markDirect)
        para.markRun = formatter.run(markRPr, complex: para.isRTL || markRPr.rtl == true || markRPr.complexScript == true)

        let builder = ParagraphBuilder(isRTL: para.isRTL, baseRPr: baseRPr, story: story, depth: depth)
        // Taken before the content: notes and text boxes read inside it have their own paragraphs.
        builder.bookmarks = pendingBookmarks
        builder.bookmarkNames = pendingBookmarkNames
        pendingBookmarks = []
        pendingBookmarkNames = []
        readInline(p, builder, link: LinkContext(), depth: 0)
        closeFields(atEndOf: builder)
        para.runs = Self.merged(builder.runs)
        para.bookmarks = builder.bookmarks

        if !para.runs.isEmpty {
            if para.isRTL { rtlParagraphs += 1 } else { ltrParagraphs += 1 }
        }
        return (para, builder.extraBlocks, pPrNode?.child(.w, "sectPr"))
    }

    /// Joins neighbouring text runs with identical formatting.
    static func merged(_ runs: [DocRun]) -> [DocRun] {
        var out: [DocRun] = []
        out.reserveCapacity(runs.count)
        var pending: DocRun?
        var pendingText = ""
        func flush() {
            if var p = pending {
                p.content = .text(pendingText)
                out.append(p)
            }
            pending = nil
            pendingText = ""
        }
        for r in runs {
            if case .text(let t) = r.content {
                if t.isEmpty { continue }
                if let p = pending, p.sameFormatting(as: r), p.complexField == r.complexField {
                    pendingText += t
                } else {
                    flush()
                    pending = r
                    pendingText = t
                }
            } else {
                flush()
                out.append(r)
            }
        }
        flush()
        return out
    }

    // MARK: Inline content

    func readInline(_ node: XNode, _ pb: ParagraphBuilder, link: LinkContext, depth: Int) {
        guard depth < Self.maxDepth else { return }
        for c in node.children {
            if c.ns == .m {
                if c.name == "oMath" || c.name == "oMathPara" { readMath(c, pb, link: link) }
                continue
            }
            guard c.ns == .w else { continue }
            switch c.name {
            case "r":
                readRun(c, pb, link: link)
            case "hyperlink":
                readInline(c, pb, link: hyperlink(c, part: pb.story.part, inherited: link), depth: depth + 1)
            case "fldSimple":
                var frame = FieldFrame()
                frame.instruction = c.w("instr") ?? ""
                frame.startResult()
                for i in pb.story.fields.indices where !pb.story.fields[i].inResult { pb.story.fields[i].instructionHasField = true }
                pb.story.fields.append(frame)
                let mark = pb.story.fields.count
                readInline(c, pb, link: link, depth: depth + 1)
                // Close the simple field (and anything left open inside it).
                while pb.story.fields.count >= mark, let f = pb.story.fields.popLast() {
                    finishField(f, pb, link: link)
                }
            case "ins", "moveTo", "smartTag", "customXml", "dir", "bdo":
                readInline(c, pb, link: link, depth: depth + 1)
            case "sdt":
                if let content = c.child(.w, "sdtContent") { readInline(content, pb, link: link, depth: depth + 1) }
            case "bookmarkStart":
                if let name = Self.bookmarkName(c), pb.bookmarkNames.insert(name).inserted { pb.bookmarks.append(name) }
            default:
                break   // w:del, w:moveFrom, bookmark ends, proofErr, comment ranges, pPr …
            }
        }
    }

    private func hyperlink(_ h: XNode, part: Part, inherited: LinkContext) -> LinkContext {
        var ctx = LinkContext()
        let anchor = h.w("anchor").flatMap { $0.isEmpty ? nil : $0 }
        if let rid = h.attr(.r, "id"), let rel = part.rels[rid] {
            var url = rel.target
            if let anchor, !url.contains("#") { url += "#" + anchor }
            ctx.link = url
        } else if let anchor {
            ctx.anchor = anchor
        } else {
            return inherited
        }
        return ctx
    }

    struct RunFormats {
        let latin: DocRun
        let complex: DocRun?   // nil when identical to latin
        let forceComplex: Bool
        let eff: DocxRPr
        /// Formatting for non-text content (images, fields, note marks): complex-script
        /// properties when the run is marked right-to-left.
        var base: DocRun { forceComplex ? (complex ?? latin) : latin }
    }

    func formats(_ eff: DocxRPr) -> RunFormats {
        let latin = formatter.run(eff, complex: false)
        let complex = formatter.run(eff, complex: true)
        let force = eff.rtl == true || eff.complexScript == true
        return RunFormats(latin: latin, complex: complex.sameFormatting(as: latin) ? nil : complex,
                          forceComplex: force, eff: eff)
    }

    func readRun(_ r: XNode, _ pb: ParagraphBuilder, link: LinkContext) {
        let direct = parser.rPr(r.child(.w, "rPr"))
        let eff = styles.runProperties(base: pb.baseRPr, direct: direct)
        var cached: RunFormats?
        func fmt() -> RunFormats {
            if let c = cached { return c }
            let f = formats(eff)
            cached = f
            return f
        }

        for c in r.children where c.ns == .w {
            switch c.name {
            case "t":
                emitText(c.text, fmt(), pb, link: link)
            case "tab", "ptab":
                emitText("\t", fmt(), pb, link: link)
            case "br":
                switch c.w("type") ?? "textWrapping" {
                case "page": emitText("\u{000C}", fmt(), pb, link: link)
                case "column":
                    // A column break: a page break unless the section has several columns.
                    let multiColumn = pb.story.isBody && sectionCursor < multiColumnSections.count
                        && multiColumnSections[sectionCursor]
                    emitText(multiColumn ? "\u{2028}" : "\u{000C}", fmt(), pb, link: link)
                default: emitText("\u{2028}", fmt(), pb, link: link)
                }
            case "cr":
                emitText("\u{2028}", fmt(), pb, link: link)
            case "noBreakHyphen":
                emitText("\u{2011}", fmt(), pb, link: link)
            case "softHyphen":
                emitText("\u{00AD}", fmt(), pb, link: link)
            case "sym":
                emitSymbol(c, fmt(), pb, link: link)
            case "fldChar":
                fieldChar(c, fmt(), pb, link: link)
            case "instrText":
                if let i = pb.story.fields.indices.last, !pb.story.fields[i].inResult {
                    pb.story.fields[i].instruction += c.text
                    pb.story.fields[i].resumed = true
                }
            case "footnoteReference", "endnoteReference":
                guard pb.story.allowNotes, let id = c.w("id") else { continue }
                let kind: DocNote.Kind = c.name == "footnoteReference" ? .footnote : .endnote
                guard let blocks = noteBlocks(kind, id: id) else { continue }
                emitRun(fmt().base.withContent(.note(DocNote(kind: kind, blocks: blocks))), pb, link: link)
            case "drawing":
                readDrawing(c, fmt(), pb, link: link)
            case "pict", "object":
                readVML(c, fmt(), pb, link: link)
            case "pgNum":
                emitRun(fmt().base.withContent(.field(DocField(kind: .page))), pb, link: link)
            case "ruby":
                if let base = c.child(.w, "rubyBase") { readInline(base, pb, link: link, depth: 1) }
            default:
                break
            }
        }
    }

    // MARK: Emission (field-aware)

    /// Where content currently goes: nowhere (inside a field instruction), into a computed
    /// field's result, or into the paragraph (with the innermost HYPERLINK field's target).
    /// `.paragraph` carries the index of the outermost field kept as a `DocComplexField`, if any:
    /// fields nested in its result (a table of contents' PAGEREFs) become plain result text.
    private enum Sink {
        case drop
        case fieldResult(Int)
        case paragraph(LinkContext?, complex: Int?)
    }

    private func sink(_ story: Story) -> Sink {
        // Content right after an instruction that its paragraph's end cut: the field never ended.
        while let last = story.fields.last, last.suspended, !last.inResult { story.fields.removeLast() }
        guard !story.fields.isEmpty else { return .paragraph(nil, complex: nil) }
        var fieldLink: LinkContext?
        var computed: Int?
        var complex: Int?
        for (i, f) in story.fields.enumerated() {
            if !f.inResult {
                if f.suspended { continue }
                return .drop
            }
            switch f.kind {
            case .computed: computed = i
            case .hyperlink(let link, let anchor): fieldLink = LinkContext(link: link, anchor: anchor)
            case .other: if complex == nil && f.keepsInstruction { complex = i }
            }
        }
        if let computed { return .fieldResult(computed) }
        return .paragraph(fieldLink, complex: complex)
    }

    func emitRun(_ run: DocRun, _ pb: ParagraphBuilder, link: LinkContext) {
        switch sink(pb.story) {
        case .drop:
            return
        case .fieldResult(let i):
            if case .text(let t) = run.content { pb.story.fields[i].resultText += t }
            if pb.story.fields[i].resultFormat == nil { pb.story.fields[i].resultFormat = run.withContent(.text("")) }
        case .paragraph(let fieldLink, let complex):
            var r = run
            let l = fieldLink ?? link
            if l.link != nil || l.anchor != nil {
                r.link = l.link
                r.anchor = l.anchor
            }
            if let i = complex {
                let id: Int
                if let existing = pb.story.fields[i].complexId {
                    id = existing
                } else {
                    nextComplexFieldId += 1
                    id = nextComplexFieldId
                    pb.story.fields[i].complexId = id
                }
                r.complexField = DocComplexField(id: id, instruction: pb.story.fields[i].instruction)
            }
            pb.runs.append(r)
        }
    }

    func emitText(_ text: String, _ f: RunFormats, _ pb: ParagraphBuilder, link: LinkContext) {
        guard !text.isEmpty else { return }
        if case .drop = sink(pb.story) { return }
        // Text in a symbol font (Symbol, Wingdings): map what has a Unicode equivalent.
        if let family = f.latin.fontFamily, DocxSymbols.isSymbolFont(family) {
            emitSymbolText(text, f, pb, link: link)
            return
        }
        if f.forceComplex {
            emitRun(f.complex.map { $0.withContent(.text(text)) } ?? f.latin.withContent(.text(text)), pb, link: link)
            return
        }
        // `w:hint="cs"`: neutral and weak characters (digits, punctuation, spaces) use the
        // complex-script properties, as in Word.
        if f.eff.hint == "cs", let complex = f.complex {
            if !BidiDetector.containsRTL(text) {
                if BidiDetector.firstStrongDirection(text) == .leftToRight {
                    emitRun(eastAsian(f, text) ?? f.latin.withContent(.text(text)), pb, link: link)
                } else {
                    emitRun(complex.withContent(.text(text)), pb, link: link)
                }
                return
            }
            for piece in BidiDetector.scriptRuns(text, paragraphIsRTL: true) {
                if piece.isRTL {
                    emitRun(complex.withContent(.text(piece.text)), pb, link: link)
                } else {
                    emitRun(eastAsian(f, piece.text) ?? f.latin.withContent(.text(piece.text)), pb, link: link)
                }
            }
            return
        }
        guard let complex = f.complex, BidiDetector.containsRTL(text) else {
            emitRun(eastAsian(f, text) ?? f.latin.withContent(.text(text)), pb, link: link)
            return
        }
        // Neutral characters at the edges of a non-RTL run keep the Latin properties.
        for piece in BidiDetector.scriptRuns(text, paragraphIsRTL: false) {
            if piece.isRTL {
                emitRun(complex.withContent(.text(piece.text)), pb, link: link)
            } else {
                emitRun(eastAsian(f, piece.text) ?? f.latin.withContent(.text(piece.text)), pb, link: link)
            }
        }
    }

    /// East Asian text uses the `w:eastAsia` font.
    private func eastAsian(_ f: RunFormats, _ text: String) -> DocRun? {
        guard let ea = formatter.font(f.eff.eastAsia), ea != f.latin.fontFamily,
              text.unicodeScalars.contains(where: Self.isEastAsian) else { return nil }
        var r = f.latin.withContent(.text(text))
        r.fontFamily = ea
        return r
    }

    static func isEastAsian(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x1100...0x11FF, 0x2E80...0x9FFF, 0xA960...0xA97F, 0xAC00...0xD7FF, 0xF900...0xFAFF,
             0xFF00...0xFFEF, 0x20000...0x2FFFF: return true
        default: return false
        }
    }

    private func emitSymbolText(_ text: String, _ f: RunFormats, _ pb: ParagraphBuilder, link: LinkContext) {
        let symbolFont = f.latin.fontFamily
        var plain = f.latin
        plain.fontFamily = nonSymbolFont(pb)
        if DocxSymbols.isSymbolFont(plain.csFontFamily) { plain.csFontFamily = nil }
        var buffer = ""
        var bufferMapped = false
        func flush() {
            guard !buffer.isEmpty else { return }
            emitRun((bufferMapped ? plain : f.latin).withContent(.text(buffer)), pb, link: link)
            buffer = ""
        }
        for s in text.unicodeScalars {
            if let m = DocxSymbols.map(s.value, font: symbolFont) {
                if !bufferMapped { flush(); bufferMapped = true }
                buffer += m
            } else {
                if bufferMapped { flush(); bufferMapped = false }
                buffer.unicodeScalars.append(s)
            }
        }
        flush()
    }

    private func nonSymbolFont(_ pb: ParagraphBuilder) -> String {
        let f = formatter.latinFont(pb.baseRPr)
        if !DocxSymbols.isSymbolFont(f) { return f }
        let d = formatter.latinFont(styles.defaultsR)
        return DocxSymbols.isSymbolFont(d) ? DocxFormatter.fallbackFont : d
    }

    private func emitSymbol(_ sym: XNode, _ f: RunFormats, _ pb: ParagraphBuilder, link: LinkContext) {
        guard let hex = sym.w("char"), let code = UInt32(hex.trimmingCharacters(in: .whitespaces), radix: 16) else { return }
        let font = sym.w("font")
        if let mapped = DocxSymbols.map(code, font: font) {
            var r = f.latin.withContent(.text(mapped))
            if let family = r.fontFamily, DocxSymbols.isSymbolFont(family) { r.fontFamily = nonSymbolFont(pb) }
            if DocxSymbols.isSymbolFont(r.csFontFamily) { r.csFontFamily = nil }
            emitRun(r, pb, link: link)
            return
        }
        // Keep the character in its own font (symbol fonts are often installed with Office).
        var value = code
        if value < 0x100 && DocxSymbols.isSymbolFont(font) { value += 0xF000 }
        guard let scalar = Unicode.Scalar(value), value >= 0x20 else { return }
        var r = f.latin.withContent(.text(String(Character(scalar))))
        if let font, !font.isEmpty { r.fontFamily = font }
        emitRun(r, pb, link: link)
    }

    // MARK: Fields

    private func fieldChar(_ c: XNode, _ f: RunFormats, _ pb: ParagraphBuilder, link: LinkContext) {
        switch c.w("fldCharType") ?? "" {
        case "begin":
            guard pb.story.fields.count < 32 else { return }
            var frame = FieldFrame()
            frame.beginFormat = f.base
            // A field inside another field's instruction: the outer instruction is incomplete.
            for i in pb.story.fields.indices where !pb.story.fields[i].inResult { pb.story.fields[i].instructionHasField = true }
            if let box = c.child(.w, "ffData")?.child(.w, "checkBox") {
                frame.checkBox = XVal.bool(box.child(.w, "checked")) ?? XVal.bool(box.child(.w, "default")) ?? false
            }
            pb.story.fields.append(frame)
        case "separate":
            guard let i = pb.story.fields.indices.last, !pb.story.fields[i].inResult else { return }
            pb.story.fields[i].startResult()
        case "end":
            // Not the end of a field that stopped with its paragraph (see `FieldFrame.suspended`).
            while let last = pb.story.fields.last, last.suspended, !last.resumed { pb.story.fields.removeLast() }
            guard let frame = pb.story.fields.popLast() else { return }
            finishField(frame, pb, link: link)
        default:
            break
        }
    }

    /// Fields still open when their paragraph ends. A page-number field never goes on into the
    /// next paragraph: one without its end mark (damaged input, or the mark is in a tracked
    /// deletion) is closed here, or its result would take everything that follows in the story.
    /// A field still in its instruction waits for the rest (see `FieldFrame.suspended`).
    private func closeFields(atEndOf pb: ParagraphBuilder) {
        var closed: [FieldFrame] = []
        for i in pb.story.fields.indices.reversed() {
            let frame = pb.story.fields[i]
            if frame.checkBox == nil, case .computed = frame.inResult ? frame.kind : Self.classify(frame.instruction) {
                pb.story.fields.remove(at: i)
                // Inside another field's instruction (one that is going on) it shows nothing.
                if !pb.story.fields[..<i].contains(where: { !$0.inResult && ($0.resumed || !$0.suspended) }) { closed.append(frame) }
            } else if !frame.inResult, !frame.suspended {
                pb.story.fields[i].suspended = true
                pb.story.fields[i].resumed = false
            }
        }
        for frame in closed.reversed() { finishField(frame, pb, link: LinkContext()) }
    }

    private func finishField(_ frame: FieldFrame, _ pb: ParagraphBuilder, link: LinkContext) {
        if let checked = frame.checkBox {
            // Word draws the box itself; keep it as a character.
            let format = frame.beginFormat ?? formatter.run(pb.baseRPr, complex: false)
            emitRun(format.withContent(.text(checked ? "☒" : "☐")), pb, link: link)
            return
        }
        let kind = frame.inResult ? frame.kind : Self.classify(frame.instruction)
        guard case .computed(let k, let numberFormat) = kind else { return }
        let text = frame.resultText.trimmingCharacters(in: .whitespacesAndNewlines)
        let format = frame.resultFormat ?? frame.beginFormat ?? formatter.run(pb.baseRPr, complex: false)
        let field = DocField(kind: k, result: text.isEmpty ? "1" : text, format: numberFormat)
        emitRun(format.withContent(.field(field)), pb, link: link)
    }

    /// The field type from its instruction ("PAGE \* MERGEFORMAT", "HYPERLINK \"url\" \l x" …).
    static func classify(_ instruction: String) -> FieldFrame.Kind {
        let tokens = fieldTokens(instruction)
        guard let first = tokens.first?.text.uppercased() else { return .other }
        switch first {
        case "PAGE": return .computed(.page, numberFormat(tokens))
        case "NUMPAGES": return .computed(.numPages, numberFormat(tokens))
        case "SECTIONPAGES": return .computed(.sectionPages, numberFormat(tokens))
        case "HYPERLINK":
            var url: String?
            var anchor: String?
            var i = 1
            while i < tokens.count {
                let t = tokens[i]
                if !t.quoted && t.text.hasPrefix("\\") {
                    let sw = t.text.lowercased()
                    if sw == "\\l", i + 1 < tokens.count { anchor = tokens[i + 1].text; i += 2; continue }
                    if ["\\o", "\\t", "\\m"].contains(sw), i + 1 < tokens.count { i += 2; continue }
                    i += 1
                    continue
                }
                if url == nil { url = t.text }
                i += 1
            }
            if let u = url, !u.isEmpty {
                if let a = anchor, !a.isEmpty, !u.contains("#") { return .hyperlink(link: u + "#" + a, anchor: nil) }
                return .hyperlink(link: u, anchor: nil)
            }
            if let a = anchor, !a.isEmpty { return .hyperlink(link: nil, anchor: a) }
            return .other
        default:
            return .other
        }
    }

    /// The number format of a field's `\*` switches ("PAGE \* ROMAN" → upper Roman); nil = decimal.
    static func numberFormat(_ tokens: [(text: String, quoted: Bool)]) -> DocNumberFormat? {
        var format: DocNumberFormat?
        var i = 1
        while i < tokens.count {
            let t = tokens[i]
            i += 1
            guard !t.quoted, t.text.hasPrefix("\\*") else { continue }
            var name = String(t.text.dropFirst(2))
            if name.isEmpty {
                guard i < tokens.count else { break }
                name = tokens[i].text
                i += 1
            }
            let upper = name == name.uppercased() && name != name.lowercased()
            switch name.lowercased() {
            case "roman": format = upper ? .upperRoman : .lowerRoman
            case "alphabetic": format = upper ? .upperLetter : .lowerLetter
            case "hebrew1": format = .hebrew1
            case "hebrew2": format = .hebrew2
            case "arabicalpha", "arabicabjad": format = .arabicAlpha
            case "ordinal": format = .ordinal
            case "arabic": format = nil
            default: break   // MERGEFORMAT, Caps, CHARFORMAT …
            }
        }
        return format
    }

    static func fieldTokens(_ s: String) -> [(text: String, quoted: Bool)] {
        var out: [(String, Bool)] = []
        var current = ""
        var inQuotes = false
        var quotedToken = false
        var chars = s.makeIterator()
        while let ch = chars.next() {
            if inQuotes {
                if ch == "\\" {
                    // Word doubles backslashes inside quoted paths; \" is a literal quote.
                    if let n = chars.next() {
                        if n == "\\" || n == "\"" { current.append(n) } else { current.append(ch); current.append(n) }
                    } else {
                        current.append(ch)
                    }
                } else if ch == "\"" {
                    inQuotes = false
                    out.append((current, true)); current = ""; quotedToken = false
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" {
                if !current.isEmpty { out.append((current, quotedToken)); current = "" }
                inQuotes = true
                quotedToken = true
            } else if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" || ch == "\u{00A0}" {
                if !current.isEmpty { out.append((current, false)); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { out.append((current, inQuotes)) }
        return out.map { (text: $0.0, quoted: $0.1) }
    }

    // MARK: Notes

    private func noteBlocks(_ kind: DocNote.Kind, id: String) -> [DocBlock]? {
        let key = "\(kind.rawValue):\(id)"
        if let cached = noteCache[key] { return cached }
        let element = kind == .footnote ? "footnote" : "endnote"
        if notesRoots[kind] == nil {
            let relKind = kind == .footnote ? "footnotes" : "endnotes"
            if let rel = DocxPackage.first(documentPart.rels, kind: relKind), let root = package.xml(rel.target) {
                // Index the notes once (looking each one up by scanning would be quadratic).
                var byId: [String: XNode] = [:]
                for c in root.children where c.is(.w, element) {
                    if let i = c.w("id"), byId[i] == nil { byId[i] = c }
                }
                notesRoots[kind] = (Part(path: rel.target, rels: package.relationships(of: rel.target)), byId)
            } else {
                notesRoots[kind] = .some(nil)
            }
        }
        guard let entry = notesRoots[kind], let (part, byId) = entry, let note = byId[id] else { return nil }
        if let type = note.w("type"), type != "normal" { return nil }   // separators
        let story = Story(part: part, allowNotes: false)
        var blocks: [DocBlock] = []
        var none: [SectionMark]?
        readBlocks(note, story: story, table: nil, depth: 1, into: &blocks, sections: &none)
        flushBookmarks(into: &blocks)
        noteCache[key] = blocks
        return blocks
    }
}
