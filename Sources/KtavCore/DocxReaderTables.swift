import Foundation

extension DocxReadSession {

    private struct TableLook {
        var firstRow = true, lastRow = false, firstColumn = true, lastColumn = false
        var horizontalBands = true, verticalBands = false
    }

    private struct PendingCell {
        var node: XNode
        var span: Int
        var vMerge: String?     // "restart", "continue" or nil
        var hMerge: String?
    }

    private struct PendingRow {
        var cells: [PendingCell] = []
        var gridBefore = 0
        var gridAfter = 0
        var isHeader = false
        var cantSplit = false
        var height: DocRowHeight?
    }

    func readTable(_ tbl: XNode, story: Story, depth: Int) -> DocTable? {
        guard depth < Self.maxDepth else { return nil }
        let tblPrNode = tbl.child(.w, "tblPr")
        let direct = parser.tblPr(tblPrNode)
        let style = styles.tableStyle(direct.styleId)
        var props = style.tblPr
        props.apply(direct)

        var look = TableLook()
        if let n = tblPrNode?.child(.w, "tblLook") {
            if let v = n.val, let bits = Int(v, radix: 16) {
                look.firstRow = bits & 0x20 != 0
                look.lastRow = bits & 0x40 != 0
                look.firstColumn = bits & 0x80 != 0
                look.lastColumn = bits & 0x100 != 0
                look.horizontalBands = bits & 0x200 == 0
                look.verticalBands = bits & 0x400 == 0
            }
            if let a = n.w("firstRow") { look.firstRow = XVal.onOff(a) }
            if let a = n.w("lastRow") { look.lastRow = XVal.onOff(a) }
            if let a = n.w("firstColumn") { look.firstColumn = XVal.onOff(a) }
            if let a = n.w("lastColumn") { look.lastColumn = XVal.onOff(a) }
            if let a = n.w("noHBand") { look.horizontalBands = !XVal.onOff(a) }
            if let a = n.w("noVBand") { look.verticalBands = !XVal.onOff(a) }
        }

        let grid = tbl.child(.w, "tblGrid")?.children(.w, "gridCol").map { max(0, XVal.twips($0.w("w")) ?? 0) } ?? []

        // Pass 1: rows, cells and spans.
        var rows: [PendingRow] = []
        // Bookmarks around the rows go to the first cell's paragraph.
        for c in tbl.children where c.is(.w, "bookmarkStart") { addPendingBookmark(c) }
        for tr in Self.collect(tbl, element: "tr", depth: 0) {
            for c in tr.children where c.is(.w, "bookmarkStart") { addPendingBookmark(c) }
            let trPr = tr.child(.w, "trPr")
            if trPr?.child(.w, "del") != nil { continue }   // tracked row deletion
            var row = PendingRow()
            row.gridBefore = max(0, min(63, XVal.int(trPr?.child(.w, "gridBefore")?.val) ?? 0))
            row.gridAfter = max(0, min(63, XVal.int(trPr?.child(.w, "gridAfter")?.val) ?? 0))
            row.isHeader = XVal.bool(trPr?.child(.w, "tblHeader")) ?? false
            row.cantSplit = XVal.bool(trPr?.child(.w, "cantSplit")) ?? false
            if let h = trPr?.child(.w, "trHeight"), let v = XVal.twips(h.val), v > 0 {
                switch (h.w("hRule") ?? "atLeast").lowercased() {
                case "auto": break
                case "exact": row.height = DocRowHeight(value: min(v, 1584), exact: true)
                default: row.height = DocRowHeight(value: min(v, 1584), exact: false)
                }
            }
            for tc in Self.collect(tr, element: "tc", depth: 0) {
                let tcPr = tc.child(.w, "tcPr")
                let span = max(1, min(63, XVal.int(tcPr?.child(.w, "gridSpan")?.val) ?? 1))
                var vMerge: String?
                if let v = tcPr?.child(.w, "vMerge") { vMerge = v.val ?? "continue" }
                var hMerge: String?
                if let h = tcPr?.child(.w, "hMerge") { hMerge = h.val ?? "continue" }
                row.cells.append(PendingCell(node: tc, span: span, vMerge: vMerge, hMerge: hMerge))
            }
            guard !row.cells.isEmpty else { continue }
            rows.append(row)
            if rows.count > 50_000 { break }
        }
        guard !rows.isEmpty else { return nil }
        let widest = rows.map { r in r.gridBefore + r.cells.reduce(0) { $0 + $1.span } + r.gridAfter }.max() ?? 0
        let columnCount = max(1, grid.count, widest)
        let rowCount = rows.count

        // Pass 2: cells.
        var cells: [DocTableCell] = []
        var open: [Int: Int] = [:]          // grid column → index of the cell a vMerge continues
        var anyCellBorder: DocxBorder?
        /// Cell index → its `w:tcBorders` sides (a vertical merge's last cell supplies the bottom).
        var cellBorders: [Int: [String: DocxBorder]] = [:]
        var headerRows = 0
        var countingHeader = true
        for (r, row) in rows.enumerated() {
            if countingHeader && row.isHeader { headerRows += 1 } else { countingHeader = false }
            var nextOpen: [Int: Int] = [:]
            var col = row.gridBefore
            var previousInRow: Int?
            for pc in row.cells {
                let tcPr = pc.node.child(.w, "tcPr")
                // The table style's conditional borders (header row, total row, bands …), then the
                // cell's own `w:tcBorders`.
                var ownBorders = conditionalBorders(style: style, row: r, column: col, span: pc.span,
                                                    rowCount: rowCount, columnCount: columnCount, look: look)
                if let own = tcPr?.child(.w, "tcBorders").map({ parser.borders($0) }) {
                    for (k, v) in own { ownBorders[k] = v }
                }
                if !ownBorders.isEmpty, anyCellBorder == nil {
                    anyCellBorder = ownBorders.values.first { $0.visible }
                }
                // Vertical merge continuation: extend the cell above.
                if let v = pc.vMerge, v != "restart", let idx = open[col], idx < cells.count {
                    cells[idx].rowSpan = max(cells[idx].rowSpan, r - cells[idx].row + 1)
                    if let bottom = ownBorders["bottom"] { cellBorders[idx, default: [:]]["bottom"] = bottom }
                    let extra = readCellBlocks(pc.node, story: story, row: r, column: col, span: pc.span,
                                               rowCount: rowCount, columnCount: columnCount, style: style, look: look, depth: depth)
                    Self.appendContent(extra, to: &cells[idx], merging: true)
                    for k in col..<(col + pc.span) { nextOpen[k] = idx }
                    col += pc.span
                    continue
                }
                // Legacy horizontal merge continuation: widen the previous cell.
                if let h = pc.hMerge, h != "restart", let prev = previousInRow, prev < cells.count {
                    cells[prev].columnSpan += pc.span
                    let extra = readCellBlocks(pc.node, story: story, row: r, column: col, span: pc.span,
                                               rowCount: rowCount, columnCount: columnCount, style: style, look: look, depth: depth)
                    Self.appendContent(extra, to: &cells[prev], merging: true)
                    col += pc.span
                    continue
                }
                var cell = DocTableCell(row: r, column: col, columnSpan: pc.span)
                let blocks = readCellBlocks(pc.node, story: story, row: r, column: col, span: pc.span,
                                            rowCount: rowCount, columnCount: columnCount, style: style, look: look, depth: depth)
                Self.appendContent(blocks, to: &cell)
                if let w = tcPr?.child(.w, "tcW"), (w.w("type") ?? "dxa") == "dxa", let v = XVal.twips(w.w("w")), v > 0 {
                    cell.widthPoints = v
                }
                switch tcPr?.child(.w, "vAlign")?.val ?? "top" {
                case "center", "both": cell.verticalAlignment = .center
                case "bottom": cell.verticalAlignment = .bottom
                default: cell.verticalAlignment = .top
                }
                if let shd = tcPr?.child(.w, "shd") {
                    let s = parser.shading(shd)
                    cell.backgroundHex = s.isEmpty ? nil : s
                } else if let s = conditionalShading(style: style, row: r, column: col, span: pc.span,
                                                     rowCount: rowCount, columnCount: columnCount, look: look), !s.isEmpty {
                    cell.backgroundHex = s
                }
                cells.append(cell)
                let idx = cells.count - 1
                if !ownBorders.isEmpty { cellBorders[idx] = ownBorders }
                if pc.vMerge == "restart" {
                    for k in col..<(col + pc.span) { nextOpen[k] = idx }
                }
                previousInRow = idx
                col += pc.span
            }
            open = nextOpen
        }

        guard !cells.isEmpty else { return nil }
        // A cell's own borders, resolved: a side it does not state shows the table's outer border
        // on the table's edge and the inside border elsewhere.
        for (idx, own) in cellBorders where idx < cells.count {
            let c = cells[idx]
            func edge(_ side: String, outer: Bool, outerKey: String, innerKey: String) -> DocBorder? {
                if let b = own[side] { return b.model }
                return props.borders[outer ? outerKey : innerKey]?.model
            }
            var b = DocBorders()
            b.top = edge("top", outer: c.row == 0, outerKey: "top", innerKey: "insideH")
            b.bottom = edge("bottom", outer: c.row + c.rowSpan >= rowCount, outerKey: "bottom", innerKey: "insideH")
            b.start = edge("start", outer: c.column == 0, outerKey: "start", innerKey: "insideV")
            b.end = edge("end", outer: c.column + c.columnSpan >= columnCount, outerKey: "end", innerKey: "insideV")
            cells[idx].borders = b
        }
        var table = DocTable(numberOfColumns: columnCount, cells: cells, isRTL: props.bidiVisual ?? false)
        table.styleId = direct.styleId
        let order = ["top", "start", "bottom", "end", "insideH", "insideV"]
        let visible = order.compactMap { props.borders[$0] }.first { $0.visible } ?? anyCellBorder
        table.bordered = visible != nil
        if let b = visible {
            table.borderWidth = b.widthPoints
            table.borderColorHex = b.colorHex
        }
        if !props.borders.isEmpty { table.borders = DocxBorder.model(props.borders) }
        if rows.contains(where: { $0.height != nil }) { table.rowHeights = rows.map(\.height) }
        if !grid.isEmpty, grid.contains(where: { $0 > 0 }) {
            var widths = Array(grid.prefix(columnCount))
            let average = widths.reduce(0, +) / Double(max(1, widths.count))
            while widths.count < columnCount { widths.append(average) }
            table.columnWidths = widths
        }
        switch (props.jc ?? "").lowercased() {
        case "center": table.alignment = .center
        case "right", "end": table.alignment = .end
        default: table.alignment = .natural
        }
        table.indent = props.indent ?? 0
        table.cellPadding = props.cellMarginStart ?? 5.4
        table.headerRowCount = headerRows
        table.cantSplitRows = Set(rows.indices.filter { rows[$0].cantSplit })
        table.positionXML = tblPrNode?.child(.w, "tblpPr")?.wordprocessingXML()
        return table
    }

