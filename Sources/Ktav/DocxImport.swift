import AppKit
import KtavCore

/// An NSTextTable that remembers the Word table properties AppKit can't represent.
///
/// Right-to-left tables (Word's `bidiVisual`, logical column 0 on the right): AppKit always lays
/// table columns out left to right, so the importer reverses the columns. `NSTextTableBlock`
/// column indexes (and the cells' order in the text) are then *visual*; `isRightToLeft` tells
/// `DocModelBuilder` to turn them back into Word's logical order when saving. Tables created in
/// the editor are plain `NSTextTable`s (left to right).
final class KtavTextTable: NSTextTable {
    var isRightToLeft = false
    /// `w:jc` / `w:tblInd` / `w:tblStyle` / `w:tblHeader` rows, kept for saving.
    var docAlignment: DocAlignment = .natural
    var docIndent: Double = 0
    var styleId: String?
    var headerRowCount = 0
    /// The table's borders as in the file (`DocTable.borders`). The cells' visible edges are what
    /// is saved; these are written while the edges still look as they imply (see `DocModelBuilder`).
    var docBorders: DocBorders?
    /// Every border line of the file by its look (`TableBorders.key`), to save edges drawn with
    /// it in the file's style ("double", "dotted"…) rather than as "single" lines.
    var borderStyles: [String: DocBorder] = [:]
    /// Row heights are the cells' `.minimumHeight`; these values (twips) were exact in the file.
    var exactRowHeights: Set<Int> = []
    /// The file's column widths (logical order) and the widths shown (visual order), when the
    /// table had to be narrowed to fit the page: saved as in the file while the columns keep
    /// their shown widths.
    var docColumnWidths: [Double] = []
    var shownColumnWidths: [Double] = []
    /// A floating table's position (`DocTable.positionXML`, shown in line), written back.
    var positionXML: String?
    /// Rows that may not break across pages (`DocTable.cantSplitRows`), by row index.
    var cantSplitRows: Set<Int> = []

    /// An empty table for rebuilding `table` (row/column commands): a `KtavTextTable` with the same
    /// Word properties when `table` is one, so right-to-left tables stay right to left.
    static func blankTable(like table: NSTextTable) -> NSTextTable {
        guard let k = table as? KtavTextTable else { return NSTextTable() }
        let t = KtavTextTable()
        t.copyWordProperties(from: k)
        return t
    }

    private func copyWordProperties(from k: KtavTextTable) {
        isRightToLeft = k.isRightToLeft
        docAlignment = k.docAlignment
        docIndent = k.docIndent
        styleId = k.styleId
        headerRowCount = k.headerRowCount
        docBorders = k.docBorders
        borderStyles = k.borderStyles
        exactRowHeights = k.exactRowHeights
        docColumnWidths = k.docColumnWidths
        shownColumnWidths = k.shownColumnWidths
        positionXML = k.positionXML
        cantSplitRows = k.cantSplitRows
    }

    override func copy(with zone: NSZone? = nil) -> Any {
        let c = super.copy(with: zone)
        if let t = c as? KtavTextTable { t.copyWordProperties(from: self) }
        return c
    }
}

/// The box of bordered or shaded paragraphs (Word's `w:pBdr` / paragraph `w:shd`): a plain text
/// block (not a table cell) after any table-cell blocks in `NSParagraphStyle.textBlocks`.
/// Consecutive paragraphs with the same borders share one block, so they get one box as in Word.
/// The borders are saved from `KtavParagraphExtras.borders`; `docBorders` is the fallback when
/// the extras were replaced while the box stayed.
final class KtavParagraphBlock: NSTextBlock {
    var docBorders: DocBorders?
    var shadingHex: String?

    /// The background a paragraph's shading shows (nil for none or near-white).
    static func shownShading(_ hex: String?) -> String? {
        hex.flatMap { HexColor(hex: $0) }.flatMap { $0.isNearWhite ? nil : $0.hex }
    }

    /// A block drawing `borders` (logical sides; `space` becomes padding) and `shading`.
    /// - Parameter top: false for a paragraph continuing a box with `between` lines (the line
    ///   above it is the previous block's bottom).
    static func make(borders: DocBorders?, shading: String?, isRTL: Bool, top: Bool = true) -> KtavParagraphBlock {
        let block = KtavParagraphBlock()
        block.docBorders = borders
        block.shadingHex = shading
        if let shading, let color = NSColor(hex: shading) { block.backgroundColor = color }
        block.setSide(borders?.start, edge: TableBorders.startEdge(rightToLeft: isRTL))
        block.setSide(borders?.end, edge: TableBorders.endEdge(rightToLeft: isRTL))
        block.setSide(top ? borders?.top : nil, edge: .minY)
        block.setSide(borders?.bottom, edge: .maxY)
        return block
    }

    /// One side: the line and, inside it, the border's distance from the text.
    func setSide(_ b: DocBorder?, edge: NSRectEdge) {
        TableBorders.apply(b, to: self, edge: edge)
        let space = b.map { $0.space.isFinite ? max(0, min(31, $0.space)) : 0 } ?? 0
        setWidth(CGFloat(space), type: .absoluteValueType, for: .padding, edge: edge)
    }

    /// `textBlocks` of a paragraph with `p`'s borders and shading: the table cells of `existing`
    /// and a new box when `p` has borders or shading (for code that applies a paragraph's
    /// formatting anew, e.g. a style; consecutive paragraphs then get one box each — use a
    /// `Joiner` to give them one box).
    static func textBlocks(_ existing: [NSTextBlock], for p: DocParagraph) -> [NSTextBlock] {
        var blocks = cells(of: existing)
        let borders = (p.borders?.isEmpty ?? true) ? nil : p.borders
        let shading = shownShading(p.shadingHex)
        if borders != nil || shading != nil { blocks.append(make(borders: borders, shading: shading, isRTL: p.isRTL)) }
        return blocks
    }

