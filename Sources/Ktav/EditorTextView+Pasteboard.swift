import AppKit
import KtavCore

/// Copy and paste, and drag and drop, inside Ktav keep everything RTF can't carry (lists, styles,
/// notes, fonts shown as substitutes…). Copying or dragging also writes a private pasteboard type
/// holding a token; the text stays in memory, and pasting or dropping it while the token is still
/// on the pasteboard inserts it with all its attributes. Other apps get the usual RTF / plain text.
extension EditorTextView {

    static let ktavPasteboardType = NSPasteboard.PasteboardType("app.ktav.editor-text")

    /// The text of the last copy made in this process, and the token that identifies it.
    private static var clipboard: (token: String, text: NSAttributedString)?
    /// The same for the last drag (kept apart so a drag doesn't replace the copied text).
    private static var dragClipboard: (token: String, text: NSAttributedString)?

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        let types = super.writablePasteboardTypes
        return types.contains(Self.ktavPasteboardType) ? types : [Self.ktavPasteboardType] + types
    }

    /// Listed first: the order is the order of preference, so text copied or dragged from Ktav is
    /// read back from the private type rather than from RTF.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        let types = super.readablePasteboardTypes
        return types.contains(Self.ktavPasteboardType) ? types : [Self.ktavPasteboardType] + types
    }

    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == Self.ktavPasteboardType else { return super.writeSelection(to: pboard, type: type) }
        // Copy/Cut and drags only (not Services and other pasteboards).
        let isDrag = pboard.name == .drag
        guard pboard.name == .general || isDrag else { return pboard.setString("", forType: type) }
        guard let storage = textStorage else { return false }
        let ranges = selectedRanges.map(\.rangeValue).map(clamped).filter { $0.length > 0 }
        guard !ranges.isEmpty else { return false }
        // Separate selections are joined by line breaks, as in the plain text AppKit writes.
        let text = NSMutableAttributedString()
        for r in ranges {
            if text.length > 0 {
                text.append(NSAttributedString(string: "\n", attributes: text.attributes(at: text.length - 1, effectiveRange: nil)))
            }
            text.append(storage.attributedSubstring(from: r))
        }
        Self.liftOutOfCommonCell(text)
        let token = UUID().uuidString
        if isDrag { Self.dragClipboard = (token, text) } else { Self.clipboard = (token, text) }
        return pboard.setString(token, forType: type)
    }

    /// Drops (and AppKit's own pasting) read the private type here: the text the token on the
    /// pasteboard stands for, with all its attributes. A token that isn't ours (another process,
    /// an older copy) falls back to the best type AppKit reads itself.
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if type != Self.ktavPasteboardType {
            // Rich text from other apps follows the same paragraph rules as Ktav's own.
            if isEditable, isRichText, let text = Self.foreignRichText(on: pboard, type: type, importsGraphics: importsGraphics),
               pasteKtavText(text, actionName: pboard.name == .drag ? nil : L("Paste"), selectInserted: pboard.name == .drag) {
                return true
            }
            return super.readSelection(from: pboard, type: type)
        }
        if isEditable, let text = Self.storedText(on: pboard),
           pasteKtavText(text, actionName: pboard.name == .drag ? nil : L("Paste"), selectInserted: pboard.name == .drag) {
            return true
        }
        let others = super.readablePasteboardTypes.filter { $0 != Self.ktavPasteboardType }
        guard let fallback = pboard.availableType(from: others) else { return false }
        return super.readSelection(from: pboard, type: fallback)
    }

    /// The text kept for the token on `pboard`, if it is still the one this process wrote.
    private static func storedText(on pboard: NSPasteboard) -> NSAttributedString? {
        let stored: (token: String, text: NSAttributedString)?
        switch pboard.name {
        case .general: stored = clipboard
        case .drag: stored = dragClipboard
        default: return nil
        }
        guard let stored, pboard.types?.contains(ktavPasteboardType) == true,
              let token = pboard.string(forType: ktavPasteboardType), token == stored.token else { return nil }
        return stored.text
    }

    /// Rich types AppKit may ask for, under their current and legacy names.
    private static let foreignRichTypes: [NSPasteboard.PasteboardType: NSAttributedString.DocumentType] = [
        .rtf: .rtf, .init("NeXT Rich Text Format v1.0 pasteboard type"): .rtf,
        .rtfd: .rtfd, .init("NeXT RTFD pasteboard type"): .rtfd,
        .html: .html, .init("Apple HTML pasteboard type"): .html,
        .init("com.apple.webarchive"): .webArchive, .init("Apple Web Archive pasteboard type"): .webArchive,
    ]

    /// RTF, RTFD, HTML or a web archive on `pboard`, read as AppKit would paste it; nil for other
    /// types (plain text takes the typing attributes and needs nothing more) or unreadable data.
    private static func foreignRichText(on pboard: NSPasteboard, type: NSPasteboard.PasteboardType,
                                        importsGraphics: Bool) -> NSAttributedString? {
        guard var documentType = foreignRichTypes[type] else { return nil }
        if documentType == .rtfd && !importsGraphics { documentType = .rtf }
        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: documentType]
        let data: Data?
        if documentType == .html, let html = pboard.string(forType: type) {
            // HTML on the pasteboard is a Unicode string, whatever its <meta charset> says.
            data = html.data(using: .utf8)
            options[.characterEncoding] = String.Encoding.utf8.rawValue
        } else {
            data = pboard.data(forType: type)
        }
        guard let data, let text = try? NSAttributedString(data: data, options: options, documentAttributes: nil),
              text.length > 0 else { return nil }
        return text
    }

    override func paste(_ sender: Any?) {
        if isEditable, let text = Self.storedText(on: NSPasteboard.general), pasteKtavText(text) {
            return
        }
        super.paste(sender)
    }

    /// Inserts copied (or dropped) text in place of `rangeForUserTextChange`. Text before its first
    /// paragraph break joins the paragraph the selection starts in, text after its last break joins
    /// the paragraph that follows the selection; both take that paragraph's formatting, so every
    /// paragraph keeps one set of paragraph attributes.
    @discardableResult
    func pasteKtavText(_ source: NSAttributedString, actionName: String? = L("Paste"),
                       selectInserted: Bool = false) -> Bool {
        guard let storage = textStorage, source.length > 0 else { return false }
        let target = rangeForUserTextChange
        guard target.location != NSNotFound else { return false }
        let range = clamped(target)
        let text = NSMutableAttributedString(attributedString: source)
        Self.cloneTextBlocks(in: text)
        if isBodyTextView {
            DocumentNotes.prepareCopies(in: text, for: storage, at: range.location)
        } else {
            Self.removePageBreaks(from: text)
            DocumentNotes.removeNotes(from: text)
            guard text.length > 0 else { return true }
        }

        let s = text.string as NSString
        var tailStart = 0
        var i = s.length
        while i > 0 {
            if Self.isParagraphBreak(s.character(at: i - 1)) { tailStart = i; break }
            i -= 1
        }
        if tailStart > 0 {
            putParagraphs(in: text, upTo: tailStart, intoCellAt: range.location)
            // Pasted inside a paragraph: its first part joins that paragraph.
            let ns = storage.mutableString
            if range.location > 0, !Self.isParagraphBreak(ns.character(at: range.location - 1)) {
                var headEnd = 0
                while !Self.isParagraphBreak(s.character(at: headEnd)) { headEnd += 1 }
                let paragraph = paragraphAttributes(of: paragraphRange(at: range.location))
                let head = NSRange(location: 0, length: headEnd + 1)
                for k in Self.paragraphKeys {
                    if let v = paragraph[k] { text.addAttribute(k, value: v, range: head) } else { text.removeAttribute(k, range: head) }
                }
            }
        }
        if tailStart < text.length {
            // No break at all: the text joins the paragraph it's pasted into; otherwise its last
            // part joins the paragraph that follows the selection.
            let destination = tailStart == 0 ? range.location : NSMaxRange(range)
            let paragraph = paragraphAttributes(of: paragraphRange(at: destination))
            let tail = NSRange(location: tailStart, length: text.length - tailStart)
            for k in Self.paragraphKeys {
                if let v = paragraph[k] { text.addAttribute(k, value: v, range: tail) } else { text.removeAttribute(k, range: tail) }
            }
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: text.string) else { return true }
        storage.replaceCharacters(in: range, with: text)
        if DocumentNotes.containsNotes(text, in: NSRange(location: 0, length: text.length)) { notesNeedRenumbering = true }
        didChangeText()
        if let actionName { undoManager?.setActionName(actionName) }
        // A drop leaves the dropped text selected; a paste puts the insertion point after it.
        setSelectedRange(clamped(selectInserted ? NSRange(location: range.location, length: text.length)
                                                : NSRange(location: range.location + text.length, length: 0)))
        scrollRangeToVisible(selectedRange())
        return true
    }

    /// Text copied from inside one table cell is plain paragraphs, as in Word: the cell blocks all
    /// its paragraphs share are removed (their border boxes and any table nested in the cell
    /// stay). Text spanning cells keeps its table.
    static func liftOutOfCommonCell(_ text: NSMutableAttributedString) {
        let full = NSRange(location: 0, length: text.length)
        guard full.length > 0 else { return }
        var common: [NSTextBlock]?
        text.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, _, stop in
            let cells = Array(((value as? NSParagraphStyle)?.textBlocks ?? []).prefix { $0 is NSTextTableBlock })
            guard let known = common else {
                common = cells
                return
            }
            var n = 0
            while n < known.count, n < cells.count, known[n] === cells[n] { n += 1 }
            common = Array(known.prefix(n))
            if n == 0 { stop.pointee = true }
        }
        guard let depth = common?.count, depth > 0 else { return }
        var updates: [(NSRange, NSParagraphStyle)] = []
        text.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, r, _ in
            guard let ps = value as? NSParagraphStyle else { return }
            let m = mutableStyle(ps)
            m.textBlocks = Array(ps.textBlocks.dropFirst(depth))
            updates.append((r, (m.copy() as? NSParagraphStyle) ?? m))
        }
        for (r, ps) in updates { text.addAttribute(.paragraphStyle, value: ps, range: r) }
    }

    /// Whole paragraphs pasted into a table cell go into that cell (a table among them becomes a
    /// table nested in it): the cell blocks at `location` come before each paragraph's own blocks.
    private func putParagraphs(in text: NSMutableAttributedString, upTo end: Int, intoCellAt location: Int) {
        let destination = KtavParagraphBlock.cells(of: paragraphStyle(of: paragraphRange(at: location)).textBlocks)
        guard !destination.isEmpty, end > 0, end <= text.length else { return }
        let fallback = fallbackParagraphStyle
        var updates: [(NSRange, NSParagraphStyle)] = []
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: end), options: []) { value, r, _ in
            let m = Self.mutableStyle((value as? NSParagraphStyle) ?? fallback)
            m.textBlocks = destination + m.textBlocks
            updates.append((r, (m.copy() as? NSParagraphStyle) ?? m))
        }
        for (r, ps) in updates { text.addAttribute(.paragraphStyle, value: ps, range: r) }
    }

    /// Headers and footers can't hold page or section breaks (one container, no page to break
    /// to; see `insertBreaks`): text pasted into them loses its page breaks (U+000C), section
    /// breaks and "page break before".
    private static func removePageBreaks(from text: NSMutableAttributedString) {
        let s = text.mutableString
        var i = s.length
        while i > 0 {
            i -= 1
            if s.character(at: i) == 0x0C { text.deleteCharacters(in: NSRange(location: i, length: 1)) }
        }
        var updates: [(NSRange, KtavParagraphExtras?)] = []
        text.enumerateAttribute(.ktavParagraphExtras, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
            guard let e = value as? KtavParagraphExtras, e.sectionBreak != nil || e.pageBreakBefore else { return }
            // Borders, shading, bookmarks… are kept (only the breaks go).
            updates.append((range, e.withoutBreaks()))
        }
        for (range, extras) in updates {
            if let extras { text.addAttribute(.ktavParagraphExtras, value: extras, range: range) }
            else { text.removeAttribute(.ktavParagraphExtras, range: range) }
        }
    }
}
