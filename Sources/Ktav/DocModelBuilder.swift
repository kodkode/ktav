import AppKit
import KtavCore

/// Converts the editor's attributed string (and the document's styles and headers/footers) into
/// the platform-neutral `DocModel` consumed by `DocxWriter`. The inverse of `DocxImport`.
enum DocModelBuilder {

    /// Document properties Ktav doesn't edit, kept from the opened .docx and written back.
    struct PassThrough {
        /// `DocModel.columns` (final section).
        var columns: DocColumns?
        /// `DocModel.pageNumberStart` as read: the final section's start in a document with
        /// sections (the first page's number is `HeaderFooterOptions.pageNumberStart`).
        var finalSectionPageNumberStart: Int?
        var defaultLatinLanguage: String?
        var defaultEastAsianLanguage: String?
        /// The file's numbering definitions; those referenced only by styles are written again.
        var styleLists: [DocList] = []
        /// The body's last paragraph when it was empty (see `DocxImport.text`).
        var trailingParagraph: DocParagraph?
        /// `DocModel.sectionExtraXML` (final section's page borders, line numbering…).
        var sectionExtraXML: String?
        /// The final section as read (see `FinalSection`); nil for files without sections.
        var importedFinalSection: FinalSection?
        /// The file's title and author (`keepsCoreProperties`): written back instead of the file
        /// name and the current user.
        var keepsCoreProperties = false
        var title: String?
        var author: String?
    }

    /// The final section's headers/footers and page setup when the file was opened: the values
    /// read, and those shown (clamped) where they may differ. Ktav shows and edits only the final
    /// section's; an earlier section that had the same value at import receives the edited one
    /// when saving (Word's headers linked to the previous section, the same page setup), while a
    /// section that was different keeps its own.
    struct FinalSection {
        var headers: DocHeaderFooterSet
        var footers: DocHeaderFooterSet
        var page: PageGeometry
        var shownPage: PageGeometry
        var headerDistance: Double
        var footerDistance: Double
        var shownHeaderDistance: Double
        var shownFooterDistance: Double
        var differentFirstPage: Bool
        var pageNumberFormat: DocNumberFormat?
    }

    /// The full model for saving a .docx.
    static func build(from text: NSAttributedString, geometry: PageGeometry, styles: [DocStyle],
                      headerFooter: HeaderFooterContent?, defaultFontFamily: String, defaultFontSize: Double,
                      rtlSection: Bool = false, defaultLanguage: String? = nil,
                      passThrough: PassThrough = PassThrough()) -> DocModel {
        var model = DocModel()
        model.page = geometry
        model.defaultFontFamily = defaultFontFamily
        model.defaultFontSize = defaultFontSize
        model.styles = styles
        model.defaultLanguage = defaultLanguage
        model.defaultLatinLanguage = passThrough.defaultLatinLanguage
        model.defaultEastAsianLanguage = passThrough.defaultEastAsianLanguage
        model.columns = passThrough.columns
        model.sectionExtraXML = passThrough.sectionExtraXML
        let ctx = Context(contentWidth: geometry.contentWidth, styles: styles)

        model.blocks = blocks(from: text, ctx: ctx, isBody: true, trailing: passThrough.trailingParagraph)

        var firstPageNumber: Int?
        if let hf = headerFooter {
            func set(_ area: HeaderFooterArea) -> DocHeaderFooterSet {
                var s = DocHeaderFooterSet()
                for kind in HeaderFooterKind.allCases {
                    let slot = HeaderFooterSlot(area, kind)
                    guard let t = hf.text(slot) else { continue }
                    let b = blocks(from: t, ctx: ctx, isBody: false, trailing: hf.trailingParagraphs[slot])
                    switch kind {
                    case .primary: s.primary = b
                    case .first: s.first = b
                    case .even: s.even = b
                    }
                }
                return s
            }
            model.headers = set(.header)
            model.footers = set(.footer)
            let o = hf.options
            model.differentFirstPage = o.differentFirstPage
            model.evenAndOddHeaders = o.evenAndOddHeaders
            model.headerDistance = o.headerDistance
            model.footerDistance = o.footerDistance
            model.pageNumberFormat = o.pageNumberFormat
            firstPageNumber = o.pageNumberStart
            if let imported = passThrough.importedFinalSection {
                propagateFinalSection(imported, geometry: geometry, into: &model)
            }
        }
        // Page numbering: the first page's number belongs to the first section. With sections
        // (a section break carrying its `section`), it goes there and `pageNumberStart` stays the
        // final section's; otherwise `pageNumberStart` is the first section's (DocModel rules).
        model.pageNumberStart = firstPageNumber
        if let i = model.blocks.firstIndex(where: { if case .paragraph(let p) = $0 { return p.sectionBreak != nil }; return false }),
           case .paragraph(var p) = model.blocks[i], p.section != nil {
            p.section?.pageNumberStart = firstPageNumber
            model.blocks[i] = .paragraph(p)
            model.pageNumberStart = passThrough.finalSectionPageNumberStart
        }
        // Rich headers/footers replace Ktav's old simple settings (not written, so a stale copy
        // can't come back after another app edits the file).
        model.headerFooter = HeaderFooterSettings()
        model.lists = ctx.lists.lists
        // Numbering definitions used only by styles ("List Number 3"…), so the styles keep it.
        for s in styles {
            guard let ref = s.paragraph.list, !model.lists.contains(where: { $0.id == ref.listId }),
                  let l = passThrough.styleLists.first(where: { $0.id == ref.listId }) else { continue }
            model.lists.append(l)
        }

        let ratio = BidiDetector.rtlRatio(text.string)
        model.rtlSection = ratio > 0.5 || (rtlSection && ratio > 0.05)
        return model
    }

    /// Compatibility entry point (simple header/footer settings).
    static func build(from text: NSAttributedString, geometry: PageGeometry, headerFooter: HeaderFooterSettings,
                      defaultFontFamily: String, defaultFontSize: Double) -> DocModel {
        var model = build(from: text, geometry: geometry, styles: [], headerFooter: nil,
                          defaultFontFamily: defaultFontFamily, defaultFontSize: defaultFontSize)
        model.headerFooter = headerFooter
        return model
    }