    /// `textBlocks` of a paragraph whose borders and shading are those of `extras` (the box of
    /// `existing` supplies them when the extras have none, as when saving): the table cells of
    /// `existing` and a new box drawn for `isRTL`, or none.
    static func textBlocks(_ existing: [NSTextBlock], extras: KtavParagraphExtras?, isRTL: Bool) -> [NSTextBlock] {
        textBlocks(existing, for: boxSource(extras: extras, box: box(in: existing), isRTL: isRTL))
    }

    /// A paragraph with the borders and shading of `extras` (`box`'s when the extras have none,
    /// as when saving), the direction `isRTL` and the indents of `style`: what `textBlocks(_:for:)`
    /// and `Joiner` need to draw a box.
    static func boxSource(extras: KtavParagraphExtras?, box: KtavParagraphBlock?, isRTL: Bool,
                          style: NSParagraphStyle? = nil) -> DocParagraph {
        var p = DocParagraph()
        p.borders = extras?.borders ?? box?.docBorders
        p.shadingHex = extras?.shadingHex ?? box?.shadingHex
        p.isRTL = isRTL
        if let style {
            p.startIndent = Double(style.headIndent)
            p.endIndent = style.tailIndent < 0 ? Double(-style.tailIndent) : 0
        }
        return p
    }

    /// Everything but the paragraph box: the table cells (outermost first).
    static func cells(of blocks: [NSTextBlock]) -> [NSTextBlock] {
        blocks.filter { !($0 is KtavParagraphBlock) }
    }

    /// The paragraph box among a paragraph's text blocks.
    static func box(in blocks: [NSTextBlock]) -> KtavParagraphBlock? {
        blocks.last { $0 is KtavParagraphBlock } as? KtavParagraphBlock
    }

    /// Gives consecutive paragraphs with the same borders and shading in the same table cell one
    /// box, as Word draws them (with a `between` border each gets its own block, and the line
    /// between two of them is the upper one's bottom). Used by the importer and by commands that
    /// apply paragraph formatting to several paragraphs at once.
    struct Joiner {
        private struct Key: Equatable {
            var borders: DocBorders?
            var shading: String?
            var isRTL: Bool
            var startIndent: Double
            var endIndent: Double
        }
        private var open: (key: Key, block: KtavParagraphBlock, outer: [ObjectIdentifier])?

        /// The next paragraph doesn't continue the previous one's box (a table, a page break, a
        /// gap between the paragraphs).
        mutating func reset() { open = nil }

        /// The block drawing `p`'s borders and shading inside `outer` (its table cells): the
        /// previous paragraph's when it has the same borders in the same container, nil when `p`
        /// has neither.
        mutating func box(for p: DocParagraph, outer: [NSTextBlock]) -> KtavParagraphBlock? {
            let borders = (p.borders?.isEmpty ?? true) ? nil : p.borders
            let shading = KtavParagraphBlock.shownShading(p.shadingHex)
            guard borders != nil || shading != nil else {
                open = nil
                return nil
            }
            let key = Key(borders: borders, shading: shading, isRTL: p.isRTL, startIndent: p.startIndent,
                          endIndent: p.endIndent)
            let outerIds = outer.map { ObjectIdentifier($0) }
            let continues = open.map { $0.key == key && $0.outer == outerIds } ?? false
            if continues, let o = open, borders?.between == nil { return o.block }

            let block = KtavParagraphBlock.make(borders: borders, shading: shading, isRTL: p.isRTL, top: !continues)
            if continues, let previous = open?.block, let between = borders?.between {
                previous.setSide(between, edge: .maxY)
            }
            open = (key, block, outerIds)
            return block
        }

        /// `textBlocks` for `p`: the table cells of `existing` and `p`'s box (shared with the
        /// previous paragraph when it continues it).
        mutating func textBlocks(_ existing: [NSTextBlock], for p: DocParagraph) -> [NSTextBlock] {
            let outer = KtavParagraphBlock.cells(of: existing)
            guard let b = box(for: p, outer: outer) else { return outer }
            return outer + [b]
        }
    }

    /// A new block with the same Word properties and formatting (pasted text gets its own blocks).
    func clone() -> KtavParagraphBlock {
        let b = KtavParagraphBlock()
        b.docBorders = docBorders
        b.shadingHex = shadingHex
        return b
    }

    override func copy(with zone: NSZone? = nil) -> Any {
        let c = super.copy(with: zone)
        if let b = c as? KtavParagraphBlock {
            b.docBorders = docBorders
            b.shadingHex = shadingHex
        }
        return c
    }
}

/// Word table borders ⇄ the edges of NSTextTableBlock cells (shared by `DocxImport` and
/// `DocModelBuilder`, so a table that wasn't edited saves exactly what was read).
enum TableBorders {
    struct Edges: Equatable {
        var top: DocBorder?
        var bottom: DocBorder?
        var start: DocBorder?
        var end: DocBorder?
    }

    /// The uniform grid of a table without its own borders (made in Ktav).
    static func grid(width: Double, colorHex: String?) -> DocBorders {
        let line = DocBorder(style: "single", width: width > 0 && width.isFinite ? width : 0.5, colorHex: colorHex)
        var b = DocBorders()
        b.top = line; b.bottom = line; b.start = line; b.end = line; b.insideH = line; b.insideV = line
        return b
    }

