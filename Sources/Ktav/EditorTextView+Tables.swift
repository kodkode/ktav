import AppKit
import KtavCore

/// Tables (NSTextTable / NSTextTableBlock). Text blocks can't be restructured in place, so every
/// structural change rebuilds the table: new table and block objects with the updated rows,
/// columns and spans, the cells' contents and formatting kept, replaced in one undoable change.
extension EditorTextView {

    struct TableCell {
        var row: Int
        var column: Int
        var rowSpan: Int
        var columnSpan: Int
        /// The cell's paragraphs in the text; for a new cell, the cell it is formatted like.
        var range: NSRange
        /// The original block (formatting source).
        var block: NSTextTableBlock
        var isNew = false
    }

    struct TableInfo {
        let table: NSTextTable
        /// Index of this table's blocks in `NSParagraphStyle.textBlocks` (> 0 for nested tables).
        let depth: Int
        /// All of the table's paragraphs.
        let range: NSRange
        /// In text order (row by row).
        var cells: [TableCell]
        var columnCount: Int
        var rowCount: Int { cells.map { $0.row + $0.rowSpan }.max() ?? 0 }
    }

    /// True when the insertion point is in a table cell.
    var isInTable: Bool { currentTableCellBlock != nil }

    /// The innermost table cell with the insertion point (cheap: only its paragraph is read).
    var currentTableCellBlock: NSTextTableBlock? {
        let location = selectedRange().location
        if location >= storageLength && hasEmptyLastParagraph { return nil }
        let ps = paragraphStyle(of: paragraphRange(at: min(location, max(0, storageLength - 1))))
        return ps.textBlocks.last { $0 is NSTextTableBlock } as? NSTextTableBlock
    }

    /// Right-to-left table (Word's `bidiVisual`): column indexes and the cells' text order are
    /// visual (left to right), the reading order goes from right to left.
    static func isRightToLeft(_ table: NSTextTable) -> Bool {
        (table as? KtavTextTable)?.isRightToLeft == true
    }