    /// Gives the editor's headers/footers and page setup (already in `model`'s final-section
    /// fields) to every earlier section that had the final section's value when the file was
    /// opened (see `FinalSection`). Each property is compared on its own. Page setup and the
    /// header/footer distances go only when they were changed in Ktav, so an untouched file keeps
    /// the values it had even where the shown ones are clamped.
    static func propagateFinalSection(_ f: FinalSection, geometry: PageGeometry, into model: inout DocModel) {
        let pageChanged = geometry != f.shownPage
        let headerDistanceChanged = model.headerDistance != f.shownHeaderDistance
        let footerDistanceChanged = model.footerDistance != f.shownFooterDistance
        for i in model.blocks.indices {
            guard case .paragraph(var p) = model.blocks[i], p.sectionBreak != nil, var s = p.section else { continue }
            if s.headers == f.headers { s.headers = model.headers }
            if s.footers == f.footers { s.footers = model.footers }
            if s.differentFirstPage == f.differentFirstPage { s.differentFirstPage = model.differentFirstPage }
            if s.pageNumberFormat == f.pageNumberFormat { s.pageNumberFormat = model.pageNumberFormat }
            if headerDistanceChanged, s.headerDistance == f.headerDistance { s.headerDistance = model.headerDistance }
            if footerDistanceChanged, s.footerDistance == f.footerDistance { s.footerDistance = model.footerDistance }
            if pageChanged, s.page == f.page { s.page = geometry }
            guard s != p.section else { continue }
            p.section = s
            model.blocks[i] = .paragraph(p)
        }
    }

    // MARK: - Context

    final class Context {
        let contentWidth: Double
        let styles: [DocStyle]
        let stylesById: [String: DocStyle]
        let lists = ListCollector()
        /// Bookmark names already written (a split paragraph copies its bookmarks; Word needs
        /// unique names).
        var bookmarks: Set<String> = []

        init(contentWidth: Double, styles: [DocStyle]) {
            self.contentWidth = max(36, contentWidth)
            self.styles = styles
            var d: [String: DocStyle] = [:]
            for s in styles where d[s.id] == nil { d[s.id] = s }
            stylesById = d
        }

        var normalParagraph: DocParagraph {
            if let n = styles.normal { return n.paragraph }
            // The editor's Normal paragraph (Word: 8 pt after, 1.08 lines).
            let ps = TextDefaults.paragraphStyle()
            var p = DocParagraph()
            p.spaceAfter = Double(ps.paragraphSpacing)
            p.lineHeightMultiple = ps.lineHeightMultiple > 0 ? Double(ps.lineHeightMultiple) : 1
            return p
        }
    }

    /// Distinct list definitions used by the text. Two different definitions that share an id get
    /// separate ids, so their numbering stays apart in Word.
    final class ListCollector {
        private(set) var lists: [DocList] = []
        private var assigned: [(definition: DocList, id: Int)] = []
        private var usedIds: Set<Int> = []
        private var lastAttribute: KtavListAttribute?
        private var lastId = 0

        func id(for attribute: KtavListAttribute) -> Int {
            if let last = lastAttribute, last === attribute { return lastId }
            let def = attribute.list
            let id: Int
            if let found = assigned.first(where: { $0.definition == def }) {
                id = found.id
            } else {
                var newId = def.id
                if newId <= 0 || usedIds.contains(newId) { newId = (usedIds.max() ?? 0) + 1 }
                usedIds.insert(newId)
                assigned.append((def, newId))
                var stored = def
                stored.id = newId
                lists.append(stored)
                id = newId
            }
            lastAttribute = attribute
            lastId = id
            return id
        }
    }

    // MARK: - Blocks

    private struct Item {
        var paragraph: DocParagraph
        /// Table cells enclosing the paragraph, outermost first.
        var cells: [NSTextTableBlock]
    }

    private static func isParagraphBreak(_ c: unichar) -> Bool { c == 0x0A || c == 0x0D || c == 0x2029 }

    /// The paragraphs and tables of `text`.
    /// - Parameters:
    ///   - isBody: page-break paragraphs that stand for `pageBreakBefore` / section breaks are
    ///     folded back into those properties. Elsewhere (headers, footers, notes) page breaks are
    ///     dropped: Word can't have them there.
    ///   - trailing: the file's empty last paragraph (`DocxImport.text`), used for an empty last
    ///     paragraph of `text`.
    static func blocks(from text: NSAttributedString, ctx: Context, isBody: Bool,
                       trailing: DocParagraph? = nil) -> [DocBlock] {
        let ns = text.string as NSString
        let length = ns.length
        var items: [Item] = []

        var location = 0
        var previousExtras: KtavParagraphExtras?
        while location < length {
            let enclosing = ns.paragraphRange(for: NSRange(location: location, length: 0))
            var end = NSMaxRange(enclosing)
            while end > enclosing.location, isParagraphBreak(ns.character(at: end - 1)) { end -= 1 }
            let content = NSRange(location: enclosing.location, length: end - enclosing.location)
            let ps = text.attribute(.paragraphStyle, at: enclosing.location, effectiveRange: nil) as? NSParagraphStyle
            let paragraph = makeParagraph(text, range: content, style: ps, ctx: ctx, allowsPageBreaks: isBody)
            let cells = (ps?.textBlocks ?? []).compactMap { $0 as? NSTextTableBlock }
            // A paragraph split in the editor: both parts share its extras, but its section ends
            // after the last part only (as each bookmark is written once, see `makeParagraph`).
            let extras = text.attribute(.ktavParagraphExtras, at: enclosing.location, effectiveRange: nil) as? KtavParagraphExtras
            if let extras, extras.sectionBreak != nil, extras === previousExtras, let last = items.indices.last {
                items[last].paragraph.sectionBreak = nil
                items[last].paragraph.section = nil
            }
            previousExtras = extras
            items.append(Item(paragraph: paragraph, cells: cells))
            location = NSMaxRange(enclosing)
            if enclosing.length == 0 { break }
        }

        var result = group(items[...], depth: 0, ctx: ctx)

        // A trailing paragraph break means there is one more (empty) paragraph, as in the editor.
        let endsWithBreak = length > 0 && isParagraphBreak(ns.character(at: length - 1))
        let lastIsTable: Bool = { if case .table = result.last { return true }; return false }()
        if length == 0 {
            result.append(.paragraph(emptyParagraph(ctx: ctx, like: nil, trailing: trailing)))
        } else if (endsWithBreak && !(items.last.map { !$0.cells.isEmpty } ?? false)) || lastIsTable {
            // After a table Word always has a paragraph too.
            var like: DocParagraph?
            if let ps = text.attribute(.paragraphStyle, at: length - 1, effectiveRange: nil) as? NSParagraphStyle,
               !ps.textBlocks.contains(where: { $0 is NSTextTableBlock }) {
                like = makeParagraph(text, range: NSRange(location: length - 1, length: 0), style: ps, ctx: ctx,
                                     allowsPageBreaks: isBody)
            }
            result.append(.paragraph(emptyParagraph(ctx: ctx, like: like, trailing: trailing)))
        }

        if isBody { result = foldPageBreaks(result) }
        return restoreContextualSpacing(result, ctx: ctx)
    }

