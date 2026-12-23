import Foundation

/// A format-neutral description of a document.
///
/// * `DocxReader` produces it from a .docx file; `DocxWriter` turns it back into a .docx.
/// * The AppKit layer converts it to and from the editor's attributed string
///   (`DocxImport` / `DocModelBuilder`).
///
/// Keeping this free of AppKit lets the DOCX reader and writer be unit-tested on any platform.
///
/// Units: all lengths are in points (1/72 inch). Directions are logical: "start" is the left edge
/// in a left-to-right paragraph and the right edge in a right-to-left one.
public struct DocModel: Equatable, Sendable {
    public var blocks: [DocBlock] = []
    public var page = PageGeometry(paper: .a4)
    /// Ktav's simple header/footer settings (three text slots + page number). Used by documents
    /// made in older Ktav versions; when `headers`/`footers` have content, those win.
    public var headerFooter = HeaderFooterSettings()
    /// The document's body font (Word's docDefaults / Normal style).
    public var defaultFontFamily = "Arial"
    public var defaultFontSize: Double = 12
    public var title: String?
    public var author: String?
    /// Lay out the section right-to-left (Word's section "bidi" flag). Set when most text is RTL.
    public var rtlSection = false

    // MARK: v2 — Word fidelity

    /// Paragraph and character styles, fully resolved (basedOn chains and docDefaults applied).
    /// Empty means "use `WordStyles.builtIn`".
    public var styles: [DocStyle] = []
    /// Numbering definitions referenced by `DocParagraph.list`.
    public var lists: [DocList] = []
    /// Rich Word headers and footers. Fields (page number, page count) are `DocRun.Content.field`.
    public var headers = DocHeaderFooterSet()
    public var footers = DocHeaderFooterSet()
    /// `w:titlePg`: the first page uses `headers.first` / `footers.first` (nil = blank).
    public var differentFirstPage = false
    /// `w:evenAndOddHeaders` (settings.xml): even pages use `headers.even` / `footers.even`.
    public var evenAndOddHeaders = false
    /// Distance from the top edge of the page to the header, and from the bottom edge to the footer
    /// (`w:pgMar w:header` / `w:footer`).
    public var headerDistance: Double = 36
    public var footerDistance: Double = 36
    /// `w:pgNumType w:start` of the final section: page numbering restarts at this number where
    /// that section begins (nil = continue from the previous section, or 1). In a document without
    /// section breaks this is the number of the first page; see `firstPageNumberStart`.
    public var pageNumberStart: Int?
    /// `w:pgNumType w:fmt` of the final section (nil = decimal). Used by PAGE fields without
    /// their own `DocField.format`.
    public var pageNumberFormat: DocNumberFormat?
    /// Text columns of the final section (`w:cols`); nil = one column.
    public var columns: DocColumns?
    /// Final-section properties Ktav doesn't model, kept verbatim (see `DocSection.extraXML`).
    public var sectionExtraXML: String?
    /// Default language of the document text, e.g. "he-IL" (docDefaults `w:lang w:bidi`, or
    /// `w:val` when there is no bidi language).
    public var defaultLanguage: String?
    /// Default language of Latin text (docDefaults `w:lang w:val`, e.g. "de-DE"); nil = derived
    /// from `defaultLanguage` (en-US for right-to-left languages).
    public var defaultLatinLanguage: String?
    /// Default East Asian language (docDefaults `w:lang w:eastAsia`); nil = the Latin language.
    public var defaultEastAsianLanguage: String?

    public init() {}

    /// The number of the document's first page (nil = 1): the first section's
    /// `DocSection.pageNumberStart`, or `pageNumberStart` when the document has one section (or
    /// its first section break carries no `section`).
    public var firstPageNumberStart: Int? {
        for b in blocks {
            guard case .paragraph(let p) = b, p.sectionBreak != nil else { continue }
            if let s = p.section { return s.pageNumberStart }
            return pageNumberStart
        }
        return pageNumberStart
    }
}

public enum DocBlock: Equatable, Sendable {
    case paragraph(DocParagraph)
    case table(DocTable)
}

/// Alignment in logical terms (start = right in RTL paragraphs).
public enum DocAlignment: String, Equatable, Sendable {
    case natural, start, end, center, justify
}

