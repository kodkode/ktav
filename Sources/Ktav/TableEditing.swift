import AppKit

extension EditorTextView {
    enum TableEdit: Int {
        case rowBelow, columnAfter, wider, narrower, distribute
    }

    var currentCell: NSTextTableBlock? {
        guard let storage = textStorage, selectedRange().location < storage.length,
              let style = storage.attribute(.paragraphStyle, at: selectedRange().location, effectiveRange: nil) as? NSParagraphStyle,
              style.textBlocks.count == 1 else { return nil }
        return style.textBlocks.first as? NSTextTableBlock
    }

    func canEditTable(tag: Int) -> Bool {
        guard let cell = currentCell, isEditable, cell.rowSpan == 1, cell.columnSpan == 1,
              let edit = TableEdit(rawValue: tag) else { return false }
        switch edit {
        case .rowBelow: return true
        case .columnAfter: return cell.table.numberOfColumns < 63
        default: return cell.table.numberOfColumns > 1
        }
    }

    override func insertTab(_ sender: Any?) {
        guard currentCell != nil else { super.insertTab(sender); return }
        moveCell(backward: false)
    }

    override func insertBacktab(_ sender: Any?) {
        guard currentCell != nil else { super.insertBacktab(sender); return }
        moveCell(backward: true)
    }

    private func moveCell(backward: Bool) {
        guard let storage = textStorage, let cell = currentCell else { return }
        let range = storage.range(of: cell, at: selectedRange().location)
        guard range.location != NSNotFound, NSMaxRange(selectedRange()) <= NSMaxRange(range) else { return }
        let next = backward ? range.location - 1 : NSMaxRange(range)
        let table = storage.range(of: cell.table, at: range.location)
        if NSLocationInRange(next, table) {
            guard let style = storage.attribute(.paragraphStyle, at: next, effectiveRange: nil) as? NSParagraphStyle,
                  let target = style.textBlocks.first as? NSTextTableBlock, target.table === cell.table else { return }
            let part = storage.range(of: target, at: next)
            guard part.location != NSNotFound else { return }
            setSelectedRange(NSRange(location: part.location, length: 0))
        } else if !backward, applyTableEdit(.rowBelow) {
            setSelectedRange(NSRange(location: next, length: 0))
        }
        scrollRangeToVisible(selectedRange())
    }

    @objc func editTable(_ sender: Any?) {
        guard let action = TableEdit(rawValue: Self.tag(of: sender)), applyTableEdit(action) else {
            NSSound.beep()
            return
        }
    }