    /// Groups consecutive items into paragraphs and (nested) tables.
    private static func group(_ items: ArraySlice<Item>, depth: Int, ctx: Context) -> [DocBlock] {
        var result: [DocBlock] = []
        var i = items.startIndex
        while i < items.endIndex {
            let item = items[i]
            guard item.cells.count > depth else {
                result.append(.paragraph(item.paragraph))
                i += 1
                continue
            }
            let table = item.cells[depth].table
            var j = i
            while j < items.endIndex, items[j].cells.count > depth, items[j].cells[depth].table === table { j += 1 }
            result.append(.table(makeTable(table, items: items[i..<j], depth: depth, ctx: ctx)))
            i = j
        }
        return result
    }

    private static func makeTable(_ table: NSTextTable, items: ArraySlice<Item>, depth: Int, ctx: Context) -> DocTable {
        // Cells in text order, each with its items.
        var order: [NSTextTableBlock] = []
        var cellItems: [ObjectIdentifier: [Item]] = [:]
        for item in items {
            let block = item.cells[depth]
            let key = ObjectIdentifier(block)
            if cellItems[key] == nil { order.append(block); cellItems[key] = [] }
            cellItems[key]?.append(item)
        }
        let maxCol = order.map { $0.startingColumn + max(1, $0.columnSpan) }.max() ?? 1
        let n = max(1, table.numberOfColumns, maxCol)
        let ktav = table as? KtavTextTable
        let rtl = ktav?.isRightToLeft ?? false

        // Visual column widths from the blocks (outer width = content + padding + border).
        func outerWidth(_ b: NSTextTableBlock) -> Double? {
            let v = Double(b.value(for: .width))
            guard v > 0 else { return nil }
            let pad = Double(b.width(for: .padding, edge: .minX) + b.width(for: .padding, edge: .maxX))
            let border = TableBorders.horizontalBorderAllowance(b)
            switch b.valueType(for: .width) {
            case .absoluteValueType: return v + pad + border
            case .percentageValueType: return v * ctx.contentWidth / 100 + pad + border
            @unknown default: return nil
            }
        }
        var visual = [Double?](repeating: nil, count: n)
        for b in order where b.columnSpan == 1 && b.startingColumn >= 0 && b.startingColumn < n {
            if visual[b.startingColumn] == nil { visual[b.startingColumn] = outerWidth(b) }
        }
        for b in order where b.columnSpan > 1 && b.startingColumn >= 0 {
            // Spread spanning cells over columns still unknown.
            let cols = b.startingColumn..<min(n, b.startingColumn + b.columnSpan)
            let unknown = cols.filter { visual[$0] == nil }
            guard !unknown.isEmpty, let total = outerWidth(b) else { continue }
            let known = cols.compactMap { visual[$0] }.reduce(0, +)
            let each = max(6, (total - known) / Double(unknown.count))
            for c in unknown { visual[c] = each }
        }
        let fallback = ctx.contentWidth / Double(n)
        let visualWidths = visual.map { $0 ?? fallback }
        // A table narrowed to fit the page whose columns weren't changed: the file's grid.
        var logicalWidths = rtl ? Array(visualWidths.reversed()) : visualWidths
        var usesFileGrid = false
        if let k = ktav, k.docColumnWidths.count == n, k.shownColumnWidths.count == n,
           zip(k.shownColumnWidths, visualWidths).allSatisfy({ abs($0 - $1) < 0.5 }),
           k.docColumnWidths.allSatisfy({ $0 > 0 && $0.isFinite }) {
            logicalWidths = k.docColumnWidths
            usesFileGrid = true
        }

        var docCells: [DocTableCell] = []
        var cellEdges: [TableBorders.Edges?] = []   // shown edges of each cell, logical sides
        var bordered = false
        var borderWidth = 0.5
        var borderColorHex: String?
        var padding: Double?
        let rows = max(1, order.map { $0.startingRow + max(1, $0.rowSpan) }.max() ?? 1)
        var rowHeights = [DocRowHeight?](repeating: nil, count: rows)
        for block in order {
            let span = max(1, min(n - block.startingColumn, block.columnSpan))
            let visualColumn = max(0, min(n - 1, block.startingColumn))
            let column = rtl ? max(0, n - visualColumn - span) : visualColumn
            let blocks = restoreContextualSpacing(group((cellItems[ObjectIdentifier(block)] ?? [])[...], depth: depth + 1, ctx: ctx), ctx: ctx)
            var paragraphs: [DocParagraph] = []
            var nested: [DocBlock] = []
            for b in blocks {
                if nested.isEmpty, case .paragraph(let p) = b { paragraphs.append(p) } else { nested.append(b) }
            }
            var cell = DocTableCell(row: max(0, block.startingRow), column: column, rowSpan: max(1, block.rowSpan),
                                    columnSpan: span, paragraphs: paragraphs)
            cell.nestedBlocks = nested
            if let bg = block.backgroundColor?.hexString, let rgb = HexColor(hex: bg), !rgb.isNearWhite {
                cell.backgroundHex = bg
            }
            switch block.verticalAlignment {
            case .middleAlignment: cell.verticalAlignment = .center
            case .bottomAlignment: cell.verticalAlignment = .bottom
            default: cell.verticalAlignment = .top
            }
            if usesFileGrid {
                let lc = column..<min(n, column + span)
                cell.widthPoints = lc.map { logicalWidths[$0] }.reduce(0, +)
            } else {
                let vc = visualColumn..<min(n, visualColumn + span)
                cell.widthPoints = vc.map { visualWidths[$0] }.reduce(0, +)
            }
            // The edges as shown (what the user sees is saved, also after Borders on/off).
            func border(_ edge: NSRectEdge) -> DocBorder? {
                guard let key = TableBorders.key(of: block, edge: edge) else { return nil }
                if let known = ktav?.borderStyles[key] { return known }
                return DocBorder(style: "single", width: Double(block.width(for: .border, edge: edge)),
                                 colorHex: block.borderColor(for: edge)?.hexString.flatMap { hex in
                                     HexColor(hex: hex).map { $0.isNearBlack ? nil : hex } ?? nil })
            }
            let edges = TableBorders.Edges(top: border(.minY), bottom: border(.maxY),
                                           start: border(TableBorders.startEdge(rightToLeft: rtl)),
                                           end: border(TableBorders.endEdge(rightToLeft: rtl)))
            if let first = [edges.top, edges.start, edges.bottom, edges.end].compactMap({ $0 }).first {
                if !bordered {
                    borderWidth = first.width
                    borderColorHex = first.colorHex
                }
                bordered = true
            }
            cellEdges.append(edges)
            if padding == nil { padding = Double(block.width(for: .padding, edge: .minX)) }
            // Row heights: a cell's minimum height (rows inserted in the editor copy it).
            let minHeight = Double(block.value(for: .minimumHeight))
            if block.rowSpan <= 1, block.startingRow >= 0, block.startingRow < rows, minHeight > 0,
               block.valueType(for: .minimumHeight) == .absoluteValueType, rowHeights[block.startingRow] == nil {
                let exact = ktav?.exactRowHeights.contains(Int((minHeight * 20).rounded())) ?? false
                rowHeights[block.startingRow] = DocRowHeight(value: minHeight, exact: exact)
            }
            docCells.append(cell)
        }

        var t = DocTable(numberOfColumns: n, cells: docCells, isRTL: rtl)
        t.columnWidths = logicalWidths
        t.bordered = bordered
        t.borderWidth = borderWidth
        if let hex = borderColorHex, let rgb = HexColor(hex: hex), !rgb.isNearBlack { t.borderColorHex = hex }
        t.cellPadding = padding ?? 5.4
        if rowHeights.contains(where: { $0 != nil }) { t.rowHeights = rowHeights }
        if let k = ktav {
            t.alignment = k.docAlignment
            t.indent = k.docIndent
            t.styleId = k.styleId
            t.headerRowCount = k.headerRowCount
            t.positionXML = k.positionXML
            t.cantSplitRows = k.cantSplitRows.filter { $0 >= 0 && $0 < rows }
        }
        if bordered { assignBorders(&t, shown: cellEdges, fileBorders: ktav?.docBorders) }
        return t
    }