    /// Children named `element`, looking through content controls and custom XML wrappers.
    private static func collect(_ node: XNode, element: String, depth: Int) -> [XNode] {
        guard depth < 16 else { return [] }
        var out: [XNode] = []
        for c in node.children where c.ns == .w {
            if c.name == element {
                out.append(c)
            } else if c.name == "sdt", let content = c.child(.w, "sdtContent") {
                out += collect(content, element: element, depth: depth + 1)
            } else if c.name == "customXml" || c.name == "ins" || c.name == "moveTo" {
                out += collect(c, element: element, depth: depth + 1)
            }
        }
        return out
    }

    /// Paragraphs before the first nested table go to `paragraphs`; from the first nested table
    /// on, everything goes to `nestedBlocks` in document order.
    /// `merging`: content of a merged-away cell (usually one empty paragraph, which is skipped).
    private static func appendContent(_ blocks: [DocBlock], to cell: inout DocTableCell, merging: Bool = false) {
        for b in blocks {
            switch b {
            case .paragraph(let p):
                if merging && p.runs.isEmpty { continue }
                if cell.nestedBlocks.isEmpty {
                    if merging, cell.paragraphs.count == 1, cell.paragraphs[0].runs.isEmpty {
                        cell.paragraphs[0] = p
                    } else {
                        cell.paragraphs.append(p)
                    }
                } else {
                    cell.nestedBlocks.append(b)
                }
            case .table:
                cell.nestedBlocks.append(b)
            }
        }
    }