    /// A cell's logical edges as Word draws them: its own borders when set, else the table's
    /// outer sides at the table's edges and its inside lines elsewhere.
    static func edges(table: DocBorders, cell: DocBorders?, row: Int, rowSpan: Int, rows: Int,
                      column: Int, span: Int, columns: Int) -> Edges {
        if let c = cell { return Edges(top: c.top, bottom: c.bottom, start: c.start, end: c.end) }
        return Edges(top: row == 0 ? table.top : table.insideH,
                     bottom: row + rowSpan >= rows ? table.bottom : table.insideH,
                     start: column == 0 ? table.start : table.insideV,
                     end: column + span >= columns ? table.end : table.insideV)
    }

    /// Shown line width of a border (TextKit can't draw Word's line styles; "double" is wider).
    static func shownWidth(_ b: DocBorder?) -> CGFloat {
        guard let b, b.width.isFinite, b.width > 0 else { return 0 }
        return CGFloat(max(0.25, min(12, b.width)))
    }

    /// What a border looks like on screen (width in eighths of a point and colour), to compare a
    /// block's edge with a border.
    static func key(width: CGFloat, colorHex: String?) -> String? {
        guard width > 0.01, width.isFinite else { return nil }
        let hex = (colorHex.flatMap { HexColor(hex: $0)?.hex }) ?? "000000"
        return "\(Int((Double(width) * 8).rounded()))|\(hex)"
    }

    static func key(_ b: DocBorder?) -> String? {
        guard let b else { return nil }
        return key(width: shownWidth(b), colorHex: b.colorHex)
    }

    /// Sets a block's edge to show `b`.
    static func apply(_ b: DocBorder?, to block: NSTextBlock, edge: NSRectEdge) {
        let w = shownWidth(b)
        block.setWidth(w, type: .absoluteValueType, for: .border, edge: edge)
        if let b, w > 0 { block.setBorderColor(b.colorHex.flatMap { NSColor(hex: $0) } ?? .black, for: edge) }
    }

    /// The look of a block's edge (nil = no line).
    static func key(of block: NSTextBlock, edge: NSRectEdge) -> String? {
        let w = block.width(for: .border, edge: edge)
        guard w > 0.01 else { return nil }
        return key(width: w, colorHex: block.borderColor(for: edge)?.hexString)
    }

    /// The physical edges for logical start/end in a (right-to-left) table.
    static func startEdge(rightToLeft: Bool) -> NSRectEdge { rightToLeft ? .maxX : .minX }
    static func endEdge(rightToLeft: Bool) -> NSRectEdge { rightToLeft ? .minX : .maxX }

    /// Room the borders take in a cell's width (collapsed borders: half of each side).
    static func horizontalBorderAllowance(_ block: NSTextBlock) -> Double {
        Double(block.width(for: .border, edge: .minX) + block.width(for: .border, edge: .maxX)) / 2
    }
}

/// Converts a `DocModel` (from `DocxReader`) into the editor's attributed string, following the
/// conventions in docs/ARCHITECTURE.md (paragraph-level attributes on the whole paragraph incl.
/// its break, lists as `.ktavList` with the marker drawn by the layout manager, "\f\n" page
/// breaks, NSTextTable tables, `.ktavField` page numbers, `.ktavNote` footnote marks).
///
/// Formatting resolution: `DocParagraph` properties are used as given (the reader resolves the
/// paragraph style into them). Runs: booleans and the colour are used as given (nil colour =
/// automatic); the font family and size fall back to the character style, then the paragraph
/// style (or Normal), then the document defaults. The paragraph style supplies tab stops when the
/// paragraph has none, and the formatting of the paragraph mark when `markRun` is nil.
///
/// Word properties shown with AppKit means: paragraph borders and shading as a
/// `KtavParagraphBlock` (shared by consecutive paragraphs with the same borders), table borders
/// per cell edge and row heights as the cells' minimum height, cropped pictures as a cropped
/// attachment image (`KtavImageInfo` keeps the crop, alt text and anchor), hidden text and all
/// caps in `PagedTextEngine`'s glyph generation, run shading as `.backgroundColor`.
enum DocxImport {

    /// The body (or any block list) as editor text. Paragraphs are separated by "\n"; the last
    /// paragraph has no break (the editor's convention), except inside tables.
    static func attributedString(blocks: [DocBlock], model: DocModel, contentWidth: Double) -> NSAttributedString {
        text(blocks: blocks, model: model, contentWidth: contentWidth, headerFooter: false).text
    }

    /// Header or footer content. No page breaks; tab stops beyond the right margin are pulled in.
    static func headerFooterText(blocks: [DocBlock], model: DocModel, contentWidth: Double) -> NSAttributedString {
        text(blocks: blocks, model: model, contentWidth: contentWidth, headerFooter: true).text
    }

    /// The body or a header/footer as editor text, and its last paragraph when that one is empty:
    /// it has no characters in the editor, so its formatting (Word's final paragraph mark) is
    /// kept apart and given back by `DocModelBuilder` (`trailingParagraph`).
    static func text(blocks: [DocBlock], model: DocModel, contentWidth: Double,
                     headerFooter: Bool) -> (text: NSAttributedString, trailingParagraph: DocParagraph?) {
        let b = Builder(shared: Shared(model: model), contentWidth: contentWidth, isHeaderFooter: headerFooter,
                        allowsPageBreaks: !headerFooter)
        let text = b.build(blocks)
        return (text, b.trailingParagraph)
    }

    // MARK: - Shared state (styles, lists, caches, note numbering)

