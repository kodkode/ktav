import AppKit

extension NSAttributedString.Key {
    /// Bool: a paragraph break Ktav added to continue a table cell in the next row (see
    /// `TableRowSplitter`). Not part of the document: saving removes it.
    static let ktavRowSplit = NSAttributedString.Key("KtavRowSplit")
}

/// The cells of a row that continues the row above it on the next page (see `TableRowSplitter`).
final class KtavContinuationCellBlock: NSTextTableBlock {}

/// Table rows taller than a page.
///
/// TextKit 1 never breaks a table row across text containers: a row taller than a page moves to
/// the next page and everything below its bottom is squeezed into an invisible line (on screen
/// and in print). Word breaks such rows across pages. Ktav splits them into parts no taller than
/// a page: the row's cells continue in "continuation rows" (`KtavContinuationCellBlock`), a cell
/// paragraph broken between two lines gets a paragraph break marked `.ktavRowSplit`, and a cell
/// that ends earlier gets an empty marked paragraph in the later parts. Every part fills at most
/// one page and starts on a new one, so the split depends only on the row's text and the page
/// size: it changes only when they do. Saving joins the parts again (`joined`): the file keeps
/// one row.
///
/// Rows of nested tables, rows inside a row span and rows with an exact height aren't split.
enum TableRowSplitter {

    /// A replacement of one table's text.
    struct Change {
        let range: NSRange
        let replacement: NSAttributedString
        /// Maps a location in the text before the change to one after it.
        let map: (Int) -> Int
    }

    /// `text` with every split row joined again (for saving).
    static func joined(_ text: NSAttributedString) -> NSAttributedString {
        let full = NSRange(location: 0, length: text.length)
        let changes = self.changes(in: text, range: full, pageSize: nil, makeLayoutManager: { NSLayoutManager() })
        guard !changes.isEmpty else { return text }
        let result = NSMutableAttributedString(attributedString: text)
        for c in changes.reversed() { result.replaceCharacters(in: c.range, with: c.replacement) }
        return result
    }

    /// The changes that split the rows (around `range`) taller than `pageSize.height` and join the
    /// parts of rows that are no longer that tall. With a nil `pageSize`, every split row is joined.
    /// In text order; apply them from the last one.
    static func changes(in text: NSAttributedString, range: NSRange, pageSize: NSSize?,
                        makeLayoutManager: () -> NSLayoutManager) -> [Change] {
        guard text.length > 0 else { return [] }
        // The paragraphs touching the range (an edit at a cell's end touches the cell).
        let start = max(0, range.location - 1)
        let end = min(text.length, NSMaxRange(range) + 1)
        let scan = NSRange(location: start, length: max(0, end - start))
        var changes: [Change] = []
        var done = Set<ObjectIdentifier>()
        var measurer: Measurer?
        text.enumerateAttribute(.paragraphStyle, in: scan, options: []) { value, run, _ in
            guard let cell = (value as? NSParagraphStyle)?.textBlocks.first as? NSTextTableBlock,
                  done.insert(ObjectIdentifier(cell.table)).inserted else { return }
            let tableRange = text.range(of: cell.table, at: run.location)
            guard tableRange.length > 0 else { return }
            let rows = parseRows(text, table: cell.table, range: tableRange)
            var groups = groupRows(rows)
            var any = false
            let everything = range.location == 0 && range.length >= text.length
            for i in groups.indices where groups[i].eligible {
                if let pageSize {
                    // Rows away from the edit keep their split (unless the whole text is checked).
                    guard everything || NSIntersectionRange(groups[i].range, scan).length > 0 else { continue }
                    join(&groups[i], in: text)
                    if measurer == nil { measurer = Measurer(width: pageSize.width, makeLayoutManager: makeLayoutManager) }
                    groups[i].wanted = measurer!.split(groups[i].cells, height: pageSize.height - 2)
                } else {
                    guard groups[i].rows.count > 1 else { continue }
                    join(&groups[i], in: text)
                    groups[i].wanted = groups[i].cells.map { _ in [0] }
                }
                if groups[i].wanted != groups[i].current { any = true }
            }
            guard any else { return }
            changes.append(rebuild(text, range: tableRange, groups: groups))
        }
        return changes
    }