    /// The innermost table at `location`.
    func tableInfo(at location: Int) -> TableInfo? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        var loc = min(max(0, location), storage.length)
        if loc == storage.length {
            if hasEmptyLastParagraph { return nil }   // below the table
            loc -= 1
        }
        guard let ps = storage.attribute(.paragraphStyle, at: loc, effectiveRange: nil) as? NSParagraphStyle,
              let depth = ps.textBlocks.lastIndex(where: { $0 is NSTextTableBlock }),
              let block = ps.textBlocks[depth] as? NSTextTableBlock else { return nil }
        let table = block.table
        let range = clamped(storage.range(of: table, at: loc))
        guard range.length > 0 else { return nil }
        let s = storage.mutableString
        var cells: [TableCell] = []
        var p = range.location
        while p < NSMaxRange(range) {
            let para = NSIntersectionRange(s.paragraphRange(for: NSRange(location: p, length: 0)), range)
            guard para.length > 0 else { break }
            if let blocks = (storage.attribute(.paragraphStyle, at: p, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks,
               blocks.count > depth, let b = blocks[depth] as? NSTextTableBlock, b.table === table {
                if let last = cells.last, last.block === b, NSMaxRange(last.range) == para.location {
                    cells[cells.count - 1].range.length += para.length
                } else {
                    cells.append(TableCell(row: max(0, b.startingRow), column: max(0, b.startingColumn),
                                           rowSpan: max(1, b.rowSpan), columnSpan: max(1, b.columnSpan),
                                           range: para, block: b))
                }
            }
            p = NSMaxRange(para)
        }
        guard !cells.isEmpty else { return nil }
        let columns = max(1, table.numberOfColumns, cells.map { $0.column + $0.columnSpan }.max() ?? 1)
        return TableInfo(table: table, depth: depth, range: range, cells: cells, columnCount: columns)
    }

    /// The cells touched by the selection (at least the one with the insertion point).
    func selectedCells(in info: TableInfo) -> [TableCell] {
        let sel = clamped(selectedRange())
        let hits = info.cells.filter { cell in
            if sel.length == 0 {
                return NSLocationInRange(sel.location, cell.range)
                    || (sel.location == NSMaxRange(cell.range) && sel.location == NSMaxRange(info.range))
            }
            return NSIntersectionRange(cell.range, sel).length > 0
        }
        return hits
    }

    // MARK: - Insert Table

    /// Inserts an empty table (rows × columns) at the insertion point, with Word's defaults:
    /// ½ pt black borders, 5.4 pt cell padding left and right, equal columns across the text,
    /// single-spaced paragraphs without space after, cells in the current paragraph's direction.
    func insertTable(rows requestedRows: Int, columns requestedColumns: Int) {
        guard isEditable, requestedRows > 0, requestedColumns > 0, let storage = textStorage else { return }
        let rows = min(requestedRows, 500)
        let columns = min(requestedColumns, 63)
        let insertion = clamped(selectedRange())
        let paragraph = paragraphRange(at: insertion.location)
        let currentStyle = paragraphStyle(of: paragraph)
        let direction = resolvedDirection(ofParagraphAt: insertion.location)
        // A table inside a table cell; never inside the paragraph's border box.
        let outerBlocks = KtavParagraphBlock.cells(of: currentStyle.textBlocks)

        // As in Word, a table inserted in a right-to-left paragraph is a right-to-left table: its
        // first column is on the right (columns are stored visually, see `KtavTextTable`).
        let rightToLeft = direction == .rightToLeft
        let table: NSTextTable
        if rightToLeft {
            let rtlTable = KtavTextTable()
            rtlTable.isRightToLeft = true
            table = rtlTable
        } else {
            table = NSTextTable()
        }
        let firstColumn = rightToLeft ? columns - 1 : 0   // the first cell in reading order
        table.numberOfColumns = columns
        table.layoutAlgorithm = .automaticLayoutAlgorithm
        table.collapsesBorders = true
        table.hidesEmptyCells = false

        let normal = normalStyle
        var cellParagraph = normal?.paragraph ?? DocParagraph()
        cellParagraph.isRTL = direction == .rightToLeft
        cellParagraph.spaceBefore = 0
        cellParagraph.spaceAfter = 0
        cellParagraph.lineSpacingRule = .multiple
        cellParagraph.lineHeightMultiple = 1
        cellParagraph.startIndent = 0
        cellParagraph.endIndent = 0
        cellParagraph.firstLineIndent = 0
        cellParagraph.list = nil
        cellParagraph.contextualSpacing = false
        let cellStyle = AttributeMapping.paragraphStyle(cellParagraph)
        let runAttributes: [NSAttributedString.Key: Any] = normal.map { AttributeMapping.runAttributes($0.run) }
            ?? [.font: TextDefaults.bodyFont(), .foregroundColor: NSColor.black]

        let result = NSMutableAttributedString()
        var leading = 0
        var breakAttributes = typingAttributes
        breakAttributes[.attachment] = nil
        if insertion.location != paragraph.location {
            // Tables start on a new paragraph.
            result.append(NSAttributedString(string: "\n", attributes: breakAttributes))
            leading = 1
        }
        var firstCellAttributes: [NSAttributedString.Key: Any] = runAttributes
        for r in 0..<rows {
            for c in 0..<columns {
                let block = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                block.setWidth(0.5, type: .absoluteValueType, for: .border)
                block.setBorderColor(.black)
                block.setWidth(5.4, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(5.4, type: .absoluteValueType, for: .padding, edge: .maxX)
                block.setValue(100.0 / CGFloat(columns), type: .percentageValueType, for: .width)
                let ps = Self.mutableStyle(cellStyle)
                ps.baseWritingDirection = direction
                ps.textBlocks = outerBlocks + [block]
                var attrs = runAttributes
                attrs[.paragraphStyle] = ps.copy()
                if let id = normal?.id { attrs[.ktavStyle] = id }
                if r == 0 && c == firstColumn { firstCellAttributes = attrs }
                result.append(NSAttributedString(string: "\n", attributes: attrs))
            }
        }
        // At the end of the text, a normal paragraph follows so typing can continue below the table.
        if NSMaxRange(insertion) >= storage.length {
            var attrs = breakAttributes
            attrs[.ktavList] = nil
            var extras = attrs[.ktavParagraphExtras] as? KtavParagraphExtras
            if leading > 0 {
                // The break before the table ends the current paragraph, which keeps its section
                // break and bookmarks; this one is new.
                extras = extras?.with(sectionBreak: .some(nil), bookmarks: [])
                attrs[.ktavParagraphExtras] = extras
            }
            let ps = Self.mutableStyle(currentStyle)
            // Its own box (not the one of the paragraph above the table).
            ps.textBlocks = KtavParagraphBlock.textBlocks(currentStyle.textBlocks, extras: extras,
                                                          isRTL: direction == .rightToLeft)
            attrs[.paragraphStyle] = ps.copy()
            result.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: insertion, replacementString: result.string) else { return }
        storage.replaceCharacters(in: insertion, with: result)
        didChangeText()
        undoManager?.setActionName(L("Insert Table"))
        // Into the first cell (every new cell is a single paragraph break).
        setSelectedRange(clamped(NSRange(location: insertion.location + leading + firstColumn, length: 0)))
        typingAttributes = firstCellAttributes
        scrollRangeToVisible(selectedRange())
    }

    // MARK: - Commands

    @objc func insertTableRowAbove(_ sender: Any?) { insertRows(below: false) }
    @objc func insertTableRowBelow(_ sender: Any?) { insertRows(below: true) }
    @objc func insertTableColumnLeft(_ sender: Any?) { insertColumns(right: false) }
    @objc func insertTableColumnRight(_ sender: Any?) { insertColumns(right: true) }

    @objc func deleteTableRows(_ sender: Any?) {
        guard isEditable, let info = tableInfo(at: selectedRange().location) else { return }
        let selected = selectedCells(in: info)
        guard let r0 = selected.map(\.row).min(), let last = selected.map({ $0.row + $0.rowSpan }).max() else { return }
        let r1 = min(last, info.rowCount)
        if r0 == 0 && r1 >= info.rowCount {
            deleteTable(info)
            return
        }
        let removed = r1 - r0
        var cells: [TableCell] = []
        for var cell in info.cells {
            let start = cell.row, end = cell.row + cell.rowSpan
            let overlap = max(0, min(end, r1) - max(start, r0))
            if overlap >= cell.rowSpan { continue }
            cell.rowSpan -= overlap
            if start >= r1 { cell.row -= removed } else if start >= r0 { cell.row = r0 }
            cells.append(cell)
        }
        let rows = cells.map { $0.row + $0.rowSpan }.max() ?? 0
        let rtl = Self.isRightToLeft(info.table)
        replaceTable(info, cells: cells, columns: info.columnCount,
                     cantSplitRows: { rows in Set(rows.compactMap { $0 < r0 ? $0 : ($0 >= r1 ? $0 - removed : nil) }) },
                     actionName: L("Delete Rows"),
                     caret: firstCell(of: cells, row: min(r0, max(0, rows - 1)),
                                      column: rtl ? info.columnCount - 1 : 0, rightToLeft: rtl))
    }

    @objc func deleteTableColumns(_ sender: Any?) {
        guard isEditable, let info = tableInfo(at: selectedRange().location) else { return }
        let selected = selectedCells(in: info)
        guard let c0 = selected.map(\.column).min(), let last = selected.map({ $0.column + $0.columnSpan }).max() else { return }
        let c1 = min(last, info.columnCount)
        if c0 == 0 && c1 >= info.columnCount {
            deleteTable(info)
            return
        }
        let removed = c1 - c0
        var cells: [TableCell] = []
        for var cell in info.cells {
            let start = cell.column, end = cell.column + cell.columnSpan
            let overlap = max(0, min(end, c1) - max(start, c0))
            if overlap >= cell.columnSpan { continue }
            cell.columnSpan -= overlap
            if start >= c1 { cell.column -= removed } else if start >= c0 { cell.column = c0 }
            cells.append(cell)
        }
        var widths = columnWidths(of: info)
        if c0 < widths.values.count { widths.values.removeSubrange(c0..<min(c1, widths.values.count)) }
        if widths.type == .percentageValueType { widths.values = Self.scaled(widths.values, toTotal: 100) }
        let row = selected.first?.row ?? 0
        replaceTable(info, cells: cells, columns: info.columnCount - removed, columnWidths: widths,
                     actionName: L("Delete Columns"),
                     caret: firstCell(of: cells, row: row, column: min(c0, info.columnCount - removed - 1),
                                      rightToLeft: Self.isRightToLeft(info.table)))
    }

    @objc func deleteTable(_ sender: Any?) {
        guard isEditable, let info = tableInfo(at: selectedRange().location) else { return }
        deleteTable(info)
    }

    /// Borders on/off for the whole table (½ pt black). As for the button's state, the current
    /// cell decides whether borders are added or removed.
    @objc func toggleTableBorders(_ sender: Any?) {
        guard isEditable, let info = tableInfo(at: selectedRange().location) else { return }
        let bordered = currentTableCellBlock.map(Self.hasBorders) ?? Self.hasBorders(info)
        let selection = selectedRange()
        replaceTable(info, cells: info.cells, columns: info.columnCount, adjustBlock: { block in
            if bordered {
                block.setWidth(0, type: .absoluteValueType, for: .border)
            } else {
                block.setWidth(0.5, type: .absoluteValueType, for: .border)
                block.setBorderColor(.black)
            }
        }, keepsRowSplits: true, actionName: L("Borders"), caret: nil, selection: selection)
    }

    static func hasBorders(_ info: TableInfo) -> Bool {
        info.cells.contains { hasBorders($0.block) }
    }

    static func hasBorders(_ block: NSTextBlock) -> Bool {
        let edges: [NSRectEdge] = [.minX, .maxX, .minY, .maxY]
        return edges.contains { block.width(for: .border, edge: $0) > 0 }
    }

    /// Tab / Shift-Tab in a table: the next or previous cell in reading order (right to left in
    /// right-to-left tables) gets its contents selected; Tab in the last cell adds a row (Word).
    /// Returns false outside tables. Only the cells around the insertion point are read, so
    /// tabbing through a long table stays cheap.
    func moveToAdjacentCell(forward: Bool) -> Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        var location = clamped(selectedRange()).location
        if location >= storage.length {
            if hasEmptyLastParagraph { return false }   // below the table
            location = storage.length - 1
        }
        guard let ps = storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle,
              let depth = ps.textBlocks.lastIndex(where: { $0 is NSTextTableBlock }),
              let block = ps.textBlocks[depth] as? NSTextTableBlock,
              let current = adjacentCell(of: block.table, depth: depth, at: location) else { return false }
        let table = block.table

        // The cells' neighbours in the text (cells are stored row by row, left to right).
        func before(_ cell: AdjacentCell) -> AdjacentCell? {
            cell.range.location > 0 ? adjacentCell(of: table, depth: depth, at: cell.range.location - 1) : nil
        }
        func after(_ cell: AdjacentCell) -> AdjacentCell? {
            adjacentCell(of: table, depth: depth, at: NSMaxRange(cell.range))
        }
        /// The cells of the row met next when walking the text from `cell` with `step` (in the
        /// order met; empty at the table's edge).
        func neighbourRow(of cell: AdjacentCell, step: (AdjacentCell) -> AdjacentCell?) -> [AdjacentCell] {
            let row = cell.block.startingRow
            var found: [AdjacentCell] = []
            var c = cell
            while let n = step(c) {
                let r = n.block.startingRow
                if let first = found.first {
                    if r != first.block.startingRow { break }
                    found.append(n)
                } else if r != row {
                    found.append(n)
                }
                c = n
            }
            return found
        }

        let target: AdjacentCell?
        if !Self.isRightToLeft(table) {
            target = forward ? after(current) : before(current)
        } else {
            let row = current.block.startingRow, column = current.block.startingColumn
            if forward {
                // Next in reading order: the cell on the left, else the next row's rightmost cell.
                if let left = before(current), left.block.startingRow == row, left.block.startingColumn < column {
                    target = left
                } else {
                    target = neighbourRow(of: current, step: after).last
                }
            } else {
                // Previous: the cell on the right, else the previous row's leftmost cell.
                if let right = after(current), right.block.startingRow == row, right.block.startingColumn > column {
                    target = right
                } else {
                    target = neighbourRow(of: current, step: before).last
                }
            }
        }

        guard let cell = target else {
            // Shift-Tab in the first cell does nothing; Tab in the last cell adds a row.
            if forward, let info = tableInfo(at: location) {
                insertRows(info: info, at: info.rowCount, referenceRow: info.rowCount - 1, count: 1)
            }
            return true
        }
        let content = contentRange(of: cell.range)
        setSelectedRange(content)
        scrollRangeToVisible(content)
        return true
    }

    typealias AdjacentCell = (block: NSTextTableBlock, range: NSRange)

    /// The cell of `table` (its block at index `depth` of the paragraphs' text blocks) whose
    /// paragraphs include `location`, with the range of those paragraphs.
    private func adjacentCell(of table: NSTextTable, depth: Int, at location: Int) -> AdjacentCell? {
        guard let storage = textStorage, location >= 0, location < storage.length,
              let blocks = (storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks,
              blocks.count > depth, let block = blocks[depth] as? NSTextTableBlock, block.table === table else { return nil }
        let range = clamped(storage.range(of: block, at: location))
        guard range.length > 0, NSLocationInRange(location, range) else { return nil }
        return (block, range)
    }

    // MARK: - Rows and columns

    private func insertRows(below: Bool) {
        guard isEditable, let info = tableInfo(at: selectedRange().location) else { return }
        let selected = selectedCells(in: info)
        guard let minRow = selected.map(\.row).min(),
              let maxRow = selected.map({ $0.row + $0.rowSpan - 1 }).max() else { return }
        let count = maxRow - minRow + 1
        insertRows(info: info, at: below ? maxRow + 1 : minRow, referenceRow: below ? maxRow : minRow, count: count)
    }

    /// Inserts `count` rows before row `at`, structured like `referenceRow` (cells spanning across
    /// the insertion point grow instead).
    private func insertRows(info: TableInfo, at: Int, referenceRow: Int, count: Int) {
        guard count > 0 else { return }
        if at >= info.rowCount, appendRows(info: info, referenceRow: referenceRow, count: count) { return }
        var cells = info.cells
        var added: [TableCell] = []
        for i in cells.indices {
            let cell = cells[i]
            let covers = cell.row <= referenceRow && referenceRow < cell.row + cell.rowSpan
            let across = cell.row < at && at < cell.row + cell.rowSpan
            if across {
                cells[i].rowSpan += count
            } else if cell.row >= at {
                cells[i].row += count
            }
            if covers && !across {
                for r in 0..<count {
                    added.append(TableCell(row: at + r, column: cell.column, rowSpan: 1, columnSpan: cell.columnSpan,
                                           range: cell.range, block: cell.block, isNew: true))
                }
            }
        }
        // The caret goes to the new row's first cell in reading order.
        let newColumns = added.filter { $0.row == at }.map(\.column)
        let column = (Self.isRightToLeft(info.table) ? newColumns.max() : newColumns.min()) ?? 0
        replaceTable(info, cells: cells + added, columns: info.columnCount,
                     cantSplitRows: { rows in
                         var out = Set(rows.map { $0 >= at ? $0 + count : $0 })
                         if rows.contains(referenceRow) { for r in 0..<count { out.insert(at + r) } }
                         return out
                     },
                     actionName: count > 1 ? L("Insert Rows") : L("Insert Row"), caret: (at, column))
    }

    private func insertColumns(right: Bool) {
        guard isEditable, let info = tableInfo(at: selectedRange().location) else { return }
        let selected = selectedCells(in: info)
        guard let minColumn = selected.map(\.column).min(),
              let maxColumn = selected.map({ $0.column + $0.columnSpan - 1 }).max() else { return }
        let count = maxColumn - minColumn + 1
        let at = right ? maxColumn + 1 : minColumn
        let reference = right ? maxColumn : minColumn
        var cells = info.cells
        var added: [TableCell] = []
        for i in cells.indices {
            let cell = cells[i]
            let covers = cell.column <= reference && reference < cell.column + cell.columnSpan
            let across = cell.column < at && at < cell.column + cell.columnSpan
            if across {
                cells[i].columnSpan += count
            } else if cell.column >= at {
                cells[i].column += count
            }
            if covers && !across {
                for c in 0..<count {
                    added.append(TableCell(row: cell.row, column: at + c, rowSpan: cell.rowSpan, columnSpan: 1,
                                           range: cell.range, block: cell.block, isNew: true))
                }
            }
        }
        // The new columns are as wide as the reference column; the table keeps its width.
        var widths = columnWidths(of: info)
        let total = widths.values.reduce(0, +)
        let referenceWidth = reference < widths.values.count ? widths.values[reference] : (widths.values.last ?? 0)
        widths.values.insert(contentsOf: Array(repeating: referenceWidth, count: count), at: min(at, widths.values.count))
        widths.values = Self.scaled(widths.values, toTotal: total)
        let row = selected.first?.row ?? 0
        replaceTable(info, cells: cells + added, columns: info.columnCount + count, columnWidths: widths,
                     actionName: count > 1 ? L("Insert Columns") : L("Insert Column"), caret: (row, at))
    }

    /// Adds `count` rows at the end of the table, structured like `referenceRow`, by inserting only
    /// the new cells (Tab in the last cell, Insert Row Below in the last row): rebuilding the whole
    /// table would make every new row cost as much as the table, and keep a copy of it for undo.
    /// Returns false when the rows can't be appended this way.
    private func appendRows(info: TableInfo, referenceRow: Int, count: Int) -> Bool {
        guard let storage = textStorage else { return false }
        let reference = info.cells
            .filter { $0.row <= referenceRow && referenceRow < $0.row + $0.rowSpan }
            .sorted { $0.column < $1.column }
        let tableRange = clamped(info.range)
        let end = NSMaxRange(tableRange)
        guard !reference.isEmpty, tableRange.length > 0, end > 0, end <= storage.length else { return false }

        let result = NSMutableAttributedString()
        if !Self.isParagraphBreak(storage.mutableString.character(at: end - 1)) {
            // The table ends the text without a final paragraph break: its last cell gets one.
            var attrs = storage.attributes(at: end - 1, effectiveRange: nil)
            attrs[.attachment] = nil
            result.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        let rtl = Self.isRightToLeft(info.table)
        let caretColumn = rtl ? reference.map(\.column).max() : reference.map(\.column).min()
        var caretOffset: Int?
        let firstRow = info.rowCount
        for r in 0..<count {
            for cell in reference {
                let block = NSTextTableBlock(table: info.table, startingRow: firstRow + r, rowSpan: 1,
                                             startingColumn: cell.column, columnSpan: max(1, cell.columnSpan))
                Self.copyBlockFormatting(from: cell.block, to: block)
                if r == 0, caretOffset == nil, cell.column == caretColumn { caretOffset = result.length }
                let content = emptyCellContent(likeCellAt: cell.range, depth: info.depth)
                Self.retarget(content, depth: info.depth, to: block)
                result.append(content)
            }
        }
        let insertion = NSRange(location: end, length: 0)
        breakUndoCoalescing()
        guard shouldChangeText(in: insertion, replacementString: result.string) else { return true }
        storage.replaceCharacters(in: insertion, with: result)
        didChangeText()
        undoManager?.setActionName(count > 1 ? L("Insert Rows") : L("Insert Row"))
        setSelectedRange(clamped(NSRange(location: end + (caretOffset ?? 0), length: 0)))
        scrollRangeToVisible(selectedRange())
        return true
    }

    private func deleteTable(_ info: TableInfo) {
        guard let storage = textStorage else { return }
        breakUndoCoalescing()
        guard shouldChangeText(in: info.range, replacementString: "") else { return }
        storage.replaceCharacters(in: info.range, with: "")
        didChangeText()
        undoManager?.setActionName(L("Delete Table"))
        setSelectedRange(clamped(NSRange(location: info.range.location, length: 0)))
    }

    /// The cell covering (row, column), else the row's first cell in reading order.
    private func firstCell(of cells: [TableCell], row: Int, column: Int, rightToLeft: Bool = false) -> (Int, Int)? {
        let inRow = cells.filter { $0.row <= row && row < $0.row + $0.rowSpan }
        let cell = inRow.first { $0.column <= column && column < $0.column + $0.columnSpan }
            ?? (rightToLeft ? inRow.max { $0.column < $1.column } : inRow.min { $0.column < $1.column })
        return cell.map { ($0.row, $0.column) }
    }

    /// Column widths (in the cells' unit: percent of the table or points).
    private func columnWidths(of info: TableInfo) -> (values: [CGFloat], type: NSTextBlock.ValueType) {
        let n = info.columnCount
        var values = [CGFloat?](repeating: nil, count: n)
        var sawAbsolute = false, sawPercent = false
        for cell in info.cells where cell.columnSpan == 1 && cell.column < n {
            let v = cell.block.value(for: .width)
            guard v > 0 else { continue }
            if cell.block.valueType(for: .width) == .absoluteValueType { sawAbsolute = true } else { sawPercent = true }
            if values[cell.column] == nil { values[cell.column] = v }
        }
        if sawAbsolute && sawPercent || (!sawAbsolute && !sawPercent) {
            return (Array(repeating: 100 / CGFloat(max(1, n)), count: n), .percentageValueType)
        }
        let type: NSTextBlock.ValueType = sawAbsolute ? .absoluteValueType : .percentageValueType
        let known = values.compactMap { $0 }
        let fallback = known.isEmpty ? 100 / CGFloat(max(1, n)) : known.reduce(0, +) / CGFloat(known.count)
        return (values.map { $0 ?? fallback }, type)
    }

    private static func scaled(_ values: [CGFloat], toTotal total: CGFloat) -> [CGFloat] {
        let sum = values.reduce(0, +)
        guard sum > 0, total > 0 else { return values }
        return values.map { $0 * total / sum }
    }

    // MARK: - Rebuilding

    /// Replaces the table with one made of `cells` (one undoable change).
    /// - Parameters:
    ///   - columnWidths: new column widths, or nil to keep each cell's own width.
    ///   - adjustBlock: changes each new block (e.g. borders).
    ///   - keepsRowSplits: the rows stay as they are, so the parts of a row split at a page end
    ///     (`TableRowSplitter`) stay parts of one row.
    ///   - caret: (row, column) of the cell that gets the insertion point.
    ///   - selection: restored instead when the table keeps its length.
    func replaceTable(_ info: TableInfo, cells: [TableCell], columns: Int,
                      columnWidths: (values: [CGFloat], type: NSTextBlock.ValueType)? = nil,
                      adjustBlock: ((NSTextTableBlock) -> Void)? = nil,
                      cantSplitRows: ((Set<Int>) -> Set<Int>)? = nil, keepsRowSplits: Bool = false,
                      actionName: String, caret: (Int, Int)?, selection: NSRange? = nil) {
        guard let storage = textStorage else { return }
        guard !cells.isEmpty, columns > 0 else {
            deleteTable(info)
            return
        }
        let newTable = Self.cloneTable(info.table)
        newTable.numberOfColumns = columns
        // Word's "allow row to break across pages" off, by row index: follows inserted/deleted rows.
        if let k = newTable as? KtavTextTable, let cantSplitRows { k.cantSplitRows = cantSplitRows(k.cantSplitRows) }
        let ordered = cells.sorted { ($0.row, $0.column) < ($1.row, $1.column) }
        let result = NSMutableAttributedString()
        var caretOffset: Int?
        for (index, cell) in ordered.enumerated() {
            let blockClass = keepsRowSplits && cell.block is KtavContinuationCellBlock
                ? KtavContinuationCellBlock.self : NSTextTableBlock.self
            let block = blockClass.init(table: newTable, startingRow: cell.row, rowSpan: max(1, cell.rowSpan),
                                        startingColumn: cell.column, columnSpan: max(1, cell.columnSpan))
            Self.copyBlockFormatting(from: cell.block, to: block)
            if let widths = columnWidths, !widths.values.isEmpty {
                let end = min(widths.values.count, cell.column + cell.columnSpan)
                let width = cell.column < end ? widths.values[cell.column..<end].reduce(0, +) : 0
                if width > 0 { block.setValue(width, type: widths.type, for: .width) }
            }
            adjustBlock?(block)
            if let caret, caretOffset == nil, caret.0 == cell.row, caret.1 == cell.column { caretOffset = result.length }

            let content: NSMutableAttributedString
            if cell.isNew || cell.range.length == 0 {
                content = emptyCellContent(likeCellAt: cell.range, depth: info.depth)
            } else {
                content = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: clamped(cell.range)))
            }
            // Every cell ends with a paragraph break (the very last one may not, at the end of the text).
            let endsWithBreak = content.length > 0
                && Self.isParagraphBreak((content.string as NSString).character(at: content.length - 1))
            if !endsWithBreak && (index < ordered.count - 1 || content.length == 0) {
                let attrs = content.length > 0 ? content.attributes(at: content.length - 1, effectiveRange: nil)
                                               : emptyCellContent(likeCellAt: cell.range, depth: info.depth).attributes(at: 0, effectiveRange: nil)
                content.append(NSAttributedString(string: "\n", attributes: attrs))
            }
            Self.retarget(content, depth: info.depth, to: block)
            result.append(content)
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: info.range, replacementString: result.string) else { return }
        storage.replaceCharacters(in: info.range, with: result)
        didChangeText()
        undoManager?.setActionName(actionName)
        if let selection, result.length == info.range.length {
            setSelectedRange(clamped(selection))
        } else {
            setSelectedRange(clamped(NSRange(location: info.range.location + (caretOffset ?? 0), length: 0)))
        }
        scrollRangeToVisible(selectedRange())
    }

    /// An empty cell paragraph formatted like the first paragraph of the cell at `template`.
    private func emptyCellContent(likeCellAt template: NSRange, depth: Int) -> NSMutableAttributedString {
        var attrs: [NSAttributedString.Key: Any] = [.font: TextDefaults.bodyFont(), .foregroundColor: NSColor.black]
        if let storage = textStorage, template.location < storage.length {
            attrs = storage.attributes(at: template.location, effectiveRange: nil)
        }
        let wasListItem = attrs[.ktavList] != nil
        for k in [NSAttributedString.Key.attachment, .link, .ktavAnchor, .ktavNote, .ktavField, .ktavComplexField,
                  .ktavImageInfo, .ktavList, .toolTip] {
            attrs[k] = nil
        }
        // A new paragraph: no bookmarks or section break of the template's.
        let extras = (attrs[.ktavParagraphExtras] as? KtavParagraphExtras)?.with(sectionBreak: .some(nil), bookmarks: [])
        attrs[.ktavParagraphExtras] = extras
        if let ps = attrs[.paragraphStyle] as? NSParagraphStyle {
            let m = Self.mutableStyle(ps)
            m.textLists = []
            if wasListItem {
                m.headIndent = 0
                m.firstLineHeadIndent = 0
            }
            // The cell (the table's blocks up to `depth`) and a box of its own for the template's
            // borders and shading.
            let cells = Array(KtavParagraphBlock.cells(of: ps.textBlocks).prefix(depth + 1))
            let box = KtavParagraphBlock.boxSource(extras: extras, box: KtavParagraphBlock.box(in: ps.textBlocks),
                                                   isRTL: ps.baseWritingDirection == .rightToLeft, style: m)
            m.textBlocks = KtavParagraphBlock.textBlocks(cells, for: box)
            attrs[.paragraphStyle] = m.copy()
        }
        return NSMutableAttributedString(string: "\n", attributes: attrs)
    }

    /// Points every paragraph of `content` at `block` (at `depth` in its text blocks).
    static func retarget(_ content: NSMutableAttributedString, depth: Int, to block: NSTextTableBlock) {
        let full = NSRange(location: 0, length: content.length)
        var updates: [(NSRange, NSParagraphStyle)] = []
        content.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, r, _ in
            let ps = mutableStyle(value as? NSParagraphStyle)
            var blocks = ps.textBlocks
            if blocks.count > depth {
                blocks[depth] = block
            } else {
                blocks.append(block)
            }
            ps.textBlocks = blocks
            updates.append((r, (ps.copy() as? NSParagraphStyle) ?? ps))
        }
        for (r, ps) in updates { content.addAttribute(.paragraphStyle, value: ps, range: r) }
    }

