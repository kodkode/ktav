import AppKit
import KtavCore

/// Keeps inline images small enough to fit on a page. TextKit can't place a line taller than a
/// page, so an oversized picture would otherwise disappear together with all text after it.
enum AttachmentSizing {

    /// The largest box an inline image may occupy in a paragraph with this style.
    static func maxSize(geometry: PageGeometry, paragraphStyle ps: NSParagraphStyle?) -> NSSize {
        let lineMultiple = max(1, ps?.lineHeightMultiple ?? 1)
        let spacing = (ps?.paragraphSpacing ?? 0) + (ps?.paragraphSpacingBefore ?? 0) + (ps?.lineSpacing ?? 0)
        let leading = max(ps?.headIndent ?? 0, ps?.firstLineHeadIndent ?? 0)
        let trailing = max(0, -(ps?.tailIndent ?? 0))
        // A paragraph border box (`[cell…, box]`) takes its lines and padding from the width.
        var box: CGFloat = 0
        if let block = ps.flatMap({ KtavParagraphBlock.box(in: $0.textBlocks) }) {
            for edge in [NSRectEdge.minX, .maxX] {
                for layer in [NSTextBlock.Layer.padding, .border, .margin]
                where block.widthValueType(for: layer, edge: edge) == .absoluteValueType {
                    box += max(0, block.width(for: layer, edge: edge))
                }
            }
        }
        // Every block around the paragraph (table cells, the border box) takes its padding, border
        // and margin from the page's height.
        var boxHeight: CGFloat = 0
        for block in ps?.textBlocks ?? [] {
            for edge in [NSRectEdge.minY, .maxY] {
                for layer in [NSTextBlock.Layer.padding, .border, .margin]
                where block.widthValueType(for: layer, edge: edge) == .absoluteValueType {
                    boxHeight += max(0, block.width(for: layer, edge: edge))
                }
            }
        }
        let width = CGFloat(geometry.contentWidth) - leading - trailing - box - 2
        let height = (CGFloat(geometry.contentHeight) - spacing - boxHeight) / lineMultiple - 8
        return NSSize(width: max(24, floor(width)), height: max(24, floor(height)))
    }

    /// Scales an image attachment down (never up) so it fits `maxSize`. Returns true if changed.
    @discardableResult
    static func fit(_ attachment: NSTextAttachment, within maxSize: NSSize) -> Bool {
        guard let cell = attachment.attachmentCell else { return false }
        let size = cell.cellSize()
        guard size.width > 0, size.height > 0,
              size.width > maxSize.width + 0.5 || size.height > maxSize.height + 0.5 else { return false }
        let image = (cell as? NSTextAttachmentCell)?.image
            ?? attachment.image
            ?? attachment.fileWrapper?.regularFileContents.flatMap { NSImage(data: $0) }
        guard let source = image else { return false }
        let scale = min(maxSize.width / size.width, maxSize.height / size.height)
        let newSize = NSSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        let scaled = (source.copy() as? NSImage) ?? source
        scaled.size = newSize
        let shownAtFileSize = automaticCells.contains(cell as AnyObject)
        let newCell = NSTextAttachmentCell(imageCell: scaled)
        attachment.attachmentCell = newCell
        if shownAtFileSize { automaticCells.add(newCell) }
        if attachment.bounds.size != .zero { attachment.bounds = CGRect(origin: .zero, size: newSize) }
        return true
    }

    // MARK: - The file's size

    /// The size of each Word picture in its file, and the cells that show such a picture at a size
    /// Ktav chose (the importer's, and those `fit` made from them). While a picture has one of
    /// these cells, saving writes the file's size, not the smaller size shown: a floating picture
    /// or one wider than the text column keeps its size in Word.
    private static let fileSizes = NSMapTable<NSTextAttachment, NSValue>.weakToStrongObjects()
    private static let automaticCells = NSHashTable<AnyObject>.weakObjects()

    /// Called by the importer once the attachment has its cell.
    static func rememberFileSize(_ size: NSSize, of attachment: NSTextAttachment) {
        guard let cell = attachment.attachmentCell else { return }
        fileSizes.setObject(NSValue(size: size), forKey: attachment)
        automaticCells.add(cell as AnyObject)
    }