/// How `DocParagraph` line spacing is measured (`w:spacing w:lineRule`).
public enum DocLineSpacingRule: String, Equatable, Sendable {
    /// `lineHeightMultiple` × single spacing (lineRule="auto").
    case multiple
    /// Exactly `lineSpacingPoints` (lineRule="exact").
    case exact
    /// At least `lineSpacingPoints` (lineRule="atLeast").
    case atLeast
}

/// A section break that ends with the paragraph carrying it (Word stores `w:sectPr` in its pPr).
public enum DocSectionBreak: String, Equatable, Sendable {
    case nextPage, continuous, evenPage, oddPage
}

/// Text columns of a section (`w:cols`).
///
/// Column breaks (`w:br w:type="column"`) are not modelled: they are read as a page break
/// (U+000C) in a one-column section and as a line break (U+2028) in a multi-column one.
public struct DocColumns: Equatable, Sendable {
    /// Number of columns (`w:num`), at least 1.
    public var count: Int
    /// Space between columns in points (`w:space`); with unequal widths, the space after the first.
    public var space: Double
    /// A vertical line between the columns (`w:sep`).
    public var separator: Bool
    /// Widths of unequal columns in points (`w:col w:w`, `w:equalWidth="0"`); empty = equal widths.
    public var widths: [Double]
    public init(count: Int, space: Double = 36, separator: Bool = false, widths: [Double] = []) {
        self.count = count; self.space = space; self.separator = separator; self.widths = widths
    }
}

/// Page setup, headers/footers and numbering of one section (Word's `w:sectPr`).
public struct DocSection: Equatable, Sendable {
    /// How this section starts (`w:type`). The paragraph that ends the previous section carries
    /// the same value as its `DocParagraph.sectionBreak`.
    public var start: DocSectionBreak
    public var page: PageGeometry
    /// `w:pgMar w:header` / `w:footer`, points.
    public var headerDistance: Double
    public var footerDistance: Double
    /// Headers and footers of this section, with Word's inheritance from earlier sections resolved
    /// (nil slots are blank).
    public var headers: DocHeaderFooterSet
    public var footers: DocHeaderFooterSet
    /// `w:titlePg`.
    public var differentFirstPage: Bool
    /// `w:pgNumType w:start`: numbering restarts at this number (nil = continue).
    public var pageNumberStart: Int?
    /// `w:pgNumType w:fmt` (nil = decimal).
    public var pageNumberFormat: DocNumberFormat?
    /// `w:cols` (nil = one column).
    public var columns: DocColumns?
    /// Right-to-left section (`w:bidi`).
    public var rtl: Bool
    /// sectPr children Ktav doesn't model, kept verbatim so saving doesn't drop them: page
    /// borders (`w:pgBorders`), line numbering (`w:lnNumType`), vertical alignment (`w:vAlign`).
    /// Raw XML using the `w:` prefix; the writer re-inserts each element at its schema position.
    public var extraXML: String?

    public init(start: DocSectionBreak = .nextPage, page: PageGeometry = PageGeometry(paper: .a4),
                headerDistance: Double = 36, footerDistance: Double = 36,
                headers: DocHeaderFooterSet = DocHeaderFooterSet(), footers: DocHeaderFooterSet = DocHeaderFooterSet(),
                differentFirstPage: Bool = false, pageNumberStart: Int? = nil, pageNumberFormat: DocNumberFormat? = nil,
                columns: DocColumns? = nil, rtl: Bool = false) {
        self.start = start; self.page = page
        self.headerDistance = headerDistance; self.footerDistance = footerDistance
        self.headers = headers; self.footers = footers
        self.differentFirstPage = differentFirstPage
        self.pageNumberStart = pageNumberStart; self.pageNumberFormat = pageNumberFormat
        self.columns = columns; self.rtl = rtl
    }
}

/// A Word field kept as its result text plus its instruction (see `DocRun.complexField`).
public struct DocComplexField: Equatable, Hashable, Sendable {
    /// Distinguishes neighbouring fields; unique within a document.
    public var id: Int
    /// The field instruction, e.g. ` TOC \o "1-3" \h \z \u ` or ` REF _Ref123 \h `.
    public var instruction: String
    public init(id: Int, instruction: String) { self.id = id; self.instruction = instruction }
}

// MARK: - Borders