    /// A new table with the same settings as `table`.
    static func cloneTable(_ table: NSTextTable) -> NSTextTable {
        let copy = KtavTextTable.blankTable(like: table)   // keeps right-to-left & Word table properties
        copyBlockFormatting(from: table, to: copy)
        copy.numberOfColumns = max(1, table.numberOfColumns)
        copy.layoutAlgorithm = table.layoutAlgorithm
        copy.collapsesBorders = table.collapsesBorders
        copy.hidesEmptyCells = table.hidesEmptyCells
        return copy
    }

    /// Gives `text` its own copies of the tables and text blocks it uses (pasted text must not
    /// share table objects with the original).
    static func cloneTextBlocks(in text: NSMutableAttributedString) {
        var tables: [ObjectIdentifier: NSTextTable] = [:]
        var blocks: [ObjectIdentifier: NSTextBlock] = [:]
        func clone(_ block: NSTextBlock) -> NSTextBlock {
            if let done = blocks[ObjectIdentifier(block)] { return done }
            let made: NSTextBlock
            if let cell = block as? NSTextTableBlock {
                let table: NSTextTable
                if let t = tables[ObjectIdentifier(cell.table)] {
                    table = t
                } else {
                    table = cloneTable(cell.table)
                    tables[ObjectIdentifier(cell.table)] = table
                }
                let copy = NSTextTableBlock(table: table, startingRow: cell.startingRow, rowSpan: max(1, cell.rowSpan),
                                            startingColumn: cell.startingColumn, columnSpan: max(1, cell.columnSpan))
                copyBlockFormatting(from: cell, to: copy)
                made = copy
            } else {
                // A paragraph border box keeps its Word borders (KtavParagraphBlock).
                let copy = (block as? KtavParagraphBlock)?.clone() ?? NSTextBlock()
                copyBlockFormatting(from: block, to: copy)
                made = copy
            }
            blocks[ObjectIdentifier(block)] = made
            return made
        }
        var updates: [(NSRange, NSParagraphStyle)] = []
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length), options: []) { value, r, _ in
            guard let ps = value as? NSParagraphStyle, !ps.textBlocks.isEmpty else { return }
            let m = mutableStyle(ps)
            m.textBlocks = ps.textBlocks.map(clone)
            updates.append((r, (m.copy() as? NSParagraphStyle) ?? m))
        }
        for (r, ps) in updates { text.addAttribute(.paragraphStyle, value: ps, range: r) }
    }

    /// Copies sizes, padding, borders, margins, colours and alignment between blocks.
    static func copyBlockFormatting(from source: NSTextBlock, to target: NSTextBlock) {
        let dimensions: [NSTextBlock.Dimension] = [.width, .minimumWidth, .maximumWidth, .height, .minimumHeight, .maximumHeight]
        for d in dimensions {
            target.setValue(source.value(for: d), type: source.valueType(for: d), for: d)
        }
        let edges: [NSRectEdge] = [.minX, .minY, .maxX, .maxY]
        for layer in [NSTextBlock.Layer.padding, .border, .margin] {
            for edge in edges {
                target.setWidth(source.width(for: layer, edge: edge), type: source.widthValueType(for: layer, edge: edge),
                                for: layer, edge: edge)
            }
        }
        for edge in edges { target.setBorderColor(source.borderColor(for: edge), for: edge) }
        target.backgroundColor = source.backgroundColor
        target.verticalAlignment = source.verticalAlignment
    }
}
