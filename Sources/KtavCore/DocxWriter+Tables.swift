import Foundation

// MARK: - Tables

extension DocxWriter {

    enum Slot { case empty, origin(Int), verticalContinuation(Int), horizontallyCovered }

    /// Column widths in twips: the table's `columnWidths`, or equal widths across `contentWidth`.
    static func gridWidths(_ t: DocTable, columns cols: Int, contentWidth: Double) -> (widths: [Int], known: Bool) {
        let total = twWidth(contentWidth)
        let given = t.columnWidths.prefix(cols).map { twWidth($0) }
        guard !given.isEmpty, given.contains(where: { $0 > 0 }) else {
            return (Array(repeating: max(200, total / cols), count: cols), false)
        }
        var widths = given.map { max(20, $0) }
        if widths.count < cols {
            // Spread the rest of the text column over the columns without a width.
            let missing = cols - widths.count
            let remaining = total - widths.reduce(0, +)
            let average = widths.reduce(0, +) / widths.count
            let each = remaining >= 200 * missing ? remaining / missing : max(200, average)
            widths += Array(repeating: each, count: missing)
        }
        return (widths, true)
    }

    func tableXML(_ t: DocTable, _ ctx: Context, contentWidth: Double) -> String {
        let cols = max(1, t.numberOfColumns, t.cells.map { $0.column + max(1, $0.columnSpan) }.max() ?? 0)
        let rows = max(1, t.numberOfRows)
        var grid = Array(repeating: Array(repeating: Slot.empty, count: cols), count: rows)
        for (idx, c) in t.cells.enumerated() {
            guard c.row >= 0, c.column >= 0, c.row < rows, c.column < cols else { continue }
            for r in c.row..<min(rows, c.row + max(1, c.rowSpan)) {
                for col in c.column..<min(cols, c.column + max(1, c.columnSpan)) {
                    if r == c.row && col == c.column { grid[r][col] = .origin(idx) }
                    else if col == c.column { grid[r][col] = .verticalContinuation(idx) }
                    else { grid[r][col] = .horizontallyCovered }
                }
            }
        }
        let (widths, knownWidths) = Self.gridWidths(t, columns: cols, contentWidth: contentWidth)
        func spanWidth(_ col: Int, _ span: Int) -> Int { widths[col..<min(cols, col + span)].reduce(0, +) }

        // tblPr in CT_TblPrBase order.
        var x = "<w:tbl><w:tblPr>"
        let styleId = ctx.styles.tableStyleId(t.styleId) ?? (t.bordered ? ctx.styles.id(.tableGrid) : nil)
        if let styleId { x += "<w:tblStyle w:val=\"\(Self.esc(styleId))\"/>" }
        if let position = t.positionXML { x += Self.rawElement("tblpPr", in: position) }
        if t.isRTL { x += "<w:bidiVisual/>" }
        if knownWidths {
            x += "<w:tblW w:w=\"\(min(31680, widths.reduce(0, +)))\" w:type=\"dxa\"/>"
        } else {
            x += "<w:tblW w:w=\"5000\" w:type=\"pct\"/>"
        }
        switch t.alignment {
        case .natural, .justify: break
        case .start: x += "<w:jc w:val=\"left\"/>"
        case .center: x += "<w:jc w:val=\"center\"/>"
        case .end: x += "<w:jc w:val=\"right\"/>"
        }
        if Self.tw(t.indent) != 0 { x += "<w:tblInd w:w=\"\(Self.tw(t.indent))\" w:type=\"dxa\"/>" }
        // Borders: the table's own sides (w:val="nil" for missing ones), or a uniform grid for a
        // table made in Ktav; none at all when the table is not bordered, or when its only
        // borders are those of some cells (no table borders in the file: a grid would appear on
        // the other cells).
        let cellBorders = t.bordered && t.cells.contains { $0.borders != nil }
        var borders = DocBorders()
        if t.bordered {
            if let b = t.borders, !b.isEmpty || cellBorders {
                borders = b
            } else if !cellBorders {
                let line = DocBorder(style: "single", width: t.borderWidth > 0 && t.borderWidth.isFinite ? t.borderWidth : 0.5,
                                     colorHex: t.borderColorHex)
                borders.top = line; borders.start = line; borders.bottom = line; borders.end = line
                borders.insideH = line; borders.insideV = line
            }
        }
        x += "<w:tblBorders>" + Self.borderElement("top", borders.top) + Self.borderElement("left", borders.start)
        x += Self.borderElement("bottom", borders.bottom) + Self.borderElement("right", borders.end)
        x += Self.borderElement("insideH", borders.insideH) + Self.borderElement("insideV", borders.insideV) + "</w:tblBorders>"
        x += "<w:tblLayout w:type=\"fixed\"/>"
        let padding = Self.twWidth(t.cellPadding)
        x += "<w:tblCellMar><w:left w:w=\"\(padding)\" w:type=\"dxa\"/><w:right w:w=\"\(padding)\" w:type=\"dxa\"/></w:tblCellMar>"
        x += "</w:tblPr><w:tblGrid>"
        for w in widths { x += "<w:gridCol w:w=\"\(w)\"/>" }
        x += "</w:tblGrid>"

        func cellProperties(_ c: DocTableCell?, col: Int, span: Int, merge: String?) -> String {
            let width = c?.widthPoints.map { Self.twWidth($0) } ?? spanWidth(col, span)
            var p = "<w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/>"
            if span > 1 { p += "<w:gridSpan w:val=\"\(span)\"/>" }
            if let merge { p += merge }
            if cellBorders, let b = c?.borders {
                p += "<w:tcBorders>" + Self.borderElement("top", b.top) + Self.borderElement("left", b.start)
                p += Self.borderElement("bottom", b.bottom) + Self.borderElement("right", b.end) + "</w:tcBorders>"
            }
            if let bg = Self.hex(c?.backgroundHex) { p += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(bg)\"/>" }
            switch c?.verticalAlignment ?? .top {
            case .top: break
            case .center: p += "<w:vAlign w:val=\"center\"/>"
            case .bottom: p += "<w:vAlign w:val=\"bottom\"/>"
            }
            return p + "</w:tcPr>"
        }

        for r in 0..<rows {
            x += "<w:tr>"
            // Grid columns before the first cell and after the last one (w:gridBefore/After).
            func isEmpty(_ col: Int) -> Bool { if case .empty = grid[r][col] { return true } else { return false } }
            var lead = 0, trail = 0
            while lead < cols && isEmpty(lead) { lead += 1 }
            if lead == cols { lead = 0 } else { while trail < cols - lead && isEmpty(cols - 1 - trail) { trail += 1 } }
            var trPr = ""
            if lead > 0 { trPr += "<w:gridBefore w:val=\"\(lead)\"/>" }
            if trail > 0 { trPr += "<w:gridAfter w:val=\"\(trail)\"/>" }
            if lead > 0 { trPr += "<w:wBefore w:w=\"\(spanWidth(0, lead))\" w:type=\"dxa\"/>" }
            if trail > 0 { trPr += "<w:wAfter w:w=\"\(spanWidth(cols - trail, trail))\" w:type=\"dxa\"/>" }
            if t.cantSplitRows.contains(r) { trPr += "<w:cantSplit/>" }
            if r < t.rowHeights.count, let h = t.rowHeights[r], h.value > 0, h.value.isFinite {
                trPr += "<w:trHeight w:val=\"\(Self.clampedInt(h.value * 20, 1, 31680))\" w:hRule=\"\(h.exact ? "exact" : "atLeast")\"/>"
            }
            if r < t.headerRowCount { trPr += "<w:tblHeader/>" }
            if !trPr.isEmpty { x += "<w:trPr>\(trPr)</w:trPr>" }
            for col in lead..<(cols - trail) {
                switch grid[r][col] {
                case .horizontallyCovered:
                    continue
                case .empty:
                    x += "<w:tc>\(cellProperties(nil, col: col, span: 1, merge: nil))<w:p/></w:tc>"
                case .origin(let idx):
                    let c = t.cells[idx]
                    let span = min(cols - col, max(1, c.columnSpan))
                    let merge = c.rowSpan > 1 && rows > 1 ? "<w:vMerge w:val=\"restart\"/>" : nil
                    x += "<w:tc>\(cellProperties(c, col: col, span: span, merge: merge))"
                    x += cellContentXML(c, ctx, padding: padding, width: c.widthPoints.map { Self.twWidth($0) } ?? spanWidth(col, span))
                    x += "</w:tc>"
                case .verticalContinuation(let idx):
                    let c = t.cells[idx]
                    let span = min(cols - col, max(1, c.columnSpan))
                    x += "<w:tc>\(cellProperties(c, col: col, span: span, merge: "<w:vMerge/>"))<w:p/></w:tc>"
                }
            }
            x += "</w:tr>"
        }
        return x + "</w:tbl>"
    }

