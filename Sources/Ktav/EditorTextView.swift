import AppKit
import KtavCore
import UniformTypeIdentifiers

/// The editor text view: adds Word-like commands (direction, styles, lists, tables, images …)
/// on top of NSTextView. All edits go through shouldChangeText/didChangeText so they are undoable.
///
/// Feature areas live in extensions: `+Lists`, `+Styles`, `+Formatting`, `+Tables`, `+State`
/// (formatting state and menu validation) and `+Paragraph` (indents, spacing, Paragraph dialog).
final class EditorTextView: NSTextView {

    private var pendingDirectionShiftKey: UInt16?
    /// Footnote and endnote numbering (see DocumentNotes.swift).
    var notesNeedRenumbering = false
    var isRenumberingNotes = false
    private(set) var isPerformingDrop = false
    var settings: KtavSettings { .shared }

    var ktavLayoutManager: KtavLayoutManager? { layoutManager as? KtavLayoutManager }

    // MARK: - Generic helpers

    static func tag(of sender: Any?) -> Int {
        if let p = sender as? NSPopUpButton { return p.selectedItem?.tag ?? 0 }
        if let m = sender as? NSMenuItem { return m.tag }
        if let c = sender as? NSControl { return c.tag }
        return 0
    }

    static func represented(_ sender: Any?) -> Any? {
        if let p = sender as? NSPopUpButton { return p.selectedItem?.representedObject }
        if let m = sender as? NSMenuItem { return m.representedObject }
        if let w = sender as? NSColorWell { return w.color }
        // Programmatic calls may pass the value itself.
        if sender is String || sender is NSNumber || sender is NSColor { return sender }
        return nil
    }

    var currentFont: NSFont {
        let sel = selectedRange()
        if sel.length > 0, let storage = textStorage, sel.location < storage.length,
           let f = storage.attribute(.font, at: sel.location, effectiveRange: nil) as? NSFont {
            return f
        }
        return (typingAttributes[.font] as? NSFont) ?? TextDefaults.bodyFont()
    }

    func attributeAtSelection(_ key: NSAttributedString.Key) -> Any? {
        let sel = selectedRange()
        if sel.length > 0, let storage = textStorage, sel.location < storage.length {
            return storage.attribute(key, at: sel.location, effectiveRange: nil)
        }
        return typingAttributes[key]
    }

    var currentParagraphStyle: NSParagraphStyle {
        (attributeAtSelection(.paragraphStyle) as? NSParagraphStyle) ?? defaultParagraphStyle ?? .default
    }

    var fallbackParagraphStyle: NSParagraphStyle { defaultParagraphStyle ?? TextDefaults.paragraphStyle() }

    static func mutableStyle(_ ps: NSParagraphStyle?) -> NSMutableParagraphStyle {
        ((ps ?? NSParagraphStyle.default).mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
    }

    /// Applies `transform` to the paragraph style of every selected paragraph (undoable) and to the
    /// typing attributes.
    func modifyParagraphStyle(actionName: String, _ transform: (NSMutableParagraphStyle) -> Void) {
        let fallback = fallbackParagraphStyle
        changeParagraphs(selectedParagraphRanges(), actionName: actionName) { attrs, _ in
            let ps = Self.mutableStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback)
            transform(ps)
            attrs[.paragraphStyle] = ps.copy()
        }
    }