/// One border line (`w:top`, `w:bottom` … in `w:pBdr`, `w:tblBorders`, `w:tcBorders`).
public struct DocBorder: Equatable, Sendable {
    /// Line style (`w:val`): "single", "double", "dotted", "dashed", "thick" … Never "none"/"nil":
    /// a missing border is a nil `DocBorder`.
    public var style: String
    /// Line width in points (`w:sz` / 8).
    public var width: Double
    /// "RRGGBB"; nil = automatic.
    public var colorHex: String?
    /// Distance between the border and the text, points (`w:space`).
    public var space: Double
    public init(style: String = "single", width: Double = 0.5, colorHex: String? = nil, space: Double = 0) {
        self.style = style; self.width = width; self.colorHex = colorHex; self.space = space
    }
}

/// Borders of a paragraph, table or table cell. Sides are logical: `start` is the left side of a
/// left-to-right paragraph or table and the right side of a right-to-left one.
public struct DocBorders: Equatable, Sendable {
    public var top: DocBorder?
    public var bottom: DocBorder?
    public var start: DocBorder?
    public var end: DocBorder?
    /// Tables: borders between rows / between columns.
    public var insideH: DocBorder?
    public var insideV: DocBorder?
    /// Paragraphs: border between consecutive paragraphs with the same borders (`w:between`).
    public var between: DocBorder?
    public init() {}
    public var isEmpty: Bool {
        top == nil && bottom == nil && start == nil && end == nil && insideH == nil && insideV == nil && between == nil
    }
}

public struct DocParagraph: Equatable, Sendable {
    public var runs: [DocRun] = []
    public var isRTL = false
    public var alignment: DocAlignment = .natural
    public var spaceBefore: Double = 0          // points
    public var spaceAfter: Double = 0
    public var lineHeightMultiple: Double = 1.0 // used when lineSpacingRule == .multiple
    public var startIndent: Double = 0          // points, logical (right side in RTL)
    public var endIndent: Double = 0
    public var firstLineIndent: Double = 0      // relative to startIndent; negative = hanging
    public var styleId: String?                 // "Heading1" …
    public var tabStops: [DocTabStop] = []      // positions from the start margin

    // v2
    /// Numbering: which list and level this paragraph belongs to (`w:numPr`).
    public var list: DocListRef?
    public var lineSpacingRule: DocLineSpacingRule = .multiple
    /// Line height in points for `.exact` / `.atLeast`.
    public var lineSpacingPoints: Double = 0
    public var keepWithNext = false
    public var keepLinesTogether = false
    public var pageBreakBefore = false
    /// `w:contextualSpacing`: no space between paragraphs of the same style (List Paragraph).
    public var contextualSpacing = false
    /// Paragraph background (`w:shd w:fill`), "RRGGBB".
    public var shadingHex: String?
    /// A section break follows this paragraph; the value says how the *next* section starts.
    public var sectionBreak: DocSectionBreak?
    /// Full properties of the section that ends with this paragraph (Word's `w:sectPr` in its
    /// pPr), set together with `sectionBreak`. nil = use the document-level page setup.
    public var section: DocSection?
    /// Paragraph borders (`w:pBdr`, including those of the paragraph style); nil = none.
    public var borders: DocBorders?
    /// Names of the bookmarks that start in this paragraph (`w:bookmarkStart`, without Word's
    /// "_GoBack"). The writer makes each one span the whole paragraph.
    public var bookmarks: [String] = []
    /// Character formatting of the paragraph mark (`w:pPr/w:rPr`). It sets the height of an empty
    /// paragraph and the formatting of text typed into it. `content` is unused.
    public var markRun: DocRun?

    public init(runs: [DocRun] = [], isRTL: Bool = false) {
        self.runs = runs; self.isRTL = isRTL
    }

    public var plainText: String {
        runs.map { run -> String in
            switch run.content {
            case .text(let t): return t
            case .field(let f): return f.result
            default: return ""
            }
        }.joined()
    }
}

/// A tab stop. Positions are in points from the paragraph's start margin; alignment is logical.
public struct DocTabStop: Equatable, Sendable {
    public enum Kind: String, Sendable { case start, center, end, decimal }
    public enum Leader: String, Sendable { case none, dot, hyphen, underscore }
    public var position: Double
    public var kind: Kind
    public var leader: Leader = .none
    public init(position: Double, kind: Kind = .start, leader: Leader = .none) {
        self.position = position; self.kind = kind; self.leader = leader
    }
}