    final class Shared {
        let model: DocModel
        let stylesById: [String: DocStyle]
        let normal: DocStyle?
        let listsById: [Int: DocList]
        var footnoteCount = 0
        var endnoteCount = 0
        var imageCount = 0
        var runCache: [RunKey: [NSAttributedString.Key: Any]] = [:]
        /// List markers repeat ("1." … "99.", "•" in a few fonts): measured once each.
        var markerWidths: [String: CGFloat] = [:]
        /// One `.ktavList` object per list level (identity makes later equality checks cheap).
        var listAttributes: [Int: KtavListAttribute] = [:]

        func listAttribute(_ list: DocList, level: Int) -> KtavListAttribute {
            let key = list.id &* 16 &+ max(0, min(15, level))
            if let a = listAttributes[key], a.list.id == list.id { return a }
            let a = KtavListAttribute(list: list, level: level)
            listAttributes[key] = a
            return a
        }

        init(model: DocModel) {
            self.model = model
            var styles: [String: DocStyle] = [:]
            for s in model.styles where styles[s.id] == nil { styles[s.id] = s }
            stylesById = styles
            normal = model.styles.normal
            var lists: [Int: DocList] = [:]
            for l in model.lists where lists[l.id] == nil { lists[l.id] = l }
            listsById = lists
        }

        func paragraphStyle(id: String?) -> DocStyle? {
            if let id, let s = stylesById[id], s.kind == .paragraph { return s }
            return normal
        }

        func characterStyle(id: String?) -> DocStyle? {
            guard let id, let s = stylesById[id], s.kind == .character else { return nil }
            return s
        }

        var defaultFamily: String {
            let f = normal?.run.fontFamily ?? model.defaultFontFamily
            return f.isEmpty ? KtavSettings.shared.defaultFontFamily : f
        }

        var defaultSize: Double {
            let s = normal?.run.fontSize ?? model.defaultFontSize
            return s > 0 ? s : KtavSettings.shared.defaultFontSize
        }
    }

    struct RunKey: Hashable {
        var family: String
        var size: Double
        var bold, italic, underline, strike, doubleUnderline, doubleStrike, caps, smallCaps: Bool
        var color: String?
        var highlight: String?
        var verticalAlign: Int
        var spacing: Double
        var styleId: String?
        var link: String?
        var anchor: String?
        var hidden: Bool
        var shading: String?
        var csFamily: String?
        var csSize: Double?
        var complexField: DocComplexField?

        init(_ r: DocRun) {
            family = r.fontFamily ?? ""
            size = r.fontSize ?? 0
            bold = r.bold; italic = r.italic; underline = r.underline; strike = r.strikethrough
            doubleUnderline = r.doubleUnderline; doubleStrike = r.doubleStrikethrough
            caps = r.allCaps; smallCaps = r.smallCaps
            color = r.colorHex; highlight = r.highlightHex
            verticalAlign = r.verticalAlign; spacing = r.characterSpacing
            styleId = r.styleId; link = r.link; anchor = r.anchor
            hidden = r.hidden; shading = r.shadingHex; csFamily = r.csFontFamily; csSize = r.csFontSize
            complexField = r.complexField
        }
    }

    // MARK: - Builder

    final class Builder {
        let shared: Shared
        let contentWidth: Double
        let isHeaderFooter: Bool
        let allowsPageBreaks: Bool
        let out = NSMutableAttributedString()
        var numbering = ListNumbering.State()
        /// The last top-level paragraph, when it is empty (no characters in the editor).
        private(set) var trailingParagraph: DocParagraph?
        /// The box of the previous paragraph, which the next one joins when it has the same
        /// borders/shading in the same container.
        private var boxes = KtavParagraphBlock.Joiner()

        init(shared: Shared, contentWidth: Double, isHeaderFooter: Bool, allowsPageBreaks: Bool) {
            self.shared = shared
            self.contentWidth = max(36, contentWidth)
            self.isHeaderFooter = isHeaderFooter
            self.allowsPageBreaks = allowsPageBreaks
        }

        func build(_ blocks: [DocBlock]) -> NSAttributedString {
            out.beginEditing()
            appendBlocks(blocks, textBlocks: [], terminateLast: false, availableWidth: contentWidth, topLevel: true)
            out.endEditing()
            return out
        }

        // MARK: Blocks

        func appendBlocks(_ blocks: [DocBlock], textBlocks: [NSTextBlock], terminateLast: Bool,
                          availableWidth: Double, topLevel: Bool) {
            let items = adjustedForContextualSpacing(blocks)
            for (i, block) in items.enumerated() {
                let isLast = i == items.count - 1
                switch block {
                case .paragraph(let p):
                    let terminate = !isLast || terminateLast
                    let pageBreaks = topLevel && allowsPageBreaks
                    if pageBreaks && p.pageBreakBefore && out.length > 0 && !endsWithPageBreak() {
                        appendPageBreakParagraph(like: p, textBlocks: textBlocks)
                    }
                    let before = out.length
                    appendParagraph(p, textBlocks: textBlocks, terminate: terminate, availableWidth: availableWidth)
                    if topLevel && isLast && !terminate && out.length == before, case .paragraph(let original) = blocks[i] {
                        trailingParagraph = original
                    }
                    if pageBreaks, terminate, !isLast, let sb = p.sectionBreak, sb != .continuous {
                        appendPageBreakParagraph(like: p, textBlocks: textBlocks)
                    }
                case .table(let t):
                    boxes.reset()
                    appendTable(t, outer: textBlocks, availableWidth: availableWidth)
                    boxes.reset()
                }
            }
        }