    private func conditionalKinds(row r: Int, column c: Int, span: Int, rowCount: Int, columnCount: Int, look: TableLook) -> [String] {
        var kinds = ["wholeTable"]
        let firstRow = look.firstRow && r == 0
        let lastRow = look.lastRow && r == rowCount - 1 && rowCount > 1
        let firstCol = look.firstColumn && c == 0
        let lastCol = look.lastColumn && c + span >= columnCount && columnCount > 1
        if look.horizontalBands && !firstRow && !lastRow {
            let index = r - (look.firstRow ? 1 : 0)
            kinds.append(index % 2 == 0 ? "band1Horz" : "band2Horz")
        }
        if look.verticalBands && !firstCol && !lastCol {
            let index = c - (look.firstColumn ? 1 : 0)
            kinds.append(index % 2 == 0 ? "band1Vert" : "band2Vert")
        }
        if firstCol { kinds.append("firstCol") }
        if lastCol { kinds.append("lastCol") }
        if firstRow { kinds.append("firstRow") }
        if lastRow { kinds.append("lastRow") }
        if firstRow && firstCol { kinds.append("nwCell") }
        if firstRow && lastCol { kinds.append("neCell") }
        if lastRow && firstCol { kinds.append("swCell") }
        if lastRow && lastCol { kinds.append("seCell") }
        return kinds
    }

