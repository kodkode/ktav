import AppKit

/// Table ▸ Widen Column, Narrow Column and Distribute Columns Evenly. The table keeps its width:
/// what one column gains, its neighbour gives up.
extension EditorTextView {

    @objc func widenTableColumn(_ sender: Any?) { resizeTableColumn(wider: true) }
    @objc func narrowTableColumn(_ sender: Any?) { resizeTableColumn(wider: false) }

    @objc func distributeTableColumns(_ sender: Any?) {
        guard isEditable, let info = tableInfo(at: selectedRange().location), info.columnCount > 1 else { return }
        var grid = ColumnGrid(info)
        let each = grid.total / CGFloat(grid.widths.count)
        if grid.isStored, grid.widths.allSatisfy({ abs($0 - each) < 0.01 }) { return }
        grid.widths = Array(repeating: each, count: grid.widths.count)
        apply(grid, to: info, actionName: L("Distribute Columns Evenly"))
    }

    /// The outer widths of a table's columns, visual order: points including the cells' padding and
    /// borders, or percent of the text width (whose padding and borders come on top).
    private struct ColumnGrid {
        var widths: [CGFloat]
        let type: NSTextBlock.ValueType
        /// False when the cells had no usable widths and equal columns were assumed.
        let isStored: Bool
        var total: CGFloat { widths.reduce(0, +) }

        init(_ info: TableInfo) {
            let n = info.columnCount
            let sized = info.cells.filter { $0.block.value(for: .width) > 0 }
            let absolute = sized.filter { $0.block.valueType(for: .width) == .absoluteValueType }.count
            guard !sized.isEmpty, absolute == 0 || absolute == sized.count else {
                widths = Array(repeating: 100 / CGFloat(n), count: n)
                type = .percentageValueType
                isStored = false
                return
            }
            let type: NSTextBlock.ValueType = absolute > 0 ? .absoluteValueType : .percentageValueType
            func outer(_ cell: TableCell) -> CGFloat { cell.block.value(for: .width) + Self.chrome(cell.block, type) }
            var known = [CGFloat?](repeating: nil, count: n)
            for cell in sized where cell.columnSpan == 1 && known[cell.column] == nil { known[cell.column] = outer(cell) }
            // Columns that only merged cells cover share what the known ones leave (as when saving).
            for cell in sized where cell.columnSpan > 1 {
                let columns = cell.column..<min(n, cell.column + cell.columnSpan)
                let unknown = columns.filter { known[$0] == nil }
                guard !unknown.isEmpty else { continue }
                let rest = outer(cell) - columns.compactMap { known[$0] }.reduce(0, +)
                for c in unknown { known[c] = max(1, rest / CGFloat(unknown.count)) }
            }
            let values = known.compactMap { $0 }
            let average = values.reduce(0, +) / CGFloat(max(1, values.count))
            widths = known.map { $0 ?? average }
            self.type = type
            isStored = true
        }

        /// What a cell's outer width has beyond its `.width` value.
        static func chrome(_ block: NSTextTableBlock, _ type: NSTextBlock.ValueType) -> CGFloat {
            guard type == .absoluteValueType else { return 0 }
            return block.width(for: .padding, edge: .minX) + block.width(for: .padding, edge: .maxX)
                + CGFloat(TableBorders.horizontalBorderAllowance(block))
        }

        func contentWidth(of block: NSTextTableBlock) -> CGFloat {
            let columns = max(0, block.startingColumn)..<min(widths.count, block.startingColumn + max(1, block.columnSpan))
            return max(type == .absoluteValueType ? 4 : 0.5, widths[columns].reduce(0, +) - Self.chrome(block, type))
        }
    }

    /// The selected columns gain (or give up) 5% of the table's width, or half an equal column in a
    /// table of more than ten. The next column in reading order makes room, for the last column the
    /// previous one. No column gets narrower than that step.
    private func resizeTableColumn(wider: Bool) {
        guard isEditable, let info = tableInfo(at: selectedRange().location) else { return }
        let selected = selectedCells(in: info)
        guard let first = selected.map(\.column).min(),
              let last = selected.map({ $0.column + $0.columnSpan - 1 }).max(),
              first > 0 || last < info.columnCount - 1 else {
            NSSound.beep()   // the whole width is selected: there is no neighbour
            return
        }
        var grid = ColumnGrid(info)
        let step = grid.total * min(5, 50 / CGFloat(grid.widths.count)) / 100
        let left = first > 0 ? first - 1 : nil, right = last < info.columnCount - 1 ? last + 1 : nil
        guard let neighbour = Self.isRightToLeft(info.table) ? left ?? right : right ?? left else { return }

        let delta = wider ? step : -step
        let selectedWidth = grid.widths[first...last].reduce(0, +)
        guard selectedWidth > 0 else { return }
        for c in first...last { grid.widths[c] += delta * grid.widths[c] / selectedWidth }
        grid.widths[neighbour] -= delta
        let shrunk = wider ? grid.widths[neighbour] : grid.widths[first...last].min() ?? 0
        guard shrunk >= step - 0.01 else {
            NSSound.beep()
            return
        }
        apply(grid, to: info, actionName: wider ? L("Widen Column") : L("Narrow Column"))
    }

    private func apply(_ grid: ColumnGrid, to info: TableInfo, actionName: String) {
        replaceTable(info, cells: info.cells, columns: info.columnCount, adjustBlock: { block in
            block.setValue(grid.contentWidth(of: block), type: grid.type, for: .width)
        }, keepsRowSplits: true, actionName: actionName, caret: nil, selection: selectedRange())
        // Typing goes on in the rebuilt cell, not in the old one.
        syncTypingParagraphAttributes()
    }
}
