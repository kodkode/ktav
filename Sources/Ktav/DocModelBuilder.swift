import AppKit
import KtavCore

/// Converts the editor's attributed string into the platform-neutral `DocModel` consumed by
/// `DocxWriter`.
enum DocModelBuilder {

    static func build(from text: NSAttributedString, geometry: PageGeometry, headerFooter: HeaderFooterSettings,
                      defaultFontFamily: String, defaultFontSize: Double) -> DocModel {
        var model = DocModel()
        model.page = geometry
        model.headerFooter = headerFooter
        model.defaultFontFamily = defaultFontFamily
        model.defaultFontSize = defaultFontSize

        let ns = text.string as NSString
        let length = ns.length
        let contentWidth = geometry.contentWidth
        var table: TableAccumulator?
        var lastWasTableCell = false

        func flushTable() {
            if let t = table { model.blocks.append(.table(t.make(contentWidth: contentWidth))) }
            table = nil
        }

        var location = 0
        while location < length {
            let enclosing = ns.paragraphRange(for: NSRange(location: location, length: 0))
            var end = NSMaxRange(enclosing)
            while end > enclosing.location {
                let c = ns.character(at: end - 1)
                if c == 0x0A || c == 0x0D || c == 0x2029 { end -= 1 } else { break }
            }
            let content = NSRange(location: enclosing.location, length: end - enclosing.location)
            let ps = text.attribute(.paragraphStyle, at: enclosing.location, effectiveRange: nil) as? NSParagraphStyle
            let paragraph = makeParagraph(text, range: content, style: ps, contentWidth: contentWidth)

            if let block = ps?.textBlocks.first as? NSTextTableBlock {
                if table?.table !== block.table { flushTable(); table = TableAccumulator(table: block.table) }
                table?.add(block: block, paragraph: paragraph)
                lastWasTableCell = true
            } else {
                flushTable()
                model.blocks.append(.paragraph(paragraph))
                lastWasTableCell = false
            }
            location = NSMaxRange(enclosing)
            if enclosing.length == 0 { break }
        }
        flushTable()

        // A trailing paragraph break means there is one more (empty) paragraph, as in the editor.
        if length == 0 {
            model.blocks.append(.paragraph(emptyParagraph()))
        } else {
            let last = ns.character(at: length - 1)
            if (last == 0x0A || last == 0x0D || last == 0x2029) && !lastWasTableCell {
                var p = emptyParagraph()
                if let ps = text.attribute(.paragraphStyle, at: length - 1, effectiveRange: nil) as? NSParagraphStyle {
                    p.isRTL = ps.baseWritingDirection == .rightToLeft
                }
                model.blocks.append(.paragraph(p))
            }
        }

        let ratio = BidiDetector.rtlRatio(text.string)
        model.rtlSection = ratio > 0.5
        return model
    }

    static func emptyParagraph() -> DocParagraph {
        var p = DocParagraph()
        p.isRTL = TextDefaults.defaultWritingDirection == .rightToLeft
        p.spaceAfter = StyleCatalog.normal.spaceAfter
        p.lineHeightMultiple = StyleCatalog.normal.lineHeightMultiple
        return p
    }