        private func endsWithPageBreak() -> Bool {
            let s = out.mutableString
            guard s.length >= 2 else { return false }
            return s.character(at: s.length - 2) == 0x0C && s.character(at: s.length - 1) == 0x0A
        }

        /// Word: no space between paragraphs of the same style when they ask for it (List Paragraph).
        func adjustedForContextualSpacing(_ blocks: [DocBlock]) -> [DocBlock] {
            guard blocks.count >= 2 else { return blocks }
            var result = blocks
            let normalId = shared.normal?.id ?? "Normal"
            for i in 0..<(result.count - 1) {
                guard case .paragraph(var a) = result[i], case .paragraph(var b) = result[i + 1] else { continue }
                guard (a.styleId ?? normalId) == (b.styleId ?? normalId) else { continue }
                if a.contextualSpacing && a.spaceAfter != 0 { a.spaceAfter = 0; result[i] = .paragraph(a) }
                if b.contextualSpacing && b.spaceBefore != 0 { b.spaceBefore = 0; result[i + 1] = .paragraph(b) }
            }
            return result
        }

        // MARK: Paragraphs

        func appendParagraph(_ source: DocParagraph, textBlocks: [NSTextBlock], terminate: Bool, availableWidth: Double) {
            var p = source
            let style = shared.paragraphStyle(id: p.styleId)
            if p.tabStops.isEmpty, let tabs = style?.paragraph.tabStops, !tabs.isEmpty { p.tabStops = tabs }
            // A tab stop at (or just past) the right margin would wrap the rest of the line in
            // TextKit; Word aligns the text there (TOC page numbers, "Left⇥Center⇥Right" headers).
            // The file's position is kept for saving.
            let limit = max(10, availableWidth - max(0, p.endIndent) - 1)
            var tabOriginals: [Int: Double] = [:]
            let pulled = p.tabStops.indices.filter {
                p.tabStops[$0].position > limit && (isHeaderFooter || p.tabStops[$0].position <= limit + 72)
            }
            for (k, i) in pulled.enumerated() {
                // Several stops past the margin: 1 twip apart, in order, each with its own key.
                let shown = limit - Double(pulled.count - 1 - k) * 0.05
                tabOriginals[AttributeMapping.tabKey(CGFloat(shown))] = p.tabStops[i].position
                p.tabStops[i].position = shown
            }

            let start = out.length
            var list: DocList?
            var listAttribute: KtavListAttribute?
            var markerWidth: CGFloat?
            if let ref = p.list, let l = shared.listsById[ref.listId] {
                // The reader has applied the level's indents already: a paragraph's 0/0 indents
                // are its own (number flush with the margin).
                list = l
                listAttribute = shared.listAttribute(l, level: ref.level)
                let level = l.level(ref.level)
                let marker = numbering.next(ListNumbering.Item(list: l, level: ref.level))
                markerWidth = measureMarker(marker, paragraph: p, style: style, level: level)
            } else if p.list != nil {
                p.list = nil   // unknown list id: plain paragraph
            }

            for run in p.runs { appendRun(run, paragraphStyle: style) }

            if terminate {
                out.append(NSAttributedString(string: "\n", attributes: markAttributes(p, style: style)))
            }
            let range = NSRange(location: start, length: out.length - start)
            guard range.length > 0 else { return }
            var attrs = AttributeMapping.paragraphAttributes(p, list: list, headingLevel: style?.headingLevel ?? 0,
                                                             listMarkerWidth: markerWidth, listAttribute: listAttribute,
                                                             tabOriginalPositions: tabOriginals)
            var blocks = textBlocks
            if let box = paragraphBox(for: p, outer: textBlocks) { blocks.append(box) }
            if !blocks.isEmpty, let ps = attrs[.paragraphStyle] as? NSParagraphStyle,
               let m = ps.mutableCopy() as? NSMutableParagraphStyle {
                m.textBlocks = blocks
                attrs[.paragraphStyle] = m.copy()
            }
            out.addAttributes(attrs, range: range)
        }

        /// The text block drawing a paragraph's borders and shading: the previous paragraph's
        /// when it has the same borders in the same container (one box, as in Word), nil when the
        /// paragraph has neither. With a `between` border every paragraph gets its own block, and
        /// the line between two of them is the upper one's bottom border.
        func paragraphBox(for p: DocParagraph, outer: [NSTextBlock]) -> KtavParagraphBlock? {
            boxes.box(for: p, outer: outer)
        }

        /// The page-break paragraph ("\f\n") inserted for `pageBreakBefore` and next-page section breaks.
        func appendPageBreakParagraph(like p: DocParagraph, textBlocks: [NSTextBlock]) {
            boxes.reset()
            var q = p
            q.runs = []
            q.styleId = nil   // never an empty "heading" if it outlives its paragraph
            q.list = nil
            q.keepWithNext = false
            q.keepLinesTogether = false
            q.pageBreakBefore = false
            q.contextualSpacing = false
            q.sectionBreak = nil
            q.section = nil
            q.borders = nil
            q.bookmarks = []
            q.shadingHex = nil
            q.spaceBefore = 0
            q.spaceAfter = 0
            // A tiny line, so that it still fits at the bottom of a full page (otherwise it would
            // move to the next page and leave it blank).
            q.lineSpacingRule = .multiple
            q.lineHeightMultiple = 1
            var mark = q.markRun ?? DocRun("")
            mark.fontSize = 2
            mark.verticalAlign = 0
            q.markRun = mark
            let style = shared.paragraphStyle(id: q.styleId)
            let start = out.length
            out.append(NSAttributedString(string: "\u{000C}\n", attributes: markAttributes(q, style: style)))
            var attrs = AttributeMapping.paragraphAttributes(q, list: nil, headingLevel: 0, listMarkerWidth: nil)
            attrs.removeValue(forKey: .ktavParagraphExtras)
            out.addAttributes(attrs, range: NSRange(location: start, length: 2))
        }