public struct DocImage: Equatable, Sendable {
    public var data: Data
    public var fileExtension: String   // "png", "jpeg", "gif"
    public var widthPoints: Double
    public var heightPoints: Double
    /// Alternative text (`wp:docPr descr`).
    public var altText: String?
    /// Cropping (`a:srcRect`): the picture shows only part of `data`, scaled to the size above.
    public var crop: DocImageCrop?
    /// A floating picture's position and text wrapping (Word's `wp:anchor`). Ktav shows the
    /// picture inline; the writer writes the same anchor back.
    public var anchor: DocImageAnchor?
    /// Rotation in degrees, clockwise (`a:xfrm rot` / 60000), and mirroring (`flipH` / `flipV`).
    /// Ktav shows the picture unrotated; the writer writes them back.
    public var rotation: Double = 0
    public var flipHorizontal = false
    public var flipVertical = false
    public init(data: Data, fileExtension: String, widthPoints: Double, heightPoints: Double) {
        self.data = data; self.fileExtension = fileExtension
        self.widthPoints = widthPoints; self.heightPoints = heightPoints
    }
}

/// The part of the source picture cut away on each side, as fractions of its width/height
/// (`a:srcRect` / 100000; negative values add space).
public struct DocImageCrop: Equatable, Sendable {
    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double
    public init(left: Double = 0, top: Double = 0, right: Double = 0, bottom: Double = 0) {
        self.left = left; self.top = top; self.right = right; self.bottom = bottom
    }
}

/// An opaque snapshot of a floating picture's `wp:anchor`: its attributes and its positioning
/// and wrapping children, produced by `DocxReader` and consumed by `DocxWriter` (which inserts the
/// picture's current extent, ids and graphic). Carry it unchanged.
public struct DocImageAnchor: Equatable, Sendable {
    public var xml: String
    public init(xml: String) { self.xml = xml }
}

/// A field whose text is computed: page number and page count (headers/footers, "Page X of Y").
/// Other Word fields (TOC, REF, DATE …) are imported as their last displayed text.
public struct DocField: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case page        // PAGE
        case numPages    // NUMPAGES
        case sectionPages // SECTIONPAGES (treated like NUMPAGES)
    }
    public var kind: Kind
    /// The text Word last displayed (used when the field can't be computed).
    public var result: String
    /// Number format of the field (switches `\* ROMAN`, `\* roman`, `\* ALPHABETIC`,
    /// `\* alphabetic`, `\* hebrew1`, `\* hebrew2` …); nil = decimal (a PAGE field without a
    /// format uses its section's `pageNumberFormat`).
    public var format: DocNumberFormat?
    public init(kind: Kind, result: String = "1", format: DocNumberFormat? = nil) {
        self.kind = kind; self.result = result; self.format = format
    }
}

/// A footnote or endnote, carried at its reference mark.
public struct DocNote: Equatable, Sendable {
    public enum Kind: String, Sendable { case footnote, endnote }
    public var kind: Kind
    public var blocks: [DocBlock]
    public init(kind: Kind, blocks: [DocBlock]) { self.kind = kind; self.blocks = blocks }
}