    /// The size to save for `attachment` instead of its shown size, if any (see `fileSizes`).
    static func fileSize(of attachment: NSTextAttachment) -> NSSize? {
        guard let cell = attachment.attachmentCell, automaticCells.contains(cell as AnyObject),
              let size = fileSizes.object(forKey: attachment)?.sizeValue,
              size.width >= 1, size.height >= 1 else { return nil }
        return size
    }

    /// A gray box standing in for a picture Ktav can't draw (EMF/WMF…). The original bytes stay in
    /// the attachment's file wrapper and are saved unchanged. The image redraws at any size, so
    /// `fit` can scale it.
    static func placeholderImage(size: NSSize, label: String) -> NSImage {
        let s = NSSize(width: max(1, size.width), height: max(1, size.height))
        let image = NSImage(size: s, flipped: false) { rect in
            NSColor(calibratedWhite: 0.9, alpha: 1).setFill()
            rect.fill()
            NSColor(calibratedWhite: 0.68, alpha: 1).setStroke()
            let frame = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            frame.lineWidth = 1
            frame.stroke()
            let cross = NSBezierPath()
            cross.move(to: NSPoint(x: rect.minX, y: rect.minY))
            cross.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
            cross.move(to: NSPoint(x: rect.minX, y: rect.maxY))
            cross.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            cross.lineWidth = 0.5
            cross.stroke()
            if !label.isEmpty, rect.width > 30, rect.height > 16 {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: min(12, rect.height / 3)),
                    .foregroundColor: NSColor(calibratedWhite: 0.4, alpha: 1),
                ]
                let text = label as NSString
                let ts = text.size(withAttributes: attrs)
                let box = NSRect(x: rect.midX - ts.width / 2 - 4, y: rect.midY - ts.height / 2 - 1,
                                 width: ts.width + 8, height: ts.height + 2)
                NSColor(calibratedWhite: 0.9, alpha: 1).setFill()
                box.fill()
                text.draw(at: NSPoint(x: box.minX + 4, y: box.minY + 1), withAttributes: attrs)
            }
            return true
        }
        return image
    }

    /// The part of `image` a Word crop (`a:srcRect`, fractions of the picture cut away per side;
    /// negative = space added) leaves visible, drawn at `size`. Drawn on demand, so `fit` can
    /// scale it. Nil when the crop leaves nothing to show.
    static func croppedImage(_ image: NSImage, crop: DocImageCrop, size: NSSize) -> NSImage? {
        let l = crop.left, t = crop.top, r = crop.right, b = crop.bottom
        guard [l, t, r, b].allSatisfy({ $0.isFinite && abs($0) < 50 }) else { return nil }
        let visibleW = 1 - l - r, visibleH = 1 - t - b
        guard visibleW > 0.001, visibleH > 0.001, size.width >= 1, size.height >= 1 else { return nil }
        if abs(l) < 0.00001 && abs(t) < 0.00001 && abs(r) < 0.00001 && abs(b) < 0.00001 { return nil }
        let source = image
        return NSImage(size: size, flipped: false) { rect in
            // The whole picture, scaled so that its visible part fills `rect`.
            let w = rect.width / CGFloat(visibleW), h = rect.height / CGFloat(visibleH)
            let full = NSRect(x: rect.minX - CGFloat(l) * w, y: rect.minY - CGFloat(b) * h, width: w, height: h)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rect).addClip()
            source.draw(in: full, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
    }

    /// Fits every image attachment in `range`. Returns true if any changed.
    @discardableResult
    static func fitAll(in storage: NSAttributedString, range: NSRange, geometry: PageGeometry) -> Bool {
        let full = NSRange(location: 0, length: storage.length)
        let r = NSIntersectionRange(range, full)
        guard r.length > 0 else { return false }
        var changed = false
        storage.enumerateAttribute(.attachment, in: r, options: []) { value, sub, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let ps = storage.attribute(.paragraphStyle, at: sub.location, effectiveRange: nil) as? NSParagraphStyle
            if fit(attachment, within: maxSize(geometry: geometry, paragraphStyle: ps)) { changed = true }
        }
        return changed
    }
}
