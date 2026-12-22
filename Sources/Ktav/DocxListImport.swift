import AppKit
import KtavCore

/// Reconcile the numbering metadata with the actual text AppKit imported. Native Word lists
/// are converted into the editor's established tab-marker-tab format, so all existing editing
/// actions (renumbering, Return, Backspace, undo) keep working. Never replace body text based
/// solely on an XML position when the importer has changed paragraph boundaries.
enum DocxListImport {
    /// AppKit drops DOCX grid widths from imported NSTextTableBlocks. Only map when
    /// the complete table count and all column counts match; never guess by position
    /// after a table has been dropped or split by the importer.
    static func restoreTableGrids(in text: NSAttributedString, grids: [[Double]]) {
        guard !grids.isEmpty, text.length > 0 else { return }
        var tables: [NSTextTable] = []
        var blocks: [[NSTextTableBlock]] = []
        var indices: [ObjectIdentifier: Int] = [:]
        var seen = Set<ObjectIdentifier>()
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let block = (value as? NSParagraphStyle)?.textBlocks.first as? NSTextTableBlock,
                  seen.insert(ObjectIdentifier(block)).inserted else { return }
            let key = ObjectIdentifier(block.table)
            if let index = indices[key] { blocks[index].append(block) }
            else { indices[key] = tables.count; tables.append(block.table); blocks.append([block]) }
        }
        guard grids.count == tables.count,
              zip(grids, tables).allSatisfy({ $0.0.isEmpty || $0.0.count == $0.1.numberOfColumns }) else { return }
        for (grid, tableBlocks) in zip(grids, blocks) {
            let total = grid.reduce(0, +)
            guard total.isFinite, total > 0, grid.allSatisfy({ $0 > 0 }) else { continue }
            for block in tableBlocks {
                let col = block.startingColumn, span = block.columnSpan
                guard col >= 0, span > 0, col < grid.count, span <= grid.count - col else { continue }
                block.setValue(100 * grid[col..<(col + span)].reduce(0, +) / total, type: .percentageValueType, for: .width)
            }
        }
    }

    static func restore(in text: NSAttributedString, paragraphs: [DocxNumberingReader.Paragraph]) -> NSAttributedString {
        guard paragraphs.contains(where: { $0.item != nil || !$0.links.isEmpty }), text.length > 0 else { return text }
        let ns = text.string as NSString
        struct Imported {
            let range: NSRange
            let raw: String
            let body: String
            let markerLength: Int
            let nativeList: Bool
        }
        var imported: [Imported] = []
        var position = 0
        while position < ns.length {
            let range = ns.paragraphRange(for: NSRange(location: position, length: 0))
            var end = NSMaxRange(range)
            while end > range.location, [0x0A, 0x0D, 0x2029].contains(ns.character(at: end - 1)) { end -= 1 }
            let raw = ns.substring(with: NSRange(location: range.location, length: end - range.location))
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let native = !(style?.textLists.isEmpty ?? true)
            // The old importer sometimes writes generated markers into text, so only strip a
            // recognized marker when AppKit has marked the paragraph as a native list.
            let markerLength = native ? (ListMarker.parse(raw)?.prefixUTF16Length ?? 0) : 0
            let body = (raw as NSString).substring(from: markerLength)
            imported.append(Imported(range: range, raw: raw, body: body, markerLength: markerLength, nativeList: native))
            position = NSMaxRange(range)
            if range.length == 0 { break }
        }

        // First prefer an exact sequence match, including duplicate or empty numbered items.
        // Ignore only empty non-list paragraphs (AppKit may append or remove a final blank line).
        let source = paragraphs.filter { !$0.text.isEmpty || $0.item != nil }
        let targetIndices = imported.indices.filter { !imported[$0].body.isEmpty || imported[$0].nativeList }
        var matches: [(Int, DocxNumberingReader.Paragraph)] = []
        if source.count == targetIndices.count, zip(source, targetIndices).allSatisfy({ ($0.0.text == imported[$0.1].raw || $0.0.text == imported[$0.1].body) }) {
            matches = zip(targetIndices, source).filter { $0.1.item != nil || !$0.1.links.isEmpty }
        } else {
            // Images, tables and fields can split or merge paragraphs. Restore only exact,
            // unique matches. Require native list evidence before restoring a marker.
            let sourceByText = Dictionary(grouping: source, by: \.text)
            let targetByText = Dictionary(grouping: targetIndices, by: { imported[$0].body })
            for (body, candidates) in sourceByText where !body.isEmpty && candidates.count == 1 {
                guard let candidate = candidates.first, candidate.item != nil || !candidate.links.isEmpty,
                      let targets = targetByText[body], targets.count == 1,
                      let index = targets.first, candidate.item == nil || imported[index].nativeList else { continue }
                matches.append((index, candidate))
            }
        }
        let result = NSMutableAttributedString(attributedString: text)
        for (index, candidate) in matches.sorted(by: { $0.0 > $1.0 }) {
            let original = imported[index]
            let markerLength = candidate.text == original.raw ? 0 : original.markerLength
            // Use UTF-16 identity, since canonically equivalent strings can have
            // different offsets. Never attach an imported URL to different text.
            let body = markerLength == 0 ? original.raw : original.body
            if candidate.text.utf16.elementsEqual(body.utf16) {
                for link in candidate.links where NSMaxRange(link.range) <= body.utf16.count {
                    let range = NSRange(location: original.range.location + markerLength + link.range.location,
                                        length: link.range.length)
                    result.addAttribute(.link, value: link.url, range: range)
                }
            }
            guard let item = candidate.item else { continue }
            let attrs = text.attributes(at: original.range.location, effectiveRange: nil)
            let base = (attrs[.paragraphStyle] as? NSParagraphStyle) ?? NSParagraphStyle.default
            let style = EditorTextView.listParagraphStyle(from: base, inList: true, level: item.level).mutableCopy() as! NSMutableParagraphStyle
            if let rtl = candidate.isRTL { style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight }
            var prefixAttributes = attrs
            prefixAttributes[.paragraphStyle] = style
            prefixAttributes.removeValue(forKey: .link)
            prefixAttributes.removeValue(forKey: .attachment)
            let prefix = NSAttributedString(string: item.prefix, attributes: prefixAttributes)
            result.replaceCharacters(in: NSRange(location: original.range.location, length: markerLength), with: prefix)
            let newRange = NSRange(location: original.range.location, length: original.range.length - markerLength + prefix.length)
            result.addAttribute(.paragraphStyle, value: style, range: newRange)
        }
        return result
    }
}