    /// Table and cell borders that draw what the cells show (`edges`, logical sides per cell):
    /// * the file's table borders, when every cell still shows what they imply;
    /// * a uniform grid (table borders only), when every edge shows the same line;
    /// * else the file's table borders (or a grid), with explicit borders on every cell whose
    ///   edges differ from what those imply.
    private static func assignBorders(_ t: inout DocTable, shown edges: [TableBorders.Edges?], fileBorders: DocBorders?) {
        let rows = t.numberOfRows, columns = t.numberOfColumns
        func implied(by table: DocBorders, cell c: DocTableCell) -> TableBorders.Edges {
            TableBorders.edges(table: table, cell: nil, row: c.row, rowSpan: c.rowSpan, rows: rows,
                               column: c.column, span: c.columnSpan, columns: columns)
        }
        func looksSame(_ a: TableBorders.Edges, _ b: TableBorders.Edges) -> Bool {
            TableBorders.key(a.top) == TableBorders.key(b.top) && TableBorders.key(a.bottom) == TableBorders.key(b.bottom)
                && TableBorders.key(a.start) == TableBorders.key(b.start) && TableBorders.key(a.end) == TableBorders.key(b.end)
        }
        func matches(_ table: DocBorders) -> Bool {
            for (i, c) in t.cells.enumerated() where i < edges.count {
                guard let e = edges[i], looksSame(e, implied(by: table, cell: c)) else { return false }
            }
            return true
        }
        if let file = fileBorders, matches(file) {
            t.borders = file
            return
        }
        let lines = edges.compactMap { $0 }.flatMap { [$0.top, $0.bottom, $0.start, $0.end] }
        if let first = lines.first, let line = first, lines.allSatisfy({ TableBorders.key($0) == TableBorders.key(line) }) {
            var grid = DocBorders()
            grid.top = line; grid.bottom = line; grid.start = line; grid.end = line
            grid.insideH = line; grid.insideV = line
            t.borders = grid
            return
        }
        let base = fileBorders ?? TableBorders.grid(width: t.borderWidth, colorHex: t.borderColorHex)
        t.borders = base
        for i in t.cells.indices where i < edges.count {
            guard let e = edges[i], !looksSame(e, implied(by: base, cell: t.cells[i])) else { continue }
            var b = DocBorders()
            b.top = e.top; b.bottom = e.bottom; b.start = e.start; b.end = e.end
            t.cells[i].borders = b
        }
    }