    /// The cell's paragraphs, then its nested tables; always ends with a paragraph.
    func cellContentXML(_ c: DocTableCell, _ ctx: Context, padding: Int, width: Int) -> String {
        var x = ""
        let blocks = c.paragraphs.map { DocBlock.paragraph($0) } + c.nestedBlocks
        let nextFields = Self.nextFieldIds(blocks)
        var openField: DocComplexField?
        func paragraph(_ p: DocParagraph, _ k: Int) -> String {
            var o = BlockOptions()
            o.continuingFieldId = nextFields[k]
            return paragraphXML(p, ctx, o, openField: &openField)
        }
        for (k, p) in c.paragraphs.enumerated() { x += paragraph(p, k) }
        if c.nestedBlocks.isEmpty { return x.isEmpty ? "<w:p/>" : x }
        let inner = max(72, Double(width - 2 * padding) / 20)
        var endsWithParagraph = !x.isEmpty
        for (n, block) in c.nestedBlocks.enumerated() {
            switch block {
            case .paragraph(let p):
                x += paragraph(p, c.paragraphs.count + n)
                endsWithParagraph = true
            case .table(let t):
                x += tableXML(t, ctx, contentWidth: inner)
                endsWithParagraph = false
            }
        }
        if !endsWithParagraph { x += "<w:p/>" }
        return x
    }
}