    static func makeParagraph(_ text: NSAttributedString, range: NSRange, style ps: NSParagraphStyle?, contentWidth: Double) -> DocParagraph {
        let ns = text.string as NSString
        let plain = ns.substring(with: range)
        var p = DocParagraph()
        var textRange = range
        // Only interpret the literal tab-marker-tab form when the paragraph has the list
        // layout Ktav uses (or AppKit identifies it as a list). A normal tabular paragraph
        // beginning with a number must not silently lose text.
        let listLayout = ps.map { $0.headIndent > $0.firstLineHeadIndent && $0.tabStops.count >= 2 } ?? false
        if let parsed = ListMarker.parse(plain), parsed.index <= 1_000_000,
           listLayout || !(ps?.textLists.isEmpty ?? true) {
            let marker = String(plain.dropFirst().prefix(while: { $0 != "\t" }))
            p.listItem = DocListItem(kind: parsed.kind, index: parsed.index, bullet: marker, level: EditorTextView.listLevel(ps))
            textRange = NSRange(location: range.location + parsed.prefixUTF16Length, length: range.length - parsed.prefixUTF16Length)
        } else if let list = ps?.textLists.last, range.length > 0 {
            // AppKit stores modern list markers out of band (including pasted/picked lists).
            // Keep their visible markers when the format isn't supported natively by Ktav.
            let itemNumber = text.itemNumber(in: list, at: range.location)
            let index = itemNumber > 0 ? itemNumber : max(1, list.startingItemNumber)
            let marker = list.marker(forItemNumber: index)
            if ps?.textLists.count == 1, let parsed = ListMarker.parse("\t" + marker + "\t"), parsed.index <= 1_000_000 {
                p.listItem = DocListItem(kind: parsed.kind, index: parsed.index, bullet: marker)
            } else if !marker.isEmpty {
                var run = DocRun("\t" + marker + "\t")
                apply(text.attributes(at: range.location, effectiveRange: nil), to: &run)
                p.runs.append(run)
            }
        }

        switch ps?.baseWritingDirection ?? .natural {
        case .rightToLeft: p.isRTL = true
        case .leftToRight: p.isRTL = false
        default:
            switch BidiDetector.firstStrongDirection(ns.substring(with: textRange)) {
            case .rightToLeft: p.isRTL = true
            case .leftToRight: p.isRTL = false
            case .neutral: p.isRTL = NSParagraphStyle.defaultWritingDirection(forLanguage: nil) == .rightToLeft
            }
        }

        if let ps {
            switch ps.alignment {
            // Alignment at the paragraph's own start edge is written as "natural" (no w:jc): it
            // means the same everywhere, including Apple's importer, which might read jc
            // left/right visually rather than logically in right-to-left paragraphs.
            case .left: p.alignment = p.isRTL ? .end : .natural
            case .right: p.alignment = p.isRTL ? .natural : .end
            case .center: p.alignment = .center
            case .justified: p.alignment = .justify
            default: p.alignment = .natural
            }
            p.spaceBefore = Double(ps.paragraphSpacingBefore)
            p.spaceAfter = Double(ps.paragraphSpacing)
            p.lineHeightMultiple = ps.lineHeightMultiple > 0 ? Double(ps.lineHeightMultiple) : 1
            p.startIndent = Double(ps.headIndent)
            p.firstLineIndent = Double(ps.firstLineHeadIndent - ps.headIndent)
            if ps.tailIndent < 0 { p.endIndent = Double(-ps.tailIndent) }
            else if ps.tailIndent > 0 { p.endIndent = max(0, contentWidth - Double(ps.tailIndent)) }
            if !ps.tabStops.isEmpty && ps.tabStops != NSParagraphStyle.default.tabStops {
                p.tabStops = ps.tabStops.map { tab -> DocTabStop in
                    let kind: DocTabStop.Kind
                    if tab.options[.columnTerminators] != nil {
                        kind = .decimal
                    } else {
                        switch tab.alignment {
                        case .center: kind = .center
                        case .right: kind = p.isRTL ? .start : .end
                        case .left: kind = p.isRTL ? .end : .start
                        default: kind = .start
                        }
                    }
                    return DocTabStop(position: Double(tab.location), kind: kind)
                }
            }
            if ps.headerLevel > 0, let s = StyleCatalog.style(headingLevel: ps.headerLevel) { p.styleId = s.id }
        } else {
            p.spaceAfter = StyleCatalog.normal.spaceAfter
            p.lineHeightMultiple = StyleCatalog.normal.lineHeightMultiple
        }

        guard range.length > 0 else { return p }
        if let sid = text.attribute(.ktavStyle, at: range.location, effectiveRange: nil) as? String,
           sid != "Normal", sid == "KtavContents" || StyleCatalog.style(id: sid) != nil {
            p.styleId = sid
        }

        text.enumerateAttributes(in: textRange, options: []) { attrs, r, _ in
            if let attachment = attrs[.attachment] as? NSTextAttachment {
                if let img = image(from: attachment, maxWidth: contentWidth) {
                    var run = DocRun(image: img)
                    apply(attrs, to: &run)
                    // AppKit can coalesce copies of the same attachment into one run.
                    for _ in 0..<r.length { p.runs.append(run) }
                }
                return
            }
            if let body = attrs[.ktavNote] as? String {
                for character in ns.substring(with: r) {
                    var run = DocRun(String(character))
                    apply(attrs, to: &run)
                    if character == "†" || character == "‡" {
                        run.link = nil
                        run.note = DocNote(kind: character == "†" ? .footnote : .endnote, text: body)
                    }
                    p.runs.append(run)
                }
                return
            }
            var run = DocRun(ns.substring(with: r))
            apply(attrs, to: &run)
            if let last = p.runs.last, case .text(let prev) = last.content, last.sameFormatting(as: run),
               case .text(let cur) = run.content {
                p.runs[p.runs.count - 1].content = .text(prev + cur)
            } else {
                p.runs.append(run)
            }
        }
        return p
    }

