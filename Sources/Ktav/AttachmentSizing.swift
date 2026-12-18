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
        let width = CGFloat(geometry.contentWidth) - leading - trailing - 2
        let height = (CGFloat(geometry.contentHeight) - spacing) / lineMultiple - 8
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
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: scaled)
        if attachment.bounds.size != .zero { attachment.bounds = CGRect(origin: .zero, size: newSize) }
        return true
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