        func markAttributes(_ p: DocParagraph, style: DocStyle?) -> [NSAttributedString.Key: Any] {
            var run = p.markRun ?? DocRun("")
            run.content = .text("")
            run.link = nil
            run.anchor = nil
            run.complexField = nil
            var a = attributes(for: run, paragraphStyle: style)
            a.removeValue(forKey: .link)
            a.removeValue(forKey: .ktavAnchor)
            return a
        }

        func measureMarker(_ marker: String, paragraph p: DocParagraph, style: DocStyle?, level: DocListLevel) -> CGFloat? {
            guard !marker.isEmpty else { return nil }
            var run = p.markRun ?? p.runs.first(where: { if case .text = $0.content { return true }; return false }) ?? DocRun("")
            run.content = .text("")
            run.verticalAlign = 0
            if let f = level.markerFont { run.fontFamily = f }
            let a = attributes(for: run, paragraphStyle: style)
            let font = (a[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 12)
            let key = marker + "|" + font.fontName + "|\(font.pointSize)"
            if let w = shared.markerWidths[key] { return w }
            let w = ceil((marker as NSString).size(withAttributes: [.font: font]).width)
            shared.markerWidths[key] = w
            return w
        }

        // MARK: Runs

        func effectiveRun(_ r: DocRun, paragraphStyle ps: DocStyle?) -> DocRun {
            var e = r
            let cs = shared.characterStyle(id: r.styleId)
            let defaultFamily = shared.defaultFamily
            let defaultSize = shared.defaultSize
            // A resolved character style always carries a family/size; only differing values are its own.
            let csFamily = cs?.run.fontFamily.flatMap { $0 == defaultFamily ? nil : $0 }
            let csSize = cs?.run.fontSize.flatMap { $0 == defaultSize ? nil : $0 }
            e.fontFamily = r.fontFamily ?? csFamily ?? ps?.run.fontFamily ?? defaultFamily
            e.fontSize = r.fontSize ?? csSize ?? ps?.run.fontSize ?? defaultSize
            // Runs are fully resolved by the reader: a nil colour is Word's "automatic", which may
            // override a coloured style (w:color w:val="auto"); it stays nil (black).
            if let f = e.fontFamily, f.isEmpty { e.fontFamily = defaultFamily }
            if let s = e.fontSize, !(s > 0 && s < 1640) { e.fontSize = defaultSize }
            return e
        }

        func attributes(for run: DocRun, paragraphStyle ps: DocStyle?) -> [NSAttributedString.Key: Any] {
            let e = effectiveRun(run, paragraphStyle: ps)
            let key = RunKey(e)
            if let cached = shared.runCache[key] { return cached }
            let a = AttributeMapping.runAttributes(e, defaults: nil)
            shared.runCache[key] = a
            return a
        }

        static func sanitize(_ t: String) -> String {
            // Paragraph breaks inside a run would split the paragraph: make them line breaks.
            guard t.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\u{2029}" || $0 == "\r\n" }) else { return t }
            var s = t.replacingOccurrences(of: "\r\n", with: "\u{2028}")
            s = s.replacingOccurrences(of: "\n", with: "\u{2028}")
            s = s.replacingOccurrences(of: "\r", with: "\u{2028}")
            return s.replacingOccurrences(of: "\u{2029}", with: "\u{2028}")
        }

        func appendRun(_ run: DocRun, paragraphStyle ps: DocStyle?) {
            switch run.content {
            case .text(let t):
                guard !t.isEmpty else { return }
                var text = Self.sanitize(t)
                if !allowsPageBreaks { text = text.replacingOccurrences(of: "\u{000C}", with: "") }
                guard !text.isEmpty else { return }
                out.append(NSAttributedString(string: text, attributes: attributes(for: run, paragraphStyle: ps)))
            case .image(let img):
                var a = attributes(for: run, paragraphStyle: ps)
                a.removeValue(forKey: .link)
                out.append(attachmentString(img, attributes: a))
            case .field(let f):
                var a = attributes(for: run, paragraphStyle: ps)
                a[.ktavField] = HeaderFooterFields.encode(f.kind, format: f.format)
                var text = Self.sanitize(f.result).replacingOccurrences(of: "\u{2028}", with: "")
                    .replacingOccurrences(of: "\u{000C}", with: "")
                if text.isEmpty { text = "1" }
                out.append(NSAttributedString(string: text, attributes: a))
            case .note(let n):
                let number: String
                switch n.kind {
                case .footnote:
                    shared.footnoteCount += 1
                    number = String(shared.footnoteCount)
                case .endnote:
                    shared.endnoteCount += 1
                    number = ListNumbering.format(shared.endnoteCount, .lowerRoman)
                }
                var r = run
                r.verticalAlign = 1
                var a = attributes(for: r, paragraphStyle: ps)
                let content = noteContent(n.blocks)
                a[.ktavNote] = KtavNoteAttribute(kind: n.kind, content: content)
                let tip = content.string.replacingOccurrences(of: "\u{FFFC}", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !tip.isEmpty { a[.toolTip] = String(tip.prefix(1000)) }
                out.append(NSAttributedString(string: number, attributes: a))
            }
        }

        func noteContent(_ blocks: [DocBlock]) -> NSAttributedString {
            let b = Builder(shared: shared, contentWidth: contentWidth, isHeaderFooter: false, allowsPageBreaks: false)
            return b.build(blocks)
        }

        // MARK: Images

        func attachmentString(_ img: DocImage, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
            shared.imageCount += 1
            let ext = Self.fileExtension(for: img)
            let wrapper = FileWrapper(regularFileWithContents: img.data)
            wrapper.preferredFilename = "image\(shared.imageCount).\(ext)"
            let attachment = NSTextAttachment(fileWrapper: wrapper)

            let decodable = !DocModelBuilder.keepsOriginalBytes(extension: ext)
            var image: NSImage? = decodable && !img.data.isEmpty ? NSImage(data: img.data) : nil
            if let i = image, i.representations.isEmpty || i.size.width < 1 || i.size.height < 1 { image = nil }
            var size = NSSize(width: img.widthPoints, height: img.heightPoints)
            let fileSizeIsValid = size.width >= 1 && size.height >= 1 && size.width < 20_000 && size.height < 20_000
            if !fileSizeIsValid {
                size = image?.size ?? NSSize(width: 96, height: 96)
                if !(size.width >= 1 && size.height >= 1) { size = NSSize(width: 96, height: 96) }
            }
            let shown: NSImage
            if let image {
                if let crop = img.crop, let cropped = AttachmentSizing.croppedImage(image, crop: crop, size: size) {
                    shown = cropped   // the file wrapper keeps the whole picture, saved with the crop
                } else {
                    shown = image
                    shown.size = size
                }
            } else {
                shown = AttachmentSizing.placeholderImage(size: size, label: ext.uppercased())
            }
            attachment.attachmentCell = NSTextAttachmentCell(imageCell: shown)
            // Shown smaller when it doesn't fit the page (`AttachmentSizing.fit`), saved at this size.
            if fileSizeIsValid { AttachmentSizing.rememberFileSize(size, of: attachment) }
            var a = attributes
            a[.attachment] = attachment
            if let alt = img.altText, !alt.isEmpty { a[.toolTip] = alt }
            let info = KtavImageInfo(attachment: attachment, altText: img.altText, crop: img.crop, anchor: img.anchor,
                                     rotation: img.rotation, flipHorizontal: img.flipHorizontal,
                                     flipVertical: img.flipVertical)
            if !info.isEmpty { a[.ktavImageInfo] = info }
            return NSAttributedString(string: "\u{FFFC}", attributes: a)
        }

        static func fileExtension(for img: DocImage) -> String {
            var ext = img.fileExtension.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            if ext == "jpg" { ext = "jpeg" }
            if ext == "tif" { ext = "tiff" }
            if let sniffed = DocModelBuilder.sniff(img.data) { ext = sniffed }
            if ext.isEmpty || ext.count > 5 || !ext.allSatisfy({ $0.isLetter || $0.isNumber }) { ext = "bin" }
            return ext
        }

        // MARK: Tables

        /// Column widths in logical order (points), scaled to fit `available`.
        static func columnWidths(_ t: DocTable, columns n: Int, available: Double) -> [Double] {
            var widths: [Double]
            if t.columnWidths.count >= n, t.columnWidths.prefix(n).allSatisfy({ $0 > 0 && $0.isFinite }) {
                widths = Array(t.columnWidths.prefix(n))
            } else {
                var fromCells = [Double?](repeating: nil, count: n)
                for c in t.cells where c.columnSpan <= 1 && c.column >= 0 && c.column < n {
                    if let w = c.widthPoints, w > 0, w.isFinite, fromCells[c.column] == nil { fromCells[c.column] = w }
                }
                let known = fromCells.compactMap { $0 }
                if known.isEmpty {
                    widths = Array(repeating: available / Double(n), count: n)
                } else {
                    let rest = max(0, available - known.reduce(0, +))
                    let missing = fromCells.filter { $0 == nil }.count
                    let fill = missing > 0 ? max(18, rest / Double(missing)) : 0
                    widths = fromCells.map { $0 ?? fill }
                }
            }
            let total = widths.reduce(0, +)
            if total > available + 0.5, total > 0 {
                let k = available / total
                widths = widths.map { $0 * k }
            }
            return widths.map { max(6, $0) }
        }

        func appendTable(_ t: DocTable, outer: [NSTextBlock], availableWidth: Double) {
            let maxCol = t.cells.map { $0.column + max(1, $0.columnSpan) }.max() ?? 0
            let n = max(1, min(63, max(t.numberOfColumns, maxCol)))
            let table = KtavTextTable()
            table.numberOfColumns = n
            table.layoutAlgorithm = .fixedLayoutAlgorithm
            table.collapsesBorders = true
            table.hidesEmptyCells = false
            table.isRightToLeft = t.isRTL
            table.docAlignment = t.alignment
            table.docIndent = t.indent
            table.styleId = t.styleId
            table.headerRowCount = t.headerRowCount
            table.positionXML = t.positionXML
            table.cantSplitRows = t.cantSplitRows
            // A table whose only borders are on some cells (forms, signature lines) has no table
            // grid: the empty set keeps the other cells borderless on screen and when saving.
            let cellBordersOnly = t.borders == nil && t.cells.contains { $0.borders != nil }
            table.docBorders = t.bordered ? (t.borders ?? (cellBordersOnly ? DocBorders() : nil)) : nil

            let available = max(36, availableWidth)
            let logical = Self.columnWidths(t, columns: n, available: available)
            let display = t.isRTL ? Array(logical.reversed()) : logical
            if t.columnWidths.count == n, zip(t.columnWidths, logical).contains(where: { abs($0 - $1) > 0.01 }) {
                // Narrowed to fit: the file's grid is saved while the columns keep these widths.
                table.docColumnWidths = t.columnWidths
                table.shownColumnWidths = display
            }
            let tableWidth = display.reduce(0, +)
            table.setContentWidth(CGFloat(tableWidth), type: .absoluteValueType)

            // Horizontal position.
            let free = max(0, available - tableWidth)
            var left: Double
            switch t.alignment {
            case .center: left = free / 2
            case .end: left = t.isRTL ? max(0, t.indent) : free - max(0, t.indent)
            default: left = t.isRTL ? free - max(0, t.indent) : max(0, t.indent)
            }
            left = max(0, min(free, left))
            if left > 0.5 { table.setWidth(CGFloat(left), type: .absoluteValueType, for: .margin, edge: .minX) }

            // Borders per cell edge: the cell's own, else the table's sides / inside lines (a
            // uniform grid for a table without its own borders); none when not bordered.
            let tableBorders = t.borders
                ?? (cellBordersOnly ? DocBorders() : TableBorders.grid(width: t.borderWidth, colorHex: t.borderColorHex))
            if t.bordered {
                var all: [DocBorder?] = [tableBorders.top, tableBorders.bottom, tableBorders.start, tableBorders.end,
                                         tableBorders.insideH, tableBorders.insideV]
                for c in t.cells { if let b = c.borders { all += [b.top, b.bottom, b.start, b.end] } }
                for case let b? in all {
                    if let k = TableBorders.key(b), table.borderStyles[k] == nil { table.borderStyles[k] = b }
                }
            }
            let padding = max(0, min(72, t.cellPadding))
            let rows = max(1, t.numberOfRows)
            for (r, h) in t.rowHeights.enumerated() where r < rows {
                if let h, h.exact, h.value > 0, h.value.isFinite {
                    table.exactRowHeights.insert(Int((min(h.value, 1584) * 20).rounded()))
                }
            }

            struct Placed { var cell: DocTableCell; var row: Int; var column: Int; var rowSpan: Int; var columnSpan: Int }
            var placed: [Placed] = []
            for c in t.cells {
                guard c.row >= 0, c.row < rows, c.column >= 0, c.column < n else { continue }
                let span = max(1, min(n - c.column, c.columnSpan))
                let rowSpan = max(1, min(rows - c.row, c.rowSpan))
                let col = t.isRTL ? n - c.column - span : c.column
                placed.append(Placed(cell: c, row: c.row, column: col, rowSpan: rowSpan, columnSpan: span))
            }
            // TextKit wants cells in row-major order, left to right.
            placed.sort { a, b in a.row != b.row ? a.row < b.row : a.column < b.column }
            if placed.isEmpty {
                placed = [Placed(cell: DocTableCell(row: 0, column: 0), row: 0, column: 0, rowSpan: 1, columnSpan: n)]
            }

            for item in placed {
                let block = NSTextTableBlock(table: table, startingRow: item.row, rowSpan: item.rowSpan,
                                             startingColumn: item.column, columnSpan: item.columnSpan)
                if t.bordered {
                    let logicalColumn = t.isRTL ? n - item.column - item.columnSpan : item.column
                    let e = TableBorders.edges(table: tableBorders, cell: item.cell.borders, row: item.row,
                                               rowSpan: item.rowSpan, rows: rows, column: logicalColumn,
                                               span: item.columnSpan, columns: n)
                    TableBorders.apply(e.top, to: block, edge: .minY)
                    TableBorders.apply(e.bottom, to: block, edge: .maxY)
                    TableBorders.apply(e.start, to: block, edge: TableBorders.startEdge(rightToLeft: t.isRTL))
                    TableBorders.apply(e.end, to: block, edge: TableBorders.endEdge(rightToLeft: t.isRTL))
                }
                let outerWidth = display[item.column..<min(display.count, item.column + item.columnSpan)].reduce(0, +)
                let inner = max(4, outerWidth - 2 * padding - TableBorders.horizontalBorderAllowance(block))
                block.setContentWidth(CGFloat(inner), type: .absoluteValueType)
                block.setWidth(CGFloat(padding), type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(CGFloat(padding), type: .absoluteValueType, for: .padding, edge: .maxX)
                block.setWidth(0, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(0, type: .absoluteValueType, for: .padding, edge: .maxY)
                if item.rowSpan == 1, item.row < t.rowHeights.count, let h = t.rowHeights[item.row],
                   h.value > 0, h.value.isFinite {
                    // Word's row height (at least / exactly): the cell is at least that high.
                    block.setValue(CGFloat(min(h.value, 1584)), type: .absoluteValueType, for: .minimumHeight)
                }
                if let bg = item.cell.backgroundHex, let color = NSColor(hex: bg) { block.backgroundColor = color }
                switch item.cell.verticalAlignment {
                case .top: block.verticalAlignment = .topAlignment
                case .center: block.verticalAlignment = .middleAlignment
                case .bottom: block.verticalAlignment = .bottomAlignment
                }

                var content: [DocBlock] = item.cell.paragraphs.map { .paragraph($0) } + item.cell.nestedBlocks
                if content.isEmpty {
                    var p = DocParagraph()
                    p.isRTL = t.isRTL
                    content = [.paragraph(p)]
                } else if case .table = content[content.count - 1] {
                    // Word ends every cell with a paragraph mark.
                    var p = DocParagraph()
                    p.isRTL = t.isRTL
                    content.append(.paragraph(p))
                }
                appendBlocks(content, textBlocks: outer + [block], terminateLast: true,
                             availableWidth: inner, topLevel: false)
            }
        }
    }
}