    // MARK: Rows

    private struct Cell {
        var block: NSTextTableBlock
        var range: NSRange
    }

    private struct Row {
        var index: Int
        var cells: [Cell]
        var range: NSRange
        /// Nested tables, a row span or an exact height: never split or joined.
        var fixed: Bool
        var isContinuation: Bool { cells.allSatisfy { $0.block is KtavContinuationCellBlock } }
    }

    /// One cell of a row with its continuations joined.
    private struct LogicalCell {
        var block: NSTextTableBlock
        var text: NSMutableAttributedString
        /// Where the text of the cells in the table came from: (range in the table's text, offset here).
        var pieces: [(range: NSRange, offset: Int)] = []
    }

    /// A row and its continuation rows.
    private struct Group {
        var rows: [Row]
        var eligible: Bool
        var cells: [LogicalCell] = []
        /// Per cell, the offset (in its joined text) where each part starts; nil: an empty part.
        var current: [[Int?]] = []
        var wanted: [[Int?]] = []
        var range: NSRange {
            NSUnionRange(rows.first!.range, rows.last!.range)
        }
    }

    private static func isBreak(_ c: unichar) -> Bool { KtavLayoutManager.isParagraphBreak(c) }

    private static func parseRows(_ text: NSAttributedString, table: NSTextTable, range: NSRange) -> [Row] {
        let ns = text.string as NSString
        var cells: [Cell] = []
        var fixedBlocks = Set<ObjectIdentifier>()
        var p = range.location
        while p < NSMaxRange(range) {
            let para = NSIntersectionRange(ns.paragraphRange(for: NSRange(location: p, length: 0)), range)
            guard para.length > 0 else { break }
            let blocks = (text.attribute(.paragraphStyle, at: p, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks ?? []
            if let b = blocks.first as? NSTextTableBlock, b.table === table {
                if blocks.dropFirst().contains(where: { $0 is NSTextTableBlock }) { fixedBlocks.insert(ObjectIdentifier(b)) }
                if let last = cells.last, last.block === b, NSMaxRange(last.range) == para.location {
                    cells[cells.count - 1].range.length += para.length
                } else {
                    cells.append(Cell(block: b, range: para))
                }
            }
            p = NSMaxRange(para)
        }
        // Rows covered by a row span.
        var spanned = Set<Int>()
        for c in cells where c.block.rowSpan > 1 {
            for r in c.block.startingRow..<(c.block.startingRow + c.block.rowSpan) { spanned.insert(r) }
        }
        var rows: [Row] = []
        for c in cells {
            let b = c.block
            let fixed = fixedBlocks.contains(ObjectIdentifier(b)) || spanned.contains(b.startingRow)
                || b.value(for: .height) > 0 || b.value(for: .maximumHeight) > 0
            if let last = rows.last, last.index == b.startingRow {
                rows[rows.count - 1].cells.append(c)
                rows[rows.count - 1].range = NSUnionRange(last.range, c.range)
                rows[rows.count - 1].fixed = last.fixed || fixed
            } else {
                rows.append(Row(index: b.startingRow, cells: [c], range: c.range, fixed: fixed))
            }
        }
        return rows
    }

    private static func groupRows(_ rows: [Row]) -> [Group] {
        var groups: [Group] = []
        for row in rows {
            if row.isContinuation, var last = groups.popLast(), last.rows.last!.index + 1 == row.index {
                last.rows.append(row)
                groups.append(last)
            } else {
                groups.append(Group(rows: [row], eligible: true))
            }
        }
        for i in groups.indices {
            groups[i].eligible = !groups[i].rows.contains { $0.fixed }
        }
        return groups
    }

    /// Joins the parts of each cell of `group` (its `cells` and `current`).
    private static func join(_ group: inout Group, in text: NSAttributedString) {
        let ns = text.string as NSString
        for base in group.rows[0].cells {
            var cell = LogicalCell(block: base.block, text: NSMutableAttributedString())
            var starts: [Int?] = []
            for (k, row) in group.rows.enumerated() {
                guard let part = k == 0 ? base : row.cells.first(where: { $0.block.startingColumn == base.block.startingColumn }) else {
                    starts.append(nil)
                    continue
                }
                if k > 0, part.range.length == 1, isBreak(ns.character(at: part.range.location)),
                   text.attribute(.ktavRowSplit, at: part.range.location, effectiveRange: nil) != nil {
                    // An empty part.
                    cell.pieces.append((part.range, cell.text.length))
                    starts.append(nil)
                    continue
                }
                let piece = NSMutableAttributedString(attributedString: text.attributedSubstring(from: part.range))
                let joined = cell.text.mutableString
                if k > 0, joined.length > 0, isBreak(joined.character(at: joined.length - 1)),
                   cell.text.attribute(.ktavRowSplit, at: joined.length - 1, effectiveRange: nil) != nil {
                    // The paragraph broken between the parts: one paragraph again, formatted as
                    // its first part.
                    let first = joined.paragraphRange(for: NSRange(location: joined.length - 1, length: 0)).location
                    let attrs = cell.text.attributes(at: first, effectiveRange: nil)
                    cell.text.deleteCharacters(in: NSRange(location: joined.length - 1, length: 1))
                    let firstOfPiece = piece.mutableString.paragraphRange(for: NSRange(location: 0, length: 0))
                    for key in EditorTextView.paragraphKeys {
                        if let v = attrs[key] {
                            piece.addAttribute(key, value: v, range: firstOfPiece)
                        } else {
                            piece.removeAttribute(key, range: firstOfPiece)
                        }
                    }
                }
                starts.append(cell.text.length)
                cell.pieces.append((part.range, cell.text.length))
                cell.text.append(piece)
            }
            EditorTextView.retarget(cell.text, depth: 0, to: base.block)
            group.cells.append(cell)
            group.current.append(starts)
        }
    }

    // MARK: Measuring

    /// Lays rows out in one endless column of the page's width.
    private final class Measurer {
        let storage = NSTextStorage()
        let layoutManager: NSLayoutManager
        let container: NSTextContainer

        init(width: CGFloat, makeLayoutManager: () -> NSLayoutManager) {
            layoutManager = makeLayoutManager()
            layoutManager.allowsNonContiguousLayout = false
            container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)
            storage.addLayoutManager(layoutManager)
        }

        /// Where each cell's parts start so that no part is taller than `height`.
        func split(_ cells: [LogicalCell], height: CGFloat) -> [[Int?]] {
            let row = NSMutableAttributedString()
            var offsets: [Int] = []
            for c in cells {
                offsets.append(row.length)
                row.append(c.text)
            }
            storage.setAttributedString(row)
            layoutManager.ensureLayout(for: container)

            struct Line { var minY: CGFloat; var maxY: CGFloat; var start: Int }
            var lines: [[Line]] = []
            var top = CGFloat.greatestFiniteMagnitude
            for (i, c) in cells.enumerated() {
                let chars = NSRange(location: offsets[i], length: c.text.length)
                let glyphs = layoutManager.glyphRange(forCharacterRange: chars, actualCharacterRange: nil)
                var cellLines: [Line] = []
                if glyphs.length > 0 {
                    top = min(top, layoutManager.boundsRect(for: c.block, glyphRange: glyphs).minY)
                    layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in
                        let start = self.layoutManager.characterIndexForGlyph(at: range.location) - offsets[i]
                        cellLines.append(Line(minY: rect.minY, maxY: rect.maxY, start: start))
                    }
                }
                lines.append(cellLines)
            }
            guard top < .greatestFiniteMagnitude else { return cells.map { _ in [0] } }

            var parts: [[Int]] = []
            for (i, c) in cells.enumerated() {
                let ns = c.text.mutableString
                let topInset = TableRowSplitter.inset(c.block, .minY)
                let bottomInset = TableRowSplitter.inset(c.block, .maxY)
                var starts = [0]
                var partTop = top
                for line in lines[i] {
                    // A line that doesn't fit starts the next part (a part holds at least one line).
                    if line.maxY + bottomInset - partTop > height, line.start > starts.last!, line.start < ns.length {
                        starts.append(line.start)
                        partTop = line.minY - topInset
                    }
                }
                parts.append(starts)
            }
            let count = parts.map(\.count).max() ?? 1
            return parts.map { starts in starts.map { Optional($0) } + Array(repeating: nil, count: count - starts.count) }
        }
    }