    /// A paragraph that is only a page break ("\f") right before a paragraph with
    /// `pageBreakBefore`, or right after one ending a next-page section, stands for that property.
    /// Properties whose page-break paragraph was deleted in the editor are cleared.
    private static func foldPageBreaks(_ blocks: [DocBlock]) -> [DocBlock] {
        func isBreakOnly(_ b: DocBlock?) -> Bool {
            guard case .paragraph(let p)? = b else { return false }
            return p.plainText == "\u{000C}" && p.runs.count == 1
        }
        var out: [DocBlock] = []
        out.reserveCapacity(blocks.count)
        // Only the one break paragraph right after a section break stands for it; a second one is
        // the document's own page break (e.g. a blank page after the cover).
        var foldedAfterSection = false
        var i = 0
        while i < blocks.count {
            let b = blocks[i]
            if isBreakOnly(b) {
                let next: DocBlock? = i + 1 < blocks.count ? blocks[i + 1] : nil
                if case .paragraph(let n)? = next, n.pageBreakBefore { i += 1; continue }
                if !foldedAfterSection, case .paragraph(let prev)? = out.last, let sb = prev.sectionBreak, sb != .continuous {
                    foldedAfterSection = true
                    i += 1
                    continue
                }
                out.append(b)
                foldedAfterSection = false
                i += 1
                continue
            }
            foldedAfterSection = false
            if case .paragraph(var p) = b {
                var changed = false
                if p.pageBreakBefore {
                    let prevWasBreak = i > 0 && isBreakOnly(blocks[i - 1])
                    if !prevWasBreak && !out.isEmpty { p.pageBreakBefore = false; changed = true }
                }
                if let sb = p.sectionBreak, sb != .continuous {
                    let nextIsBreak = i + 1 < blocks.count && isBreakOnly(blocks[i + 1])
                    if !nextIsBreak && i + 1 < blocks.count { p.sectionBreak = .continuous; changed = true }
                }
                out.append(changed ? .paragraph(p) : b)
            } else {
                out.append(b)
            }
            i += 1
        }
        return out
    }

    /// `DocxImport` shows contextual spacing by zeroing the space between paragraphs of the same
    /// style; save the style's spacing again (Word suppresses it there anyway).
    private static func restoreContextualSpacing(_ blocks: [DocBlock], ctx: Context) -> [DocBlock] {
        guard blocks.count >= 2 else { return blocks }
        var result = blocks
        let normalId = ctx.styles.normal?.id ?? "Normal"
        for i in 0..<(result.count - 1) {
            guard case .paragraph(var a) = result[i], case .paragraph(var b) = result[i + 1] else { continue }
            let sa = a.styleId ?? normalId, sb = b.styleId ?? normalId
            guard sa == sb, let style = ctx.stylesById[sa] else { continue }
            if a.contextualSpacing && a.spaceAfter == 0 && style.paragraph.spaceAfter > 0 {
                a.spaceAfter = style.paragraph.spaceAfter
                result[i] = .paragraph(a)
            }
            if b.contextualSpacing && b.spaceBefore == 0 && style.paragraph.spaceBefore > 0 {
                b.spaceBefore = style.paragraph.spaceBefore
                result[i + 1] = .paragraph(b)
            }
        }
        return result
    }

    /// The empty last paragraph: the file's own (`trailing`, with its style, mark formatting and
    /// spacing — e.g. a 1 pt paragraph after a full-page table), else a Normal one.
    static func emptyParagraph(ctx: Context, like: DocParagraph?, trailing: DocParagraph? = nil) -> DocParagraph {
        if var t = trailing {
            t.runs = []
            t.list = nil   // its numbering definition may not be written (no other paragraph uses it)
            t.sectionBreak = nil
            t.section = nil
            t.pageBreakBefore = false
            t.bookmarks = t.bookmarks.filter { ctx.bookmarks.insert($0).inserted }
            return t
        }
        var p = ctx.normalParagraph
        p.runs = []
        p.styleId = nil
        p.list = nil
        p.sectionBreak = nil
        p.section = nil
        p.borders = nil
        p.bookmarks = []
        p.pageBreakBefore = false
        p.isRTL = like?.isRTL ?? (TextDefaults.defaultWritingDirection == .rightToLeft)
        return p
    }

    /// Kept for callers of the previous API.
    static func emptyParagraph() -> DocParagraph {
        emptyParagraph(ctx: Context(contentWidth: 400, styles: []), like: nil)
    }

    // MARK: - Paragraphs and runs

    static func makeParagraph(_ text: NSAttributedString, range: NSRange, style ps: NSParagraphStyle?, ctx: Context,
                              allowsPageBreaks: Bool = true) -> DocParagraph {
        let ns = text.string as NSString
        let plain = range.length > 0 ? ns.substring(with: range) : ""
        let at = min(range.location, max(0, text.length - 1))
        var attrs = text.length > 0 ? text.attributes(at: at, effectiveRange: nil) : [:]
        if let ps { attrs[.paragraphStyle] = ps }
        var p = AttributeMapping.paragraph(from: attrs, plainText: plain, contentWidth: ctx.contentWidth)
        // Style ids of old Ktav files ("Code"), unless the document has a style with that id.
        if let id = p.styleId, ctx.stylesById[id] == nil, let mapped = WordStyles.legacyIds[id] { p.styleId = mapped }
        if p.styleId == nil, let ps, ps.headerLevel > 0 {
            p.styleId = ctx.styles.heading(ps.headerLevel)?.id ?? "Heading\(ps.headerLevel)"
        }
        if let list = attrs[.ktavList] as? KtavListAttribute {
            p.list = DocListRef(listId: ctx.lists.id(for: list), level: list.level)
        }
        // Borders: as in the file (extras); a box whose extras were replaced keeps its own.
        if p.borders == nil, let box = ps?.textBlocks.last(where: { $0 is KtavParagraphBlock }) as? KtavParagraphBlock {
            p.borders = box.docBorders
        }
        if !allowsPageBreaks {
            p.sectionBreak = nil
            p.section = nil
            p.pageBreakBefore = false
        }
        // Each bookmark once (paragraphs split in the editor share their extras).
        if !p.bookmarks.isEmpty { p.bookmarks = p.bookmarks.filter { ctx.bookmarks.insert($0).inserted } }
        // The paragraph mark's formatting (sets the height of empty paragraphs).
        let breakIndex = NSMaxRange(range)
        if breakIndex < text.length, isParagraphBreak(ns.character(at: breakIndex)) {
            var mark = AttributeMapping.run(from: text.attributes(at: breakIndex, effectiveRange: nil))
            mark.content = .text("")
            mark.link = nil
            mark.anchor = nil
            mark.complexField = nil
            if range.length == 0 || p.markRun != nil { p.markRun = mark }
        }

        guard range.length > 0 else { return p }
        text.enumerateAttributes(in: range, options: []) { attrs, r, _ in
            if let attachment = attrs[.attachment] as? NSTextAttachment {
                if case let (shown, original)? = imageAndSource(from: attachment, maxWidth: ctx.contentWidth) {
                    var img = shown   // a copy: the cached value stays as it is
                    if let info = KtavImageInfo.info(attrs[.ktavImageInfo], for: attachment) {
                        img.altText = info.altText.flatMap { $0.isEmpty ? nil : $0 }
                        img.anchor = info.anchor
                        img.rotation = info.rotation
                        img.flipHorizontal = info.flipHorizontal
                        img.flipVertical = info.flipVertical
                        // The crop applies to the file's bytes; a re-encoded picture is already cropped.
                        img.crop = original ? info.crop : nil
                    }
                    var run = AttributeMapping.run(from: attrs)
                    run.content = .image(img)
                    run.link = nil
                    // Copies of a picture next to each other share one attribute run.
                    for _ in 0..<r.length { p.runs.append(run) }
                }
                return
            }
            if let note = attrs[.ktavNote] as? KtavNoteAttribute {
                appendNotes(text, range: r, first: note, attrs: attrs, ctx: ctx, to: &p)
                return
            }
            var run = AttributeMapping.run(from: attrs)
            var s = ns.substring(with: r)
            if !allowsPageBreaks && s.utf16.contains(0x0C) {
                s = s.replacingOccurrences(of: "\u{000C}", with: "")
                if s.isEmpty { return }
            }
            if let field = attrs[.ktavField] as? String {
                let (kind, format) = HeaderFooterFields.decode(field)
                let result = s.replacingOccurrences(of: "\u{000C}", with: "")
                run.content = .field(DocField(kind: kind, result: result.isEmpty ? "1" : result, format: format))
                p.runs.append(run)
                return
            }
            run.content = .text(s)
            // Text inside and outside a Word field (or in two neighbouring fields) stays apart.
            if let last = p.runs.last, case .text(let prev) = last.content, last.sameFormatting(as: run),
               last.complexField == run.complexField {
                p.runs[p.runs.count - 1].content = .text(prev + s)
            } else {
                p.runs.append(run)
            }
        }
        return p
    }