public struct DocRun: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// Text; may contain "\t" (tab), "\u{2028}" (line break) and "\u{000C}" (page break).
        case text(String)
        case image(DocImage)
        /// PAGE / NUMPAGES field.
        case field(DocField)
        /// Footnote / endnote reference mark (rendered as a superscript number).
        case note(DocNote)
    }

    public var content: Content
    public var fontFamily: String?
    public var fontSize: Double?
    public var bold = false
    public var italic = false
    public var underline = false
    public var strikethrough = false
    public var colorHex: String?
    /// Highlight (`w:highlight`, one of Word's 16 colours), "RRGGBB". The writer writes any other
    /// colour as shading when `shadingHex` is nil.
    public var highlightHex: String?
    public var verticalAlign = 0           // 1 superscript, -1 subscript
    public var link: String?

    // v2
    public var doubleUnderline = false     // w:u w:val="double"
    public var doubleStrikethrough = false // w:dstrike
    public var allCaps = false             // w:caps
    public var smallCaps = false           // w:smallCaps
    /// Extra space between characters in points (w:spacing, may be negative).
    public var characterSpacing: Double = 0
    /// Character style (`w:rStyle`), e.g. "Strong", "Hyperlink".
    public var styleId: String?
    /// Internal link target inside the document (`w:hyperlink w:anchor`), e.g. "_Toc123".
    public var anchor: String?
    /// The run is (part of) the shown result of a Word field other than PAGE/NUMPAGES — TOC, REF,
    /// PAGEREF, SEQ, DATE, MERGEFIELD … Consecutive runs with the same `id` (possibly spanning
    /// several paragraphs, as a table of contents does) form one field; the writer wraps them in
    /// `fldChar begin / instrText / separate … end` so Word can still update the field.
    public var complexField: DocComplexField?
    /// Hidden text (`w:vanish`): kept in the document, not shown or printed.
    public var hidden = false
    /// Complex-script font (`w:rFonts w:cs`) when it differs from `fontFamily`. `fontFamily` is the
    /// font the run's own text is shown in: the Latin font for left-to-right text, the cs font for
    /// right-to-left text (where this stays nil). Also set on styles.
    public var csFontFamily: String?
    /// Complex-script size (`w:szCs`) when it differs from `fontSize`, points.
    public var csFontSize: Double?
    /// Character shading (`w:shd w:fill`), "RRGGBB", independent of `highlightHex`.
    public var shadingHex: String?

    public init(_ text: String) { content = .text(text) }
    public init(image: DocImage) { content = .image(image) }
    public init(field: DocField) { content = .field(field) }
    public init(note: DocNote) { content = .note(note) }

    /// Same formatting (ignoring content)?
    public func sameFormatting(as o: DocRun) -> Bool {
        fontFamily == o.fontFamily && fontSize == o.fontSize && bold == o.bold && italic == o.italic &&
        underline == o.underline && strikethrough == o.strikethrough && colorHex == o.colorHex &&
        highlightHex == o.highlightHex && verticalAlign == o.verticalAlign && link == o.link &&
        doubleUnderline == o.doubleUnderline && doubleStrikethrough == o.doubleStrikethrough &&
        allCaps == o.allCaps && smallCaps == o.smallCaps && characterSpacing == o.characterSpacing &&
        styleId == o.styleId && anchor == o.anchor && hidden == o.hidden && csFontFamily == o.csFontFamily &&
        csFontSize == o.csFontSize && shadingHex == o.shadingHex
    }

    /// A copy with the same formatting and different content.
    public func withContent(_ c: Content) -> DocRun {
        var r = self
        r.content = c
        return r
    }
}

public enum DocVerticalAlignment: String, Equatable, Sendable { case top, center, bottom }

public struct DocTableCell: Equatable, Sendable {
    public var row: Int
    public var column: Int
    public var rowSpan = 1
    public var columnSpan = 1
    public var paragraphs: [DocParagraph] = []
    public var backgroundHex: String?
    // v2
    /// Preferred width in points (`w:tcW` dxa); nil = from the table grid.
    public var widthPoints: Double?
    public var verticalAlignment: DocVerticalAlignment = .top
    /// Nested tables inside this cell, in document order after `paragraphs`. (Most cells have none.)
    public var nestedBlocks: [DocBlock] = []
    /// The cell's own borders (`w:tcBorders`), resolved against the table's borders: when set, its
    /// `top`/`bottom`/`start`/`end` are exactly the cell's four edges (nil = no line). nil = the
    /// table's borders apply.
    public var borders: DocBorders?
    public init(row: Int, column: Int, rowSpan: Int = 1, columnSpan: Int = 1, paragraphs: [DocParagraph] = []) {
        self.row = row; self.column = column; self.rowSpan = rowSpan; self.columnSpan = columnSpan
        self.paragraphs = paragraphs
    }
}