    static func apply(_ attrs: [NSAttributedString.Key: Any], to run: inout DocRun) {
        if let f = attrs[.font] as? NSFont {
            var family = f.familyName ?? "Arial"
            if family.hasPrefix(".") { family = "Helvetica Neue" }   // system UI font
            run.fontFamily = family
            run.fontSize = Double(f.pointSize)
            let traits = NSFontManager.shared.traits(of: f)
            run.bold = traits.contains(.boldFontMask)
            run.italic = traits.contains(.italicFontMask)
        }
        if let u = attrs[.underlineStyle] as? Int, u != 0 { run.underline = true }
        if let s = attrs[.strikethroughStyle] as? Int, s != 0 { run.strikethrough = true }
        if let c = attrs[.foregroundColor] as? NSColor, let hex = c.hexString {
            // Explicit black matters when a heading style supplies a different color.
            run.colorHex = hex
        }
        if let c = attrs[.backgroundColor] as? NSColor, let hex = c.hexString,
           let rgb = HexColor(hex: hex), !rgb.isNearWhite {
            run.highlightHex = hex
        }
        if let s = attrs[.superscript] as? Int, s != 0 {
            run.verticalAlign = s > 0 ? 1 : -1
        } else if let b = attrs[.baselineOffset] as? Double, abs(b) > 0.5 {
            run.verticalAlign = b > 0 ? 1 : -1
        }
        if let link = attrs[.link] {
            if let url = link as? URL {
                run.link = url.absoluteString
            } else if let s = link as? String {
                // Links typed as plain text may contain spaces or Hebrew: percent-encode those.
                if URL(string: s) == nil,
                   let encoded = s.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn: "#%"))) {
                    run.link = encoded
                } else {
                    run.link = s
                }
            }
        }
    }

    // MARK: Images

    /// Encoded images are cached per attachment: autosave runs often and re-encoding is slow.
    private static let imageCache = NSMapTable<NSTextAttachment, CachedImage>.weakToStrongObjects()

    private final class CachedImage: NSObject {
        let image: DocImage
        init(_ image: DocImage) { self.image = image }
    }

    static func image(from attachment: NSTextAttachment, maxWidth: Double) -> DocImage? {
        var data = attachment.fileWrapper?.regularFileContents
        let cellImage = (attachment.attachmentCell as? NSTextAttachmentCell)?.image
        let image: NSImage? = cellImage ?? attachment.image ?? data.flatMap { NSImage(data: $0) }

        var size = attachment.attachmentCell?.cellSize() ?? .zero
        if size.width < 1 || size.height < 1 { size = attachment.bounds.size }
        if size.width < 1 || size.height < 1 { size = image?.size ?? .zero }
        guard size.width >= 1, size.height >= 1 else { return nil }
        var w = Double(size.width), h = Double(size.height)
        if w > maxWidth { h = h * maxWidth / w; w = maxWidth }

        if let cached = imageCache.object(forKey: attachment),
           cached.image.widthPoints == w, cached.image.heightPoints == h {
            return cached.image
        }
        let ext: String
        if let d = data, let kind = sniff(d) {
            ext = kind                       // PNG / JPEG / GIF go into the file unchanged
        } else if let encoded = encodeForWord(image: image, sourceData: data, displaySize: NSSize(width: w, height: h)) {
            data = encoded.data              // HEIC, TIFF, PDF, BMP, WebP… are converted
            ext = encoded.ext
        } else {
            return nil
        }
        guard let bytes = data else { return nil }
        let result = DocImage(data: bytes, fileExtension: ext, widthPoints: w, heightPoints: h)
        imageCache.setObject(CachedImage(result), forKey: attachment)
        return result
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
        guard pixelsWide > 0, pixelsHigh > 0,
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

/// Collects the paragraphs of one NSTextTable.
final class TableAccumulator {
    let table: NSTextTable
    private var cells: [(block: NSTextTableBlock, paragraphs: [DocParagraph])] = []

    init(table: NSTextTable) { self.table = table }

    func add(block: NSTextTableBlock, paragraph: DocParagraph) {
        if let i = cells.lastIndex(where: { $0.block === block }) {
            cells[i].paragraphs.append(paragraph)
        } else {
            cells.append((block, [paragraph]))
        }
    }

    func make(contentWidth: Double) -> DocTable {
        let docCells = cells.map { entry -> DocTableCell in
            var c = DocTableCell(row: entry.block.startingRow, column: entry.block.startingColumn,
                                 rowSpan: entry.block.rowSpan, columnSpan: entry.block.columnSpan,
                                 paragraphs: entry.paragraphs)
            if let bg = entry.block.backgroundColor?.hexString, let rgb = HexColor(hex: bg), !rgb.isNearWhite {
                c.backgroundHex = bg
            }
            return c
        }
        // Column order is kept left-to-right, matching how AppKit lays the table out on screen.
        var result = DocTable(numberOfColumns: max(1, table.numberOfColumns), cells: docCells, isRTL: false)
        // Prefer actual cell widths over an equal-width grid. Merged cells cannot
        // individually identify column sizes; use unmerged cells in another row.
        var widths = Array(repeating: 0.0, count: result.numberOfColumns)
        for entry in cells where entry.block.columnSpan == 1 {
            let col = entry.block.startingColumn
            guard widths.indices.contains(col) else { continue }
            let value = Double(entry.block.value(for: .width))
            let points = entry.block.valueType(for: .width) == .percentageValueType ? contentWidth * value / 100 : value
            if points.isFinite, points > 0 { widths[col] = max(widths[col], points) }
        }
        if widths.allSatisfy({ $0 > 0 }) { result.columnWeights = widths }
        return result
    }
}