    /// Footnote/endnote marks: one note per distinct note object in the range (adjacent equal
    /// notes would otherwise merge).
    private static func appendNotes(_ text: NSAttributedString, range: NSRange, first: KtavNoteAttribute,
                                    attrs: [NSAttributedString.Key: Any], ctx: Context, to p: inout DocParagraph) {
        var current: KtavNoteAttribute?
        for i in range.location..<NSMaxRange(range) {
            guard let note = text.attribute(.ktavNote, at: i, effectiveRange: nil) as? KtavNoteAttribute else { continue }
            if let c = current, c === note { continue }
            current = note
            var run = AttributeMapping.run(from: attrs)
            run.content = .note(DocNote(kind: note.kind, blocks: blocks(from: note.content, ctx: ctx, isBody: false)))
            p.runs.append(run)
        }
    }

    // MARK: - Images

    /// Formats NSImage can't draw (or that Word needs as they are): their bytes are saved unchanged.
    static func keepsOriginalBytes(extension ext: String) -> Bool {
        ["emf", "wmf", "emz", "wmz", "svg", "bin"].contains(ext.lowercased())
    }

    /// Encoded images are cached per attachment: autosave runs often and re-encoding is slow.
    private static let imageCache = NSMapTable<NSTextAttachment, CachedImage>.weakToStrongObjects()

    private final class CachedImage: NSObject {
        let image: DocImage
        /// `image.data` are the attachment's own bytes (not re-encoded from what is shown).
        let original: Bool
        init(_ image: DocImage, original: Bool) { self.image = image; self.original = original }
    }

    static func image(from attachment: NSTextAttachment, maxWidth: Double) -> DocImage? {
        imageAndSource(from: attachment, maxWidth: maxWidth)?.image
    }

    /// The picture to save, and whether its bytes are the attachment's own (so a Word crop still
    /// applies to them) rather than re-encoded from the shown (already cropped) image.
    static func imageAndSource(from attachment: NSTextAttachment, maxWidth: Double) -> (image: DocImage, original: Bool)? {
        var data = attachment.fileWrapper?.regularFileContents
        let cellImage = (attachment.attachmentCell as? NSTextAttachmentCell)?.image
        var size = attachment.attachmentCell?.cellSize() ?? .zero
        if size.width < 1 || size.height < 1 { size = attachment.bounds.size }
        if size.width < 1 || size.height < 1 { size = (cellImage ?? attachment.image)?.size ?? .zero }
        if (size.width < 1 || size.height < 1), let d = data { size = NSImage(data: d)?.size ?? .zero }
        guard size.width >= 1, size.height >= 1 else { return nil }
        var w = Double(size.width), h = Double(size.height)
        if let file = AttachmentSizing.fileSize(of: attachment) {
            // A Word picture shown smaller only to fit the page: saved at its size in the file.
            w = Double(file.width)
            h = Double(file.height)
        } else if w > maxWidth {
            h = h * maxWidth / w; w = maxWidth
        }

        if let cached = imageCache.object(forKey: attachment),
           cached.image.widthPoints == w, cached.image.heightPoints == h {
            return (cached.image, cached.original)
        }
        let filenameExt = ((attachment.fileWrapper?.preferredFilename ?? attachment.fileWrapper?.filename ?? "") as NSString)
            .pathExtension.lowercased()
        let ext: String
        var original = true
        if let d = data, let kind = sniff(d) {
            ext = kind                       // PNG / JPEG / GIF go into the file unchanged
        } else if let d = data, !d.isEmpty, keepsOriginalBytes(extension: filenameExt) || NSImage(data: d) == nil {
            ext = filenameExt.isEmpty ? "bin" : filenameExt   // EMF / WMF … shown as a placeholder
        } else if let encoded = encodeForWord(image: cellImage ?? attachment.image, sourceData: data,
                                              displaySize: NSSize(width: w, height: h)) {
            data = encoded.data              // HEIC, TIFF, PDF, BMP, WebP… are converted
            ext = encoded.ext
            original = false
        } else {
            return nil
        }
        guard let bytes = data else { return nil }
        let result = DocImage(data: bytes, fileExtension: ext, widthPoints: w, heightPoints: h)
        imageCache.setObject(CachedImage(result, original: original), forKey: attachment)
        return (result, original)
    }