    /// Margin, border and padding of `block` at `edge`.
    private static func inset(_ block: NSTextBlock, _ edge: NSRectEdge) -> CGFloat {
        var total: CGFloat = 0
        for layer in [NSTextBlock.Layer.margin, .border, .padding] where block.widthValueType(for: layer, edge: edge) == .absoluteValueType {
            total += block.width(for: layer, edge: edge)
        }
        return total
    }

    // MARK: Rebuilding

    /// The table's text with each group split as `wanted` (or as it is), rows renumbered.
    private static func rebuild(_ text: NSAttributedString, range: NSRange, groups: [Group]) -> Change {
        let result = NSMutableAttributedString()
        // Location mapping: (old range, unit, offset) → (unit, offset, length, new location).
        var old: [(range: NSRange, unit: Int, offset: Int)] = []
        var new: [(unit: Int, offset: Int, length: Int, location: Int)] = []
        var unit = 0
        var shift = 0
        var renumbered: [ObjectIdentifier: NSTextTableBlock] = [:]

        func block(like source: NSTextTableBlock, row: Int, continuation: Bool) -> NSTextTableBlock {
            if !continuation, source.startingRow == row, !(source is KtavContinuationCellBlock) { return source }
            let b = continuation
                ? KtavContinuationCellBlock(table: source.table, startingRow: row, rowSpan: max(1, source.rowSpan),
                                            startingColumn: source.startingColumn, columnSpan: max(1, source.columnSpan))
                : NSTextTableBlock(table: source.table, startingRow: row, rowSpan: max(1, source.rowSpan),
                                   startingColumn: source.startingColumn, columnSpan: max(1, source.columnSpan))
            EditorTextView.copyBlockFormatting(from: source, to: b)
            if continuation { b.setValue(0, type: .absoluteValueType, for: .minimumHeight) }
            return b
        }

        var previousEnd = range.location
        for var group in groups {
            // Text between rows (none in practice) stays.
            if group.range.location > previousEnd {
                let gap = NSRange(location: previousEnd, length: group.range.location - previousEnd)
                old.append((gap, unit, 0)); new.append((unit, 0, gap.length, range.location + result.length)); unit += 1
                result.append(text.attributedSubstring(from: gap))
            }
            previousEnd = NSMaxRange(group.range)
            if !group.eligible || group.wanted.isEmpty || (group.wanted == group.current && shift == 0) {
                // As it is, renumbered.
                for row in group.rows {
                    for cell in row.cells {
                        let content = NSMutableAttributedString(attributedString: text.attributedSubstring(from: cell.range))
                        if shift != 0 {
                            let key = ObjectIdentifier(cell.block)
                            let b = renumbered[key] ?? block(like: cell.block, row: cell.block.startingRow + shift,
                                                             continuation: cell.block is KtavContinuationCellBlock)
                            renumbered[key] = b
                            EditorTextView.retarget(content, depth: 0, to: b)
                        }
                        old.append((cell.range, unit, 0)); new.append((unit, 0, cell.range.length, range.location + result.length)); unit += 1
                        result.append(content)
                    }
                }
                continue
            }
            if group.cells.isEmpty { join(&group, in: text) }
            let firstRow = group.rows[0].index + shift
            let partCount = group.wanted.map(\.count).max() ?? 1
            let cellUnits = group.cells.indices.map { unit + $0 }
            for (i, cell) in group.cells.enumerated() {
                for piece in cell.pieces { old.append((piece.range, cellUnits[i], piece.offset)) }
            }
            unit += group.cells.count
            for k in 0..<partCount {
                for (i, cell) in group.cells.enumerated() {
                    let b = block(like: cell.block, row: firstRow + k, continuation: k > 0)
                    let starts = group.wanted[i]
                    let content: NSMutableAttributedString
                    let ns = cell.text.mutableString
                    if k < starts.count, let s = starts[k] {
                        let e = starts[(k + 1)...].compactMap { $0 }.first ?? ns.length
                        content = NSMutableAttributedString(attributedString: cell.text.attributedSubstring(from: NSRange(location: s, length: e - s)))
                        new.append((cellUnits[i], s, e - s, range.location + result.length))
                        if s > 0, !isBreak(ns.character(at: s - 1)) {
                            // The rest of a paragraph broken between lines: no first-line indent,
                            // space before or list marker of its own.
                            let first = content.mutableString.paragraphRange(for: NSRange(location: 0, length: 0))
                            if let ps = content.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle {
                                let m = EditorTextView.mutableStyle(ps)
                                m.firstLineHeadIndent = m.headIndent
                                m.paragraphSpacingBefore = 0
                                content.addAttribute(.paragraphStyle, value: m.copy(), range: first)
                            }
                            content.removeAttribute(.ktavList, range: first)
                        }
                        if e < ns.length, !isBreak(ns.character(at: e - 1)) {
                            var attrs = cell.text.attributes(at: e - 1, effectiveRange: nil)
                            for key in [NSAttributedString.Key.attachment, .link, .ktavNote, .ktavField, .ktavComplexField, .ktavImageInfo, .toolTip] {
                                attrs[key] = nil
                            }
                            attrs[.ktavRowSplit] = true
                            content.append(NSAttributedString(string: "\n", attributes: attrs))
                        }
                    } else {
                        // An empty part: a marked empty paragraph like the cell's last one.
                        var attrs = cell.text.length > 0 ? cell.text.attributes(at: cell.text.length - 1, effectiveRange: nil) : [:]
                        for key in [NSAttributedString.Key.attachment, .link, .ktavNote, .ktavField, .ktavComplexField, .ktavImageInfo,
                                    .toolTip, .ktavList] {
                            attrs[key] = nil
                        }
                        attrs[.ktavRowSplit] = true
                        content = NSMutableAttributedString(string: "\n", attributes: attrs)
                    }
                    EditorTextView.retarget(content, depth: 0, to: b)
                    result.append(content)
                }
            }
            shift += partCount - group.rows.count
        }
        if NSMaxRange(range) > previousEnd {
            let gap = NSRange(location: previousEnd, length: NSMaxRange(range) - previousEnd)
            old.append((gap, unit, 0)); new.append((unit, 0, gap.length, range.location + result.length))
            result.append(text.attributedSubstring(from: gap))
        }

        let delta = result.length - range.length
        let tableEnd = NSMaxRange(range)
        let map: (Int) -> Int = { i in
            if i < range.location { return i }
            if i >= tableEnd { return i + delta }
            guard let o = old.first(where: { NSLocationInRange(i, $0.range) }) else { return range.location }
            let offset = o.offset + (i - o.range.location)
            let spans = new.filter { $0.unit == o.unit }
            if let s = spans.first(where: { offset >= $0.offset && offset < $0.offset + $0.length }) {
                return s.location + (offset - s.offset)
            }
            // The end of the cell's text (or a removed paragraph break at a part's end).
            if let s = spans.last(where: { $0.offset <= offset }) { return s.location + min(s.length, offset - s.offset) }
            return range.location
        }
        return Change(range: range, replacement: result, map: map)
    }
}