    /// Sets (or removes, when `value` is nil) a character attribute on the selection.
    func setCharacterAttribute(_ key: NSAttributedString.Key, _ value: Any?, actionName: String) {
        guard let storage = textStorage, isEditable else { return }
        let rangeValues = rangesForUserCharacterAttributeChange ?? []
        let ranges = rangeValues.map(\.rangeValue).map(clamped).filter { $0.length > 0 }
        if !ranges.isEmpty, shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: nil) {
            storage.beginEditing()
            for r in ranges {
                if let v = value { storage.addAttribute(key, value: v, range: r) } else { storage.removeAttribute(key, range: r) }
            }
            storage.endEditing()
            didChangeText()
            undoManager?.setActionName(actionName)
        }
        var ta = typingAttributes
        ta[key] = value
        typingAttributes = ta
    }

    /// Transforms the font of every selected character run (undoable) and the typing font.
    func changeFonts(actionName: String, _ transform: (NSFont) -> NSFont) {
        let fallback = TextDefaults.bodyFont()
        changeRuns(actionName: actionName) { attrs in
            attrs[.font] = transform((attrs[.font] as? NSFont) ?? fallback)
        }
    }

    /// Transforms all attributes of every selected character run (undoable) and the typing
    /// attributes. `transform` sees each run's full attribute dictionary.
    func changeRuns(actionName: String, _ transform: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let storage = textStorage, isEditable else { return }
        let rangeValues = rangesForUserCharacterAttributeChange ?? []
        let ranges = rangeValues.map(\.rangeValue).map(clamped).filter { $0.length > 0 }
        if !ranges.isEmpty, shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: nil) {
            storage.beginEditing()
            for r in ranges {
                var runs: [(NSRange, [NSAttributedString.Key: Any])] = []
                storage.enumerateAttributes(in: r, options: []) { attrs, sub, _ in runs.append((sub, attrs)) }
                for (sub, attrs) in runs {
                    var updated = attrs
                    transform(&updated)
                    storage.setAttributes(updated, range: sub)
                }
            }
            storage.endEditing()
            didChangeText()
            undoManager?.setActionName(actionName)
        }
        var ta = typingAttributes
        transform(&ta)
        typingAttributes = ta
    }

    // MARK: - Paragraph helpers

    /// Paragraph-level attributes: read at a paragraph's first character, set on all of it.
    static let paragraphKeys: [NSAttributedString.Key] = [.paragraphStyle, .ktavList, .ktavStyle, .ktavParagraphExtras]

    static func isParagraphBreak(_ c: unichar) -> Bool { KtavLayoutManager.isParagraphBreak(c) }

    var storageLength: Int { textStorage?.length ?? 0 }

    /// `r` limited to the text (never crashes on stale ranges).
    func clamped(_ r: NSRange) -> NSRange {
        let len = storageLength
        let loc = r.location == NSNotFound ? len : min(max(0, r.location), len)
        return NSRange(location: loc, length: min(max(0, r.length), len - loc))
    }

    /// True when the text is empty or ends with a paragraph break: the last paragraph is then empty
    /// and has no characters (its formatting lives in the typing attributes).
    var hasEmptyLastParagraph: Bool {
        guard let s = textStorage?.mutableString else { return true }
        return s.length == 0 || Self.isParagraphBreak(s.character(at: s.length - 1))
    }

    /// The paragraph containing `location`, including its paragraph break. The empty last paragraph
    /// is a zero-length range at the end of the text.
    func paragraphRange(at location: Int) -> NSRange {
        guard let s = textStorage?.mutableString else { return NSRange(location: 0, length: 0) }
        let loc = min(max(0, location), s.length)
        return s.paragraphRange(for: NSRange(location: loc, length: 0))
    }

    /// `paragraph` without its trailing paragraph break.
    func contentRange(of paragraph: NSRange) -> NSRange {
        guard let s = textStorage?.mutableString else { return paragraph }
        let p = clamped(paragraph)
        var end = NSMaxRange(p)
        while end > p.location, Self.isParagraphBreak(s.character(at: end - 1)) { end -= 1 }
        return NSRange(location: p.location, length: end - p.location)
    }

    /// The paragraph-level attributes of `paragraph` (its first character; the typing attributes
    /// for the empty last paragraph).
    func paragraphAttributes(of paragraph: NSRange) -> [NSAttributedString.Key: Any] {
        let source: [NSAttributedString.Key: Any]
        if let storage = textStorage, paragraph.location < storage.length {
            source = storage.attributes(at: paragraph.location, effectiveRange: nil)
        } else {
            source = typingAttributes
        }
        var result: [NSAttributedString.Key: Any] = [:]
        for k in Self.paragraphKeys { result[k] = source[k] }
        return result
    }

    func paragraphStyle(of paragraph: NSRange) -> NSParagraphStyle {
        (paragraphAttributes(of: paragraph)[.paragraphStyle] as? NSParagraphStyle) ?? fallbackParagraphStyle
    }

    /// The paragraphs touched by the selection (full ranges, in order). The empty last paragraph is
    /// included as a zero-length range when the insertion point is in it.
    func selectedParagraphRanges() -> [NSRange] {
        guard let s = textStorage?.mutableString else { return [] }
        let len = s.length
        var result: [NSRange] = []
        var seen = Set<Int>()
        for value in selectedRanges {
            let r = clamped(value.rangeValue)
            if r.location >= len && hasEmptyLastParagraph {
                if seen.insert(len).inserted { result.append(NSRange(location: len, length: 0)) }
                continue
            }
            let union = s.paragraphRange(for: r)
            var p = union.location
            while p < NSMaxRange(union) {
                let para = s.paragraphRange(for: NSRange(location: p, length: 0))
                if seen.insert(para.location).inserted { result.append(para) }
                if NSMaxRange(para) <= p { break }
                p = NSMaxRange(para)
            }
        }
        return result.sorted { $0.location < $1.location }
    }

    static func setParagraphAttributes(_ attrs: [NSAttributedString.Key: Any], on storage: NSTextStorage, range r: NSRange) {
        for k in paragraphKeys {
            if let v = attrs[k] { storage.addAttribute(k, value: v, range: r) } else { storage.removeAttribute(k, range: r) }
        }
    }

    /// Changes the paragraph-level attributes of `paragraphs` in one undoable step. `change` gets
    /// each paragraph's current attributes (`paragraphKeys` only) and its range. The empty last
    /// paragraph, when included, is changed in the typing attributes.
    func changeParagraphs(_ paragraphs: [NSRange], actionName: String?,
                          _ change: (inout [NSAttributedString.Key: Any], NSRange) -> Void) {
        guard let storage = textStorage, isEditable else { return }
        let real = paragraphs.map(clamped).filter { $0.length > 0 }
        let includesLast = paragraphs.contains { $0.length == 0 && $0.location >= storage.length }
        if !real.isEmpty {
            breakUndoCoalescing()
            if shouldChangeText(inRanges: real.map { NSValue(range: $0) }, replacementStrings: nil) {
                storage.beginEditing()
                for r in real {
                    var attrs = paragraphAttributes(of: r)
                    change(&attrs, r)
                    Self.setParagraphAttributes(attrs, on: storage, range: r)
                }
                storage.endEditing()
                didChangeText()
                if let actionName { undoManager?.setActionName(actionName) }
            }
        }
        if includesLast {
            let end = NSRange(location: storage.length, length: 0)
            var attrs = paragraphAttributes(of: end)
            change(&attrs, end)
            var ta = typingAttributes
            for k in Self.paragraphKeys { ta[k] = attrs[k] }
            typingAttributes = ta
        } else {
            syncTypingParagraphAttributes()
        }
    }

    /// Copies the paragraph-level attributes of the insertion point's paragraph into the typing
    /// attributes (after a change to the paragraph).
    func syncTypingParagraphAttributes() {
        let para = paragraphRange(at: selectedRange().location)
        guard para.location < storageLength else { return }
        let attrs = paragraphAttributes(of: para)
        var ta = typingAttributes
        var changed = false
        for k in Self.paragraphKeys where (attrs[k] as? NSObject) != (ta[k] as? NSObject) {
            ta[k] = attrs[k]
            changed = true
        }
        if changed { typingAttributes = ta }
    }

    // MARK: - Writing direction

    @objc func makeParagraphsRightToLeft(_ sender: Any?) { setParagraphDirection(.rightToLeft) }
    @objc func makeParagraphsLeftToRight(_ sender: Any?) { setParagraphDirection(.leftToRight) }
    @objc func makeParagraphsNaturalDirection(_ sender: Any?) { setParagraphDirection(.natural) }

    func setParagraphDirection(_ direction: NSWritingDirection) {
        let fallback = fallbackParagraphStyle
        var boxes = KtavParagraphBlock.Joiner()
        var previousEnd: Int?
        changeParagraphs(selectedParagraphRanges(), actionName: L("Text Direction")) { attrs, range in
            let ps = Self.mutableStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback)
            ps.baseWritingDirection = direction
            // Like Word: switching direction moves the paragraph to its new starting edge.
            if ps.alignment == .left || ps.alignment == .right { ps.alignment = .natural }
            if previousEnd != range.location { boxes.reset() }
            previousEnd = NSMaxRange(range)
            self.reorientBox(ps, extras: attrs[.ktavParagraphExtras] as? KtavParagraphExtras, paragraph: range, boxes: &boxes)
            attrs[.paragraphStyle] = ps.copy()
        }
    }

    /// After a change of direction: a paragraph box whose start and end borders differ is drawn
    /// anew, its sides being physical edges (the start border moves to the other side, as in Word).
    func reorientBox(_ ps: NSMutableParagraphStyle, extras: KtavParagraphExtras?, paragraph: NSRange,
                     boxes: inout KtavParagraphBlock.Joiner) {
        guard let box = KtavParagraphBlock.box(in: ps.textBlocks),
              let borders = extras?.borders ?? box.docBorders, borders.start != borders.end else { return }
        let rtl: Bool
        switch ps.baseWritingDirection {
        case .rightToLeft: rtl = true
        case .leftToRight: rtl = false
        default:
            let ns = textStorage?.mutableString ?? NSMutableString(string: "")
            let sample = clamped(NSRange(location: paragraph.location, length: min(paragraph.length, 512)))
            switch BidiDetector.firstStrongDirection(ns.substring(with: sample)) {
            case .rightToLeft: rtl = true
            case .leftToRight: rtl = false
            case .neutral: rtl = NSParagraphStyle.defaultWritingDirection(forLanguage: nil) == .rightToLeft
            }
        }
        let source = KtavParagraphBlock.boxSource(extras: extras, box: box, isRTL: rtl, style: ps)
        ps.textBlocks = boxes.textBlocks(ps.textBlocks, for: source)
    }

    /// The direction the selected paragraph is actually laid out in.
    var resolvedParagraphDirection: NSWritingDirection {
        resolvedDirection(ofParagraphAt: selectedRange().location)
    }

    func resolvedDirection(ofParagraphAt location: Int) -> NSWritingDirection {
        let para = paragraphRange(at: location)
        let explicit = paragraphStyle(of: para).baseWritingDirection
        if explicit != .natural { return explicit }
        let ns = textStorage?.mutableString ?? NSMutableString(string: "")
        let sample = NSRange(location: para.location, length: min(para.length, 512))
        switch BidiDetector.firstStrongDirection(ns.substring(with: clamped(sample))) {
        case .rightToLeft: return .rightToLeft
        case .leftToRight: return .leftToRight
        case .neutral: return NSParagraphStyle.defaultWritingDirection(forLanguage: nil)
        }
    }

    // MARK: - Keyboard and mouse

    // Ctrl + Right Shift → RTL, Ctrl + Left Shift → LTR (as in Word for Windows). Triggered when
    // the Shift key is released without any other key having been pressed.
    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard settings.ctrlShiftSwitchesDirection, isEditable else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = event.keyCode
        switch code {
        case 56, 60:   // left shift, right shift
            if flags.contains(.shift) {
                if flags.contains(.control) && !flags.contains(.command) && !flags.contains(.option) {
                    pendingDirectionShiftKey = code
                } else {
                    pendingDirectionShiftKey = nil
                }
            } else if let pending = pendingDirectionShiftKey, pending == code {
                pendingDirectionShiftKey = nil
                setParagraphDirection(code == 60 ? .rightToLeft : .leftToRight)
            }
        case 59, 62:   // control keys: keep the pending state
            break
        default:
            pendingDirectionShiftKey = nil
        }
    }

    override func keyDown(with event: NSEvent) {
        pendingDirectionShiftKey = nil
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .shift, event.keyCode == 36 || event.keyCode == 76, isEditable, !hasMarkedText() {   // Return / Enter
            insertLineBreak(nil)
            return
        }
        super.keyDown(with: event)
    }

    /// Return: continues a list (or ends it in an empty item) and starts the next style after a
    /// heading, as in Word.
    override func insertNewline(_ sender: Any?) {
        if isEditable, !hasMarkedText(), selectedRanges.count == 1, handleReturn() { return }
        super.insertNewline(sender)
    }

    /// Backspace at the start of a list item removes it from the list first (Word).
    override func deleteBackward(_ sender: Any?) {
        if isEditable, !hasMarkedText(), selectedRanges.count == 1, selectedRange().length == 0, handleBackspace() { return }
        if isEditable, !hasMarkedText() { selectNoteMarkForDeletion(before: true) }
        super.deleteBackward(sender)
    }

    override func deleteForward(_ sender: Any?) {
        if isEditable, !hasMarkedText() { selectNoteMarkForDeletion(before: false) }
        super.deleteForward(sender)
    }

    /// Tab: at the start of a list item → next list level; in a table → next cell.
    override func insertTab(_ sender: Any?) {
        if isEditable, !hasMarkedText() {
            if handleListTab(demote: true) { return }
            if moveToAdjacentCell(forward: true) { return }
        }
        super.insertTab(sender)
    }

    /// Shift-Tab: at the start of a list item → previous level; in a table → previous cell.
    override func insertBacktab(_ sender: Any?) {
        if isEditable, !hasMarkedText() {
            if handleListTab(demote: false) { return }
            if moveToAdjacentCell(forward: false) { return }
        }
        super.insertBacktab(sender)
    }

    /// Text typed at the very start of a paragraph becomes its first character, which carries the
    /// paragraph-level attributes (list, style): make sure it inherits the paragraph's own.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        if string is String || string is NSString {
            let location = replacementRange.location != NSNotFound ? replacementRange.location : selectedRange().location
            if let s = textStorage?.mutableString, location < s.length,
               location == 0 || Self.isParagraphBreak(s.character(at: location - 1)) {
                let attrs = paragraphAttributes(of: NSRange(location: location, length: 0))
                var ta = typingAttributes
                var changed = false
                for k in [NSAttributedString.Key.ktavList, .ktavStyle, .ktavParagraphExtras]
                where (attrs[k] as? NSObject) != (ta[k] as? NSObject) {
                    ta[k] = attrs[k]
                    changed = true
                }
                if changed { typingAttributes = ta }
            }
            // A Word field's result grows only from inside: text typed right after it is not part
            // of the field (the typing-attribute hook does the same when the caret moves).
            if let storage = textStorage {
                let target = replacementRange.location != NSNotFound ? replacementRange : selectedRange()
                var ta = typingAttributes
                if let field = ta[.ktavComplexField] as? KtavComplexFieldAttribute {
                    if !field.continues(after: target, in: storage) {
                        ta.removeValue(forKey: .ktavComplexField)
                        typingAttributes = ta
                    }
                } else if target.location > 0, target.location <= storage.length,
                          let field = storage.attribute(.ktavComplexField, at: target.location - 1, effectiveRange: nil)
                              as? KtavComplexFieldAttribute,
                          field.continues(after: target, in: storage) {
                    // Typed in the middle of the result: stays one field.
                    ta[.ktavComplexField] = field
                    typingAttributes = ta
                }
            }
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func mouseDown(with event: NSEvent) {
        pendingDirectionShiftKey = nil
        super.mouseDown(with: event)   // tracks the mouse until it is released
        if Self.painter != nil { finishFormatPainterClick() }
    }

    /// Esc cancels the format painter.
    override func cancelOperation(_ sender: Any?) {
        if Self.painter != nil {
            endFormatPainter()
            return
        }
        super.cancelOperation(sender)
    }

    override func resetCursorRects() {
        if Self.painter != nil {
            addCursorRect(visibleRect, cursor: Self.painterCursor)
        } else {
            super.resetCursorRects()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if Self.painter != nil { Self.painterCursor.set() } else { super.cursorUpdate(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if Self.painter != nil { Self.painterCursor.set() }
    }

    // MARK: - Drawing and list markers

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        ktavLayoutManager?.drawExtraLineMarker(in: self)
    }

    /// The marker of the empty last paragraph is drawn from the typing attributes.
    override var typingAttributes: [NSAttributedString.Key: Any] {
        didSet {
            if (oldValue[.ktavList] as? KtavListAttribute) != (typingAttributes[.ktavList] as? KtavListAttribute) {
                ktavLayoutManager?.invalidateExtraLineMarker()
            }
        }
    }

    /// After an edit at the end (e.g. Return in the last list item), the empty last paragraph's
    /// marker is redrawn once layout has placed its line.
    override func didChangeText() {
        super.didChangeText()
        renumberNotesIfNeeded()
        guard hasEmptyLastParagraph else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.selectedRange().location >= self.storageLength,
                  self.typingAttributes[.ktavList] != nil else { return }
            self.ktavLayoutManager?.invalidateExtraLineMarker()
        }
    }

    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        guard super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings) else { return false }
        if replacementStrings != nil { noteMarksWillChange(in: affectedRanges) }
        return true
    }

    /// Moving text by dragging is an insertion and a deletion: the notes are numbered after both,
    /// so that the ranges AppKit works with stay valid in between.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isPerformingDrop = true
        let done = super.performDragOperation(sender)
        isPerformingDrop = false
        renumberNotesIfNeeded()
        return done
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let length = textStorage?.length ?? 0
        let wasAtEnd = selectedRange().location >= length
        super.setSelectedRanges(rangesKeepingNoteMarksWhole(ranges), affinity: affinity, stillSelecting: stillSelecting)
        if wasAtEnd != (selectedRange().location >= length) { ktavLayoutManager?.invalidateExtraLineMarker() }
    }

    // MARK: - Insert

    /// A page break is U+000C followed by a paragraph break, so the text after it starts a new
    /// paragraph (as in Word); the layout delegate moves that paragraph to the next page.
    @objc func insertPageBreak(_ sender: Any?) {
        insertBreaks("\u{000C}\n", actionName: L("Page Break"))
    }

    /// Insert ▸ Blank Page: two page breaks.
    @objc func insertBlankPage(_ sender: Any?) {
        insertBreaks("\u{000C}\n\u{000C}\n", actionName: L("Blank Page"))
    }

    /// True for the document body's text views; false for the header/footer editor, whose text
    /// is a separate storage laid out in a single container.
    var isBodyTextView: Bool {
        guard let storage = textStorage, let document = ktavDocument else { return false }
        return storage === document.textStorage
    }

    /// Inserts page breaks with the typing attributes, but never as list items. Not in headers and
    /// footers: their single container has no page to break to, so the text after the break would
    /// disappear (the importer strips page breaks from them for the same reason).
    private func insertBreaks(_ text: String, actionName: String) {
        guard isEditable, isBodyTextView, let storage = textStorage else {
            NSSound.beep()
            return
        }
        let sel = clamped(selectedRange())
        var attrs = typingAttributes
        attrs[.ktavList] = nil
        attrs[.link] = nil
        attrs[.attachment] = nil
        // A break paragraph of its own (at a paragraph's start) must not take the paragraph's
        // section break or bookmarks: those stay with the text after it.
        attrs[.ktavParagraphExtras] = (attrs[.ktavParagraphExtras] as? KtavParagraphExtras)?
            .with(sectionBreak: .some(nil), bookmarks: [])
        let inserted = NSAttributedString(string: text, attributes: attrs)
        breakUndoCoalescing()
        guard shouldChangeText(in: sel, replacementString: text) else { return }
        storage.replaceCharacters(in: sel, with: inserted)
        didChangeText()
        undoManager?.setActionName(actionName)
        setSelectedRange(NSRange(location: sel.location + inserted.length, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    @objc func insertDate(_ sender: Any?) {
        let locale = isHebrewUI ? "he_IL" : Locale.current.identifier
        insertText(DateText.gregorian(Date(), localeIdentifier: locale), replacementRange: selectedRange())
    }

    @objc func insertHebrewDate(_ sender: Any?) {
        insertText(DateText.hebrewCalendar(Date()), replacementRange: selectedRange())
    }

    /// Inserts the sender's represented string (Insert ▸ Symbol).
    @objc func insertSymbolFromSender(_ sender: Any?) {
        guard isEditable, let symbol = Self.represented(sender) as? String, !symbol.isEmpty else { return }
        insertText(symbol, replacementRange: selectedRange())
    }

    @objc func insertImageFromFile(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            for url in panel.urls { self.insertImage(at: url) }
        }
    }

    func insertImage(at url: URL) {
        guard let image = NSImage(contentsOf: url), let wrapper = try? FileWrapper(url: url, options: .immediate) else {
            NSSound.beep()
            return
        }
        let attachment = NSTextAttachment(fileWrapper: wrapper)
        let maxWidth = (textContainer?.size.width ?? 450) - 2 * (textContainer?.lineFragmentPadding ?? 0)
        var size = image.size
        if size.width > maxWidth, size.width > 0 {
            size = NSSize(width: maxWidth, height: size.height * maxWidth / size.width)
        }
        image.size = size
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        let attributed = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
        attributed.addAttributes(typingAttributes.filter { Self.paragraphKeys.contains($0.key) },
                                 range: NSRange(location: 0, length: attributed.length))
        insertText(attributed, replacementRange: selectedRange())
    }

    @objc func insertLinkFromPanel(_ sender: Any?) {
        guard let window, let storage = textStorage else { return }
        var sel = selectedRange()
        var existing = attributeAtSelection(.link)
        // With the caret inside a link, edit that link's address and keep its text.
        if sel.length == 0, sel.location < storage.length {
            var linkRange = NSRange()
            existing = storage.attribute(.link, at: sel.location, longestEffectiveRange: &linkRange,
                                         in: NSRange(location: 0, length: storage.length))
            if existing != nil { sel = linkRange }
        }
        let alert = NSAlert()
        alert.messageText = L("Insert Link")
        alert.informativeText = L("Enter the web address (URL):")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "https://"
        if let url = existing as? URL { field.stringValue = url.absoluteString } else if let s = existing as? String { field.stringValue = s }
        alert.accessoryView = field
        alert.addButton(withTitle: L("Insert"))
        alert.addButton(withTitle: L("Cancel"))
        if existing != nil { alert.addButton(withTitle: L("Remove Link")) }
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self, sel] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                var text = field.stringValue.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return }
                if !text.contains(":") { text = (text.contains("@") ? "mailto:" : "https://") + text }
                guard let url = URL(string: text) else { NSSound.beep(); return }
                if sel.length > 0 {
                    self.setSelectedRange(self.clamped(sel))
                    self.setCharacterAttribute(.link, url, actionName: L("Link"))
                } else {
                    var attrs = self.typingAttributes
                    attrs[.link] = url
                    self.insertText(NSAttributedString(string: field.stringValue, attributes: attrs), replacementRange: self.clamped(sel))
                }
            case .alertThirdButtonReturn:
                var range = self.clamped(sel)
                if range.length == 0, range.location < storage.length {
                    _ = storage.attribute(.link, at: range.location, longestEffectiveRange: &range,
                                          in: NSRange(location: 0, length: storage.length))
                }
                if range.length > 0, self.shouldChangeText(in: range, replacementString: nil) {
                    storage.removeAttribute(.link, range: range)
                    self.didChangeText()
                }
            default:
                break
            }
        }
    }

    // MARK: - Validation

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // While a sheet is open, menu shortcuts must not edit the hidden document behind it.
        if window?.attachedSheet != nil { return false }
        guard let action = item.action else { return super.validateMenuItem(item) }
        if let enabled = validateEditorAction(action, item: item) { return enabled }
        return super.validateMenuItem(item)
    }

    // Never call validateMenuItem from here: AppKit's NSTextView may implement validateMenuItem: by
    // calling validateUserInterfaceItem:, and forwarding back would recurse until the stack overflows.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if window?.attachedSheet != nil { return false }
        if let action = item.action, let enabled = validateEditorAction(action, item: item) { return enabled }
        return super.validateUserInterfaceItem(item)
    }
}