    /// Renders an image at up to twice its display size (enough for print), as JPEG when it
    /// has no transparency and PNG otherwise.
    static func encodeForWord(image: NSImage?, sourceData: Data?, displaySize: NSSize) -> (data: Data, ext: String)? {
        guard let source = image ?? sourceData.flatMap({ NSImage(data: $0) }) else { return nil }
        let sourceRep = sourceData.flatMap { NSBitmapImageRep(data: $0) }
        var pixelsWide = Int(ceil(displaySize.width * 2)), pixelsHigh = Int(ceil(displaySize.height * 2))
        if let rep = sourceRep, rep.pixelsWide > 0, rep.pixelsWide < pixelsWide {
            pixelsWide = rep.pixelsWide
            pixelsHigh = max(1, Int((Double(rep.pixelsWide) * Double(displaySize.height) / Double(displaySize.width)).rounded()))
        }
        guard pixelsWide > 0, pixelsHigh > 0, pixelsWide < 20_000, pixelsHigh < 20_000,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = displaySize
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        source.draw(in: NSRect(origin: .zero, size: displaySize), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let opaque = sourceRep.map { !$0.hasAlpha } ?? false
        if opaque, let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
            return (jpeg, "jpeg")
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return (png, "png")
    }

    static func sniff(_ d: Data) -> String? {
        let b = [UInt8](d.prefix(4))
        guard b.count >= 3 else { return nil }
        if b.count >= 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return "png" }
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return "jpeg" }
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 { return "gif" }
        return nil
    }
}

// MARK: - Round-trip self-check

/// Checks that the Word properties the editor only carries (or shows) come back unchanged from
/// `DocxImport` → `DocModelBuilder`, without going through a file. Needs AppKit (fonts), so it
/// runs in the app (e.g. from a debugger: `po DocumentRoundTripCheck.run()`), not in the KtavCore
/// tests. Returns the mismatches (empty = all good).
enum DocumentRoundTripCheck {

    static func run() -> [String] {
        var model = DocModel()
        model.styles = WordStyles.builtIn(bodyFont: "Helvetica", bodySize: 12)
        var level = DocListLevel()
        level.indent = 36
        level.hanging = 18
        model.lists = [DocList(id: 7, levels: [level])]

        var line = DocBorder(style: "double", width: 1.5, colorHex: "FF0000", space: 4)
        var borders = DocBorders()
        borders.top = line
        borders.bottom = line
        var a = DocParagraph(runs: [])
        a.borders = borders
        a.bookmarks = ["_Toc1"]
        a.sectionBreak = .nextPage
        a.section = DocSection(pageNumberStart: 3, pageNumberFormat: .lowerRoman)
        a.tabStops = [DocTabStop(position: 480, kind: .end, leader: .dot)]   // past the margin: pulled in
        a.startIndent = -18
        var hidden = DocRun("hidden ")
        hidden.hidden = true
        var cs = DocRun("שלום ")
        cs.csFontFamily = "Arial"
        cs.csFontSize = 14
        cs.shadingHex = "D9D9D9"
        var italic = DocRun("italic")
        italic.italic = true
        a.runs = [hidden, cs, italic]

        var ref = DocRun(" Figure 1")
        ref.complexField = DocComplexField(id: 4, instruction: " REF _Ref1 \\h ")
        var b = DocParagraph(runs: [DocRun("item"), ref, DocRun(" after")])
        b.list = DocListRef(listId: 7, level: 0)
        b.startIndent = 36
        b.firstLineIndent = -36

        var table = DocTable(numberOfColumns: 2, cells: (0..<4).map { DocTableCell(row: $0 / 2, column: $0 % 2,
                                                                                paragraphs: [DocParagraph(runs: [DocRun("x")])]) })
        line = DocBorder(style: "dotted", width: 0.75, colorHex: nil)
        var tableBorders = DocBorders()
        tableBorders.insideH = line
        table.borders = tableBorders
        table.rowHeights = [DocRowHeight(value: 20, exact: true), nil]
        table.positionXML = "<w:tblpPr w:leftFromText=\"180\" w:tblpY=\"1\"/>"
        table.cantSplitRows = [1]
        var own = DocBorders()
        own.start = DocBorder(style: "single", width: 2, colorHex: "0000FF")
        table.cells[3].borders = own

        var c = DocParagraph(runs: [DocRun(field: DocField(kind: .page, result: "1", format: .upperRoman))])
        c.spaceAfter = 0
        var trailing = DocParagraph()
        trailing.spaceAfter = 0
        var mark = DocRun("")
        mark.fontSize = 1
        trailing.markRun = mark
        model.blocks = [.paragraph(a), .paragraph(b), .table(table), .paragraph(c), .paragraph(trailing)]

        let imported = DocxImport.text(blocks: model.blocks, model: model, contentWidth: 468, headerFooter: false)
        let ctx = DocModelBuilder.Context(contentWidth: 468, styles: model.styles)
        let saved = DocModelBuilder.blocks(from: imported.text, ctx: ctx, isBody: true, trailing: imported.trailingParagraph)

        var problems: [String] = []
        func expect(_ ok: Bool, _ what: String) { if !ok { problems.append(what) } }
        let paragraphs = saved.compactMap { block -> DocParagraph? in if case .paragraph(let p) = block { return p }; return nil }
        let tables = saved.compactMap { block -> DocTable? in if case .table(let t) = block { return t }; return nil }
        guard paragraphs.count >= 4, let t = tables.first else { return ["structure: \(saved.count) blocks"] }
        let sa = paragraphs[0]
        expect(sa.borders == borders, "paragraph borders")
        expect(sa.bookmarks == ["_Toc1"], "bookmarks")
        expect(sa.section?.pageNumberStart == 3 && sa.section?.pageNumberFormat == .lowerRoman, "section")
        expect(sa.tabStops.first?.leader == .dot && sa.tabStops.first?.position == 480, "tab leader / position")
        expect(sa.startIndent == -18, "negative indent")
        expect(sa.runs.first?.hidden == true, "hidden text")
        expect(sa.runs.contains { $0.csFontFamily == "Arial" && $0.csFontSize == 14 }, "complex-script font")
        expect(sa.runs.contains { $0.shadingHex == "D9D9D9" && $0.highlightHex == nil }, "run shading")
        expect(sa.runs.last?.italic == true, "italic")
        expect(paragraphs[1].list != nil && paragraphs[1].firstLineIndent == -36, "list paragraph's own hanging indent")
        expect(t.borders == tableBorders, "table borders")
        expect(t.cells.first { $0.row == 1 && $0.column == 1 }?.borders?.start?.width == 2, "cell borders")
        expect(t.rowHeights.first.flatMap { $0 } == DocRowHeight(value: 20, exact: true), "row height")
        expect(t.positionXML == table.positionXML && t.cantSplitRows == [1], "floating table position / cantSplit rows")
        let fieldRuns = paragraphs[1].runs.map { $0.complexField }
        expect(fieldRuns == [nil, ref.complexField, nil], "Word field (REF) kept apart from the text around it")
        let field = paragraphs.compactMap { p -> DocField? in
            for r in p.runs { if case .field(let f) = r.content { return f } }
            return nil
        }.first
        expect(field?.format == .upperRoman, "field format")
        expect(paragraphs.last?.markRun?.fontSize == 1, "empty last paragraph")
        problems += sectionPropagationProblems()
        return problems
    }