public struct DocTable: Equatable, Sendable {
    public var numberOfColumns: Int
    public var cells: [DocTableCell]
    public var isRTL = false            // column order right-to-left (Word "bidiVisual")
    /// Any visible border (table or cell). A table without `borders` (made in Ktav) gets a uniform
    /// grid of `borderWidth` / `borderColorHex`.
    public var bordered = true
    // v2
    /// Column widths in points (`w:tblGrid`); empty = equal widths across the text column.
    public var columnWidths: [Double] = []
    /// Horizontal position of the table (`w:jc`).
    public var alignment: DocAlignment = .natural
    /// `w:tblInd`: indent from the start margin, points.
    public var indent: Double = 0
    /// Left/right cell padding in points (`w:tblCellMar`, Word's default 5.4 pt).
    public var cellPadding: Double = 5.4
    public var borderColorHex: String?  // nil = automatic (black)
    public var borderWidth: Double = 0.5
    /// Rows repeated at the top of each page (`w:tblHeader`).
    public var headerRowCount = 0
    /// A floating table's position (`w:tblpPr`, raw XML with the `w:` prefix), kept verbatim;
    /// Ktav shows the table in line with the text.
    public var positionXML: String?
    /// Rows that may not break across pages (`w:trPr/w:cantSplit`), by row index.
    public var cantSplitRows: Set<Int> = []
    /// Table style id (`w:tblStyle`), e.g. "TableGrid".
    public var styleId: String?
    /// The table's borders per side (`w:tblBorders` over the table style's); nil = not specified
    /// (a uniform grid when `bordered`). Not used when `bordered` is false.
    public var borders: DocBorders?
    /// Row heights by row index (`w:trHeight`); missing or nil entries = automatic height.
    public var rowHeights: [DocRowHeight?] = []
    public init(numberOfColumns: Int, cells: [DocTableCell], isRTL: Bool = false) {
        self.numberOfColumns = numberOfColumns; self.cells = cells; self.isRTL = isRTL
    }
    public var numberOfRows: Int { cells.map { $0.row + $0.rowSpan }.max() ?? 0 }
}

/// A table row's height (`w:trHeight`).
public struct DocRowHeight: Equatable, Sendable {
    /// Points.
    public var value: Double
    /// Exactly `value` (`w:hRule="exact"`); otherwise at least `value`.
    public var exact: Bool
    public init(value: Double, exact: Bool = false) { self.value = value; self.exact = exact }
}

// MARK: - Headers and footers

/// Header (or footer) content of a section, per page kind (`w:headerReference w:type`).
public struct DocHeaderFooterSet: Equatable, Sendable {
    /// `default`: every page (odd pages when even/odd headers are on).
    public var primary: [DocBlock]?
    /// `first`: the first page, used when `DocModel.differentFirstPage` is on.
    public var first: [DocBlock]?
    /// `even`: even pages, used when `DocModel.evenAndOddHeaders` is on.
    public var even: [DocBlock]?
    public init(primary: [DocBlock]? = nil, first: [DocBlock]? = nil, even: [DocBlock]? = nil) {
        self.primary = primary; self.first = first; self.even = even
    }
    public var isEmpty: Bool { primary == nil && first == nil && even == nil }
}

// MARK: - Styles

public enum DocStyleKind: String, Equatable, Sendable { case paragraph, character, table }

/// A Word style with fully resolved formatting.
public struct DocStyle: Equatable, Sendable, Identifiable {
    /// `w:styleId`, e.g. "Heading1". Used in `DocParagraph.styleId` / `DocRun.styleId`.
    public var id: String
    /// `w:name`, e.g. "heading 1". Use `displayName` in the UI.
    public var name: String
    public var kind: DocStyleKind
    public var basedOn: String?
    /// Style of the paragraph that follows when pressing Return (`w:next`).
    public var next: String?
    /// The default paragraph/character style (`w:default="1"`): "Normal" / "DefaultParagraphFont".
    public var isDefault = false
    /// Shown in the Styles gallery (`w:qFormat`).
    public var inGallery = false
    /// Sort order in the gallery (`w:uiPriority`); lower first.
    public var priority = 99
    public var hidden = false
    /// 1…9 for headings (outline level), 0 for body text.
    public var headingLevel = 0
    /// Resolved paragraph formatting (`runs` unused).
    public var paragraph = DocParagraph()
    /// Resolved character formatting (`content` unused). `fontFamily`/`fontSize` are always set.
    public var run = DocRun("")

    public init(id: String, name: String, kind: DocStyleKind) {
        self.id = id; self.name = name; self.kind = kind
    }

