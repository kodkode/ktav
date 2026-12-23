import AppKit

/// A page's text area. For text in a table, TextKit cuts the proposed line down to the space left
/// on the page before it asks the container, and so accepts a table row whose last line only
/// starts on the page: the line was cut off at the bottom, on screen and in print. This container
/// refuses such a line; TextKit then moves the row to the next page.
final class PageTextContainer: NSTextContainer {
    /// Table lines starting here or below are refused too. Set by `PagedTextEngine.paginateFully`
    /// when a line turned out taller than expected.
    var tableLimit = CGFloat.greatestFiniteMagnitude

    override var isSimpleRectangularTextContainer: Bool { false }

    override func lineFragmentRect(forProposedRect proposed: NSRect, at characterIndex: Int, writingDirection: NSWritingDirection,
                                   remaining: UnsafeMutablePointer<NSRect>?) -> NSRect {
        if (proposed.maxY > size.height - 1 || proposed.minY >= tableLimit),
           let needed = tableLineHeight(at: characterIndex),
           proposed.minY >= tableLimit || proposed.minY + needed > size.height + 0.5 {
            remaining?.pointee = .zero
            return .zero
        }
        return super.lineFragmentRect(forProposedRect: proposed, at: characterIndex, writingDirection: writingDirection, remaining: remaining)
    }

    /// The least height of the line at `index` with its cell's bottom edge; nil outside tables.
    /// Never more than the real height, or a row that just fits a page would be refused. Also nil
    /// for a line taller than a page: refused everywhere, it would disappear instead of being cut.
    private func tableLineHeight(at index: Int) -> CGFloat? {
        guard let layoutManager, let storage = layoutManager.textStorage, index < storage.length,
              let style = storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle,
              !style.textBlocks.isEmpty else { return nil }
        var height: CGFloat = 0
        if let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont {
            height = layoutManager.defaultLineHeight(for: font)
        }
        if style.lineHeightMultiple > 0 { height *= style.lineHeightMultiple }
        height = max(height, style.minimumLineHeight)
        if style.maximumLineHeight > 0 { height = min(height, style.maximumLineHeight) }
        var above: CGFloat = 0
        for block in style.textBlocks {
            for layer in [NSTextBlock.Layer.padding, .border, .margin] {
                if block.widthValueType(for: layer, edge: .maxY) == .absoluteValueType { height += max(0, block.width(for: layer, edge: .maxY)) }
                if block.widthValueType(for: layer, edge: .minY) == .absoluteValueType { above += max(0, block.width(for: layer, edge: .minY)) }
            }
        }
        return above + height <= size.height ? height : nil
    }
}