    /// `DocModelBuilder.propagateFinalSection`: a section linked to the final one at import gets the
    /// edited header and page setup; a section that was different keeps its own.
    static func sectionPropagationProblems() -> [String] {
        func header(_ s: String) -> DocHeaderFooterSet { DocHeaderFooterSet(primary: [.paragraph(DocParagraph(runs: [DocRun(s)]))]) }
        let page = PageGeometry(paper: .a4)
        let landscape = PageGeometry(paper: .a4, orientation: .landscape)
        let linked = DocSection(page: page, headers: header("old"))
        let cover = DocSection(page: landscape, headers: header("cover"), differentFirstPage: true)
        var model = DocModel()
        var edited = page
        edited.margins.left = 30
        model.page = edited
        model.headers = header("new")
        model.differentFirstPage = false
        for s in [cover, linked] {
            var p = DocParagraph(runs: [DocRun("x")])
            p.sectionBreak = .nextPage
            p.section = s
            model.blocks.append(.paragraph(p))
        }
        let imported = DocModelBuilder.FinalSection(
            headers: header("old"), footers: DocHeaderFooterSet(), page: page, shownPage: page,
            headerDistance: 36, footerDistance: 36, shownHeaderDistance: 36, shownFooterDistance: 36,
            differentFirstPage: false, pageNumberFormat: nil)
        DocModelBuilder.propagateFinalSection(imported, geometry: edited, into: &model)
        let sections = model.blocks.compactMap { b -> DocSection? in if case .paragraph(let p) = b { return p.section }; return nil }
        guard sections.count == 2 else { return ["section propagation: structure"] }
        var problems: [String] = []
        if sections[0] != cover { problems.append("section propagation: a different section changed") }
        if sections[1].headers != header("new") || sections[1].page != edited {
            problems.append("section propagation: a linked section kept the old header/page setup")
        }
        return problems
    }
}

// MARK: - List markers as text (formats that can't hold Ktav lists)

enum ListMarkerText {

    /// A copy of `text` where every list paragraph starts with its marker as real text
    /// ("\t1.\t", or "1. " for plain text), with tab stops that keep the hanging layout. Used
    /// before exporting RTF, RTFD, ODT, DOC, HTML and plain text, which can't hold `.ktavList`.
    static func materialized(_ text: NSAttributedString, plainText: Bool) -> NSAttributedString {
        let length = text.length
        guard length > 0 else { return text }
        var hasList = false
        text.enumerateAttribute(.ktavList, in: NSRange(location: 0, length: length), options: []) { v, _, stop in
            if v != nil { hasList = true; stop.pointee = true }
        }
        guard hasList else { return text }

        struct Insert { var location: Int; var length: Int; var marker: String; var list: KtavListAttribute }
        var inserts: [Insert] = []
        var state = ListNumbering.State()
        let ns = text.string as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
            guard enclosing.length > 0,
                  let list = text.attribute(.ktavList, at: enclosing.location, effectiveRange: nil) as? KtavListAttribute else { return }
            let marker = state.next(ListNumbering.Item(list: list.list, level: list.level))
            inserts.append(Insert(location: enclosing.location, length: enclosing.length, marker: marker, list: list))
        }
        guard !inserts.isEmpty else { return text }

        let m = NSMutableAttributedString(attributedString: text)
        m.beginEditing()
        for ins in inserts.reversed() {
            guard ins.location < m.length else { continue }
            var attrs = m.attributes(at: ins.location, effectiveRange: nil)
            attrs.removeValue(forKey: .attachment)
            attrs.removeValue(forKey: .link)
            attrs.removeValue(forKey: .ktavField)
            attrs.removeValue(forKey: .ktavNote)
            let ps = (attrs[.paragraphStyle] as? NSParagraphStyle) ?? TextDefaults.paragraphStyle()
            let start = ps.headIndent
            let markerStart = max(0, start - CGFloat(ins.list.levelDefinition.hanging))
            let string: String
            if plainText {
                string = ins.marker + " "
            } else {
                string = markerStart > 0.5 ? "\t" + ins.marker + "\t" : ins.marker + "\t"
            }
            m.insert(NSAttributedString(string: string, attributes: attrs), at: ins.location)
            guard !plainText, let mps = ps.mutableCopy() as? NSMutableParagraphStyle else { continue }
            mps.firstLineHeadIndent = 0
            var tabs: [NSTextTab] = []
            if markerStart > 0.5 { tabs.append(NSTextTab(textAlignment: .natural, location: markerStart, options: [:])) }
            tabs.append(NSTextTab(textAlignment: .natural, location: max(start, markerStart + 1), options: [:]))
            tabs.append(contentsOf: ps.tabStops.filter { $0.location > start + 0.5 })
            mps.tabStops = tabs
            let range = NSRange(location: ins.location, length: min(m.length - ins.location, ins.length + (string as NSString).length))
            m.addAttribute(.paragraphStyle, value: mps.copy(), range: range)
        }
        m.endEditing()
        return m
    }
}