    /// Build a separate grid so undo restores the original blocks and widths intact.
    /// Only accept complete rectangular tables with unmerged cells in reading order.
    @discardableResult
    func applyTableEdit(_ action: TableEdit) -> Bool {
        guard isEditable, let storage = textStorage, let cell = currentCell else { return false }
        let table = cell.table
        let columns = table.numberOfColumns
        guard (1...63).contains(columns), (0..<columns).contains(cell.startingColumn) else { return false }
        let range = storage.range(of: table, at: selectedRange().location)
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(selectedRange()) <= NSMaxRange(range) else { return false }
        var cells: [(block: NSTextTableBlock, range: NSRange)] = []
        var location = range.location
        while location < NSMaxRange(range) {
            guard let style = storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle,
                  style.textBlocks.count == 1, let block = style.textBlocks.first as? NSTextTableBlock,
                  block.table === table, block.rowSpan == 1, block.columnSpan == 1,
                  block.startingRow == cells.count / columns, block.startingColumn == cells.count % columns else { return false }
            let part = storage.range(of: block, at: location)
            guard part.location == location, part.length > 0, NSMaxRange(part) <= NSMaxRange(range),
                  storage.mutableString.character(at: NSMaxRange(part) - 1) == 10 else { return false }
            cells.append((block, part))
            location = NSMaxRange(part)
        }
        guard !cells.isEmpty, cells.count % columns == 0 else { return false }
        let rows = cells.count / columns
        let newCols = columns + (action == .columnAfter ? 1 : 0)
        guard newCols <= 63, action == .rowBelow || action == .columnAfter || columns > 1 else { return false }
        var widths = cells.prefix(columns).map { $0.block.value(for: .width) }
        let total = widths.reduce(0, +)
        if total.isFinite, widths.allSatisfy({ $0.isFinite && $0 > 0 }) {
            widths = widths.map { ($0 / total) * 100 }
        } else { widths = Array(repeating: 100 / CGFloat(columns), count: columns) }
        let focus = cell.startingColumn
        switch action {
        case .rowBelow: break
        case .columnAfter:
            widths = widths.map { $0 * CGFloat(columns) / CGFloat(newCols) }
            widths.insert(100 / CGFloat(newCols), at: focus + 1)
        case .distribute: widths = Array(repeating: 100 / CGFloat(columns), count: columns)
        case .wider, .narrower:
            let neighbor = focus == columns - 1 ? focus - 1 : focus + 1
            let delta = min(5, 50 / CGFloat(columns)) * (action == .wider ? 1 : -1)
            guard min(widths[focus] + delta, widths[neighbor] - delta) >= min(5, 50 / CGFloat(columns)) else { return false }
            widths[focus] += delta
            widths[neighbor] -= delta
        }
        let grid = NSTextTable()
        grid.numberOfColumns = newCols
        grid.layoutAlgorithm = .fixedLayoutAlgorithm
        grid.collapsesBorders = table.collapsesBorders
        grid.hidesEmptyCells = table.hidesEmptyCells
        let output = NSMutableAttributedString()
        var caret = 0
        for row in 0..<(rows + (action == .rowBelow ? 1 : 0)) {
            for col in 0..<newCols {
                let afterRow = action == .rowBelow && row > cell.startingRow
                let afterCol = action == .columnAfter && col > focus
                let source = cells[(row - (afterRow ? 1 : 0)) * columns + col - (afterCol ? 1 : 0)]
                let inserted = (afterRow && row == cell.startingRow + 1) || (afterCol && col == focus + 1)
                let block = NSTextTableBlock(table: grid, startingRow: row, rowSpan: 1, startingColumn: col, columnSpan: 1)
                for dimension in [NSTextBlock.Dimension.height, .minimumHeight, .maximumHeight] {
                    block.setValue(source.block.value(for: dimension), type: source.block.valueType(for: dimension), for: dimension)
                }
                block.backgroundColor = source.block.backgroundColor
                block.verticalAlignment = source.block.verticalAlignment
                for edge in [NSRectEdge.minX, .minY, .maxX, .maxY] {
                    block.setBorderColor(source.block.borderColor(for: edge), for: edge)
                    for layer in [NSTextBlock.Layer.padding, .border, .margin] {
                        block.setWidth(source.block.width(for: layer, edge: edge), type: source.block.widthValueType(for: layer, edge: edge), for: layer, edge: edge)
                    }
                }
                block.setValue(widths[col], type: .percentageValueType, for: .width)
                let value: NSMutableAttributedString
                if inserted {
                    var attrs = storage.attributes(at: NSMaxRange(source.range) - 1, effectiveRange: nil)
                    attrs.removeValue(forKey: .link)
                    attrs.removeValue(forKey: .attachment)
                    value = NSMutableAttributedString(string: "\n", attributes: attrs)
                } else {
                    value = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: source.range))
                }
                value.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: value.length)) { base, r, _ in
                    let style = (base as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                    style.textBlocks = [block]
                    value.addAttribute(.paragraphStyle, value: style, range: r)
                }
                if source.block === cell {
                    caret = output.length + (inserted ? 0 : selectedRange().location - source.range.location)
                }
                output.append(value)
            }
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: output.string) else { return false }
        storage.replaceCharacters(in: range, with: output)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + caret, length: 0))
        undoManager?.setActionName(L("Edit Table"))
        breakUndoCoalescing()
        return true
    }
}