    /// "heading 1" → "Heading 1", "Normal" → "Normal" (Word stores built-in names in lower case).
    public var displayName: String {
        let builtIn: [String: String] = [
            "normal": "Normal", "title": "Title", "subtitle": "Subtitle", "quote": "Quote",
            "intense quote": "Intense Quote", "no spacing": "No Spacing", "list paragraph": "List Paragraph",
            "caption": "Caption", "strong": "Strong", "emphasis": "Emphasis", "subtle emphasis": "Subtle Emphasis",
            "intense emphasis": "Intense Emphasis", "hyperlink": "Hyperlink", "book title": "Book Title",
            "subtle reference": "Subtle Reference", "intense reference": "Intense Reference",
            "header": "Header", "footer": "Footer", "footnote text": "Footnote Text", "toc heading": "TOC Heading",
        ]
        let key = name.lowercased()
        if let n = builtIn[key] { return n }
        if key.hasPrefix("heading "), let d = Int(key.dropFirst(8)) { return "Heading \(d)" }
        if key.hasPrefix("toc "), let d = Int(key.dropFirst(4)) { return "TOC \(d)" }
        return name
    }
}

// MARK: - Lists (numbering)

/// Number formats (`w:numFmt`).
public enum DocNumberFormat: String, Equatable, Sendable, CaseIterable {
    case decimal              // 1, 2, 3
    case decimalZero          // 01, 02 … 10
    case upperRoman           // I, II
    case lowerRoman           // i, ii
    case upperLetter          // A, B … Z, AA
    case lowerLetter          // a, b
    case ordinal              // 1st, 2nd (English)
    case hebrew1              // א, ב … י, יא (gematria)
    case hebrew2              // א, ב … ת, תא (alphabetical)
    case arabicAlpha          // أ, ب
    case bullet               // `text` is the bullet character
    case none                 // no number, `text` only
}

/// What separates the list marker from the text (`w:suff`).
public enum DocListSuffix: String, Equatable, Sendable { case tab, space, nothing }

/// One level (0…8) of a list definition (`w:lvl`).
public struct DocListLevel: Equatable, Sendable {
    public var format: DocNumberFormat = .decimal
    /// `w:lvlText`: "%1." (numbers of levels 1…9 substituted) or the bullet character.
    public var text: String = "%1."
    public var start = 1
    /// Start indent of the paragraph text (`w:ind w:left`/`w:start`), points.
    public var indent: Double = 36
    /// The marker sits `hanging` points before the text (`w:ind w:hanging`).
    public var hanging: Double = 18
    /// Marker alignment (`w:lvlJc`): start, center or end.
    public var alignment: DocAlignment = .start
    /// Font for the marker (bullets in Symbol/Wingdings are already converted to Unicode by the reader).
    public var markerFont: String?
    public var suffix: DocListSuffix = .tab
    /// `w:isLgl`: show the numbers of all levels in decimal ("1.1.1").
    public var isLegal = false
    /// `w:lvlRestart`: restart after this level (1-based, Word semantics); nil = after any higher level; 0 = never.
    public var restartAfterLevel: Int?

    public init(format: DocNumberFormat = .decimal, text: String = "%1.", start: Int = 1,
                indent: Double = 36, hanging: Double = 18) {
        self.format = format; self.text = text; self.start = start; self.indent = indent; self.hanging = hanging
    }
}

/// A list definition: Word's `w:num` (id) with its resolved `w:abstractNum` levels.
public struct DocList: Equatable, Sendable {
    /// `w:numId`, referenced by `DocListRef.listId`. Never 0 (0 means "no list" in Word).
    public var id: Int
    public var levels: [DocListLevel]
    /// Lists in the same counter group continue each other's numbering (Word: several w:num
    /// sharing one w:abstractNum). nil = its own group.
    public var counterGroup: Int?
    /// `w:lvlOverride/w:startOverride`: level (0-based) → start number, applied where this list starts.
    public var startOverrides: [Int: Int] = [:]

    public init(id: Int, levels: [DocListLevel], counterGroup: Int? = nil) {
        self.id = id; self.levels = levels; self.counterGroup = counterGroup
    }

    public var isBulleted: Bool { levels.first?.format == .bullet }

    public func level(_ i: Int) -> DocListLevel {
        guard !levels.isEmpty else { return DocListLevel() }
        return levels[max(0, min(levels.count - 1, i))]
    }
}

/// A paragraph's place in a list.
public struct DocListRef: Equatable, Hashable, Sendable {
    public var listId: Int
    /// 0…8.
    public var level: Int
    public init(listId: Int, level: Int) { self.listId = listId; self.level = level }
}