    /// A cell's borders from the table style's conditional formatting, in Word's order of
    /// precedence. A region's `insideH`/`insideV` are the edges between its cells: a row region
    /// (header, total, horizontal band) has inside vertical edges, a column region inside
    /// horizontal ones, the whole table both.
    private func conditionalBorders(style: DocxStyleSheet.TableStyle, row r: Int, column c: Int, span: Int,
                                    rowCount: Int, columnCount: Int, look: TableLook) -> [String: DocxBorder] {
        guard !style.conditionals.isEmpty else { return [:] }
        var out: [String: DocxBorder] = [:]
        let firstRow = r == 0, lastRow = r == rowCount - 1
        let firstCol = c == 0, lastCol = c + span >= columnCount
        for k in conditionalKinds(row: r, column: c, span: span, rowCount: rowCount, columnCount: columnCount, look: look) {
            guard let b = style.conditionals[k]?.borders, !b.isEmpty else { continue }
            let rowRegion = ["firstRow", "lastRow", "band1Horz", "band2Horz"].contains(k)
            let columnRegion = ["firstCol", "lastCol", "band1Vert", "band2Vert"].contains(k)
            let corner = k.hasSuffix("Cell")
            func side(_ name: String, atEdge: Bool, inside: String, insideApplies: Bool) {
                if atEdge || corner || !insideApplies {
                    if let v = b[name] { out[name] = v }
                } else if let v = b[inside] {
                    out[name] = v
                }
            }
            side("top", atEdge: firstRow, inside: "insideH", insideApplies: !rowRegion)
            side("bottom", atEdge: lastRow, inside: "insideH", insideApplies: !rowRegion)
            side("start", atEdge: firstCol, inside: "insideV", insideApplies: !columnRegion)
            side("end", atEdge: lastCol, inside: "insideV", insideApplies: !columnRegion)
        }
        return out
    }

    private func conditionalShading(style: DocxStyleSheet.TableStyle, row: Int, column: Int, span: Int,
                                    rowCount: Int, columnCount: Int, look: TableLook) -> String? {
        var shading = style.cellShading
        guard !style.conditionals.isEmpty else { return shading }
        for k in conditionalKinds(row: row, column: column, span: span, rowCount: rowCount, columnCount: columnCount, look: look) {
            if let s = style.conditionals[k]?.shading { shading = s }
        }
        return shading
    }

    private func readCellBlocks(_ tc: XNode, story: Story, row: Int, column: Int, span: Int, rowCount: Int,
                                columnCount: Int, style: DocxStyleSheet.TableStyle, look: TableLook, depth: Int) -> [DocBlock] {
        var ctx = TableContext(pPr: style.pPr, rPr: style.rPr)
        if !style.conditionals.isEmpty {
            for k in conditionalKinds(row: row, column: column, span: span, rowCount: rowCount, columnCount: columnCount, look: look) {
                if let c = style.conditionals[k] {
                    ctx.pPr.apply(c.pPr)
                    ctx.rPr.apply(c.rPr)
                }
            }
        }
        ctx.pPr.numId = nil
        ctx.pPr.ilvl = nil
        var blocks: [DocBlock] = []
        var none: [SectionMark]?
        readBlocks(tc, story: story, table: ctx, depth: depth + 1, into: &blocks, sections: &none)
        flushBookmarks(into: &blocks)
        return blocks
    }
}
