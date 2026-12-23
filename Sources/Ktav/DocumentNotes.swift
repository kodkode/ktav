import AppKit
import KtavCore

/// Footnotes and endnotes in the body text: finding, numbering, editing and exporting them.
///
/// A note is a `KtavNoteAttribute` on its reference mark, the visible number ("3", or "iv" for
/// endnotes). The marks are real characters, so every edit that adds, removes or moves a note
/// numbers the others again, inside the same undo step (`EditorTextView.renumberNotesIfNeeded`).
enum DocumentNotes {

    struct Entry {
        let range: NSRange
        let kind: DocNote.Kind
        let number: Int
        /// The mark the note should show, e.g. "3" or "iv".
        let label: String
        /// Plain text of the note (without pictures).
        let text: String
        let attribute: KtavNoteAttribute
    }

    /// The notes of a text in document order. Each kind has its own numbering, from 1.
    static func entries(in text: NSAttributedString) -> [Entry] {
        var result: [Entry] = []
        var counts: [DocNote.Kind: Int] = [:]
        forEachMark(in: text, range: NSRange(location: 0, length: text.length)) { note, range in
            let number = counts[note.kind, default: 0] + 1
            counts[note.kind] = number
            result.append(Entry(range: range, kind: note.kind, number: number, label: label(number, kind: note.kind),
                                text: plainText(of: note.content), attribute: note))
        }
        return result
    }

    static func label(_ number: Int, kind: DocNote.Kind) -> String {
        kind == .footnote ? String(number) : ListNumbering.format(number, .lowerRoman)
    }

    private static func forEachMark(in text: NSAttributedString, range: NSRange,
                                    _ body: (KtavNoteAttribute, NSRange) -> Void) {
        guard range.length > 0 else { return }
        text.enumerateAttribute(.ktavNote, in: range, options: []) { value, r, _ in
            if let note = value as? KtavNoteAttribute { body(note, r) }
        }
    }

    static func containsNotes(_ text: NSAttributedString, in range: NSRange) -> Bool {
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= text.length else { return false }
        var found = false
        text.enumerateAttribute(.ktavNote, in: range, options: .longestEffectiveRangeNotRequired) { value, _, stop in
            if value != nil { found = true; stop.pointee = true }
        }
        return found
    }

    /// The mark `location` lies inside of (between two of its characters), as in "1|2".
    static func mark(around location: Int, in text: NSAttributedString) -> NSRange? {
        guard location > 0, location < text.length,
              let before = text.attribute(.ktavNote, at: location - 1, effectiveRange: nil) as? KtavNoteAttribute,
              let after = text.attribute(.ktavNote, at: location, effectiveRange: nil) as? KtavNoteAttribute,
              before === after else { return nil }
        return mark(at: location, in: text)?.range
    }

    /// The whole mark the character at `location` belongs to.
    static func mark(at location: Int, in text: NSAttributedString) -> (range: NSRange, note: KtavNoteAttribute)? {
        guard location >= 0, location < text.length else { return nil }
        // Marks are a few characters long: no need to look through the whole text.
        let start = max(0, location - 32)
        let window = NSRange(location: start, length: min(text.length, location + 32) - start)
        var range = NSRange(location: 0, length: 0)
        guard let note = text.attribute(.ktavNote, at: location, longestEffectiveRange: &range, in: window)
                as? KtavNoteAttribute else { return nil }
        return (range, note)
    }

    // MARK: - Making marks

    private static func style(named name: String, kind: DocStyleKind, in styles: [DocStyle]) -> DocStyle? {
        styles.first { $0.kind == kind && $0.name.lowercased() == name }
    }

    /// A reference mark, as `DocxImport` makes it: superscript, the note, its text as a tooltip.
    /// - Parameter base: attributes of the text around it (with the paragraph's own).
    static func mark(kind: DocNote.Kind, content: NSAttributedString, label: String,
                     base: [NSAttributedString.Key: Any], styles: [DocStyle]) -> NSAttributedString {
        var a = base
        for k in [NSAttributedString.Key.link, .ktavAnchor, .attachment, .ktavImageInfo, .ktavField, .toolTip, .ktavNote] {
            a.removeValue(forKey: k)
        }
        EditorTextView.applyScript(0, to: &a)
        a[.ktavCharacterStyle] = style(named: kind == .footnote ? "footnote reference" : "endnote reference",
                                       kind: .character, in: styles)?.id
        EditorTextView.applyScript(1, to: &a)
        a[.ktavNote] = KtavNoteAttribute(kind: kind, content: NSAttributedString(attributedString: content))
        let tip = plainText(of: content)
        if !tip.isEmpty { a[.toolTip] = String(tip.prefix(1000)) }
        return NSAttributedString(string: label, attributes: a)
    }

    /// Makes copied text ready to go in at `location` of `storage`: its notes become notes of
    /// their own (a copy next to its original must not merge with it) with the numbers they get there.
    static func prepareCopies(in text: NSMutableAttributedString, for storage: NSAttributedString, at location: Int) {
        var marks: [(KtavNoteAttribute, NSRange)] = []
        forEachMark(in: text, range: NSRange(location: 0, length: text.length)) { marks.append(($0, $1)) }
        guard !marks.isEmpty else { return }
        var counts: [DocNote.Kind: Int] = [:]
        forEachMark(in: storage, range: NSRange(location: 0, length: min(max(0, location), storage.length))) { note, _ in
            counts[note.kind, default: 0] += 1
        }
        let labels = marks.map { note, _ -> String in
            counts[note.kind, default: 0] += 1
            return label(counts[note.kind] ?? 1, kind: note.kind)
        }
        for ((note, range), label) in zip(marks, labels).reversed() {
            text.addAttribute(.ktavNote, value: KtavNoteAttribute(kind: note.kind, content: note.content), range: range)
            text.replaceCharacters(in: range, with: label)
        }
    }

    /// Removes the notes with their marks (headers, footers and notes can't hold notes).
    static func removeNotes(from text: NSMutableAttributedString) {
        var ranges: [NSRange] = []
        forEachMark(in: text, range: NSRange(location: 0, length: text.length)) { ranges.append($1) }
        for r in ranges.reversed() { text.deleteCharacters(in: r) }
    }

    // MARK: - Content

    /// Positions of the characters `plainText(of:)` shows: everything but pictures, without white
    /// space at either end (Word puts a space after the number at the start of a note).
    private static func shownIndexes(_ content: NSAttributedString) -> [Int] {
        let s = content.string as NSString
        let white = CharacterSet.whitespacesAndNewlines
        func isWhite(_ i: Int) -> Bool { Unicode.Scalar(s.character(at: i)).map(white.contains) ?? false }
        let kept = (0..<s.length).filter { s.character(at: $0) != 0xFFFC }
        guard let first = kept.firstIndex(where: { !isWhite($0) }), let last = kept.lastIndex(where: { !isWhite($0) }) else { return [] }
        return Array(kept[first...last])
    }

    static func plainText(of content: NSAttributedString) -> String {
        let s = content.string as NSString
        let units = shownIndexes(content).map { s.character(at: $0) }
        return String(utf16CodeUnits: units, count: units.count)
    }

    /// Attributes of a new note's text: the document's "footnote text" / "endnote text" style (found
    /// by Word's built-in name: localized files have other ids), or the formatting the writer gives
    /// that style when the document has none. The direction follows the text.
    static func contentAttributes(kind: DocNote.Kind, document: KtavDocument?, rtl: Bool) -> [NSAttributedString.Key: Any] {
        let styles = document?.styles ?? []
        let own = style(named: kind == .footnote ? "footnote text" : "endnote text", kind: .paragraph, in: styles)
        let base = own ?? styles.normal
        var p = base?.paragraph ?? DocParagraph()
        p.runs = []
        p.list = nil
        p.sectionBreak = nil
        p.bookmarks = []
        p.pageBreakBefore = false
        p.styleId = own?.id
        var run = base?.run ?? DocRun("")
        run.content = .text("")
        if own == nil {
            p.spaceBefore = 0
            p.spaceAfter = 0
            p.lineSpacingRule = .multiple
            p.lineHeightMultiple = 1
            let size = run.fontSize ?? document?.bodyFontSize ?? KtavSettings.shared.defaultFontSize
            run.fontSize = (size * 10 / 11 * 2).rounded() / 2
        }
        if rtl { run = EditorTextView.complexRun(run) ?? run }
        var a = AttributeMapping.runAttributes(run)
        for (k, v) in AttributeMapping.paragraphAttributes(p, list: nil) { a[k] = v }
        let ps = EditorTextView.mutableStyle(a[.paragraphStyle] as? NSParagraphStyle)
        ps.baseWritingDirection = .natural
        a[.paragraphStyle] = ps.copy()
        return a
    }

    static func newContent(_ text: String, kind: DocNote.Kind, document: KtavDocument?) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let lines = normalized(text).components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let rtl = BidiDetector.firstStrongDirection(line) == .rightToLeft
            out.append(NSAttributedString(string: i < lines.count - 1 ? line + "\n" : line,
                                          attributes: contentAttributes(kind: kind, document: document, rtl: rtl)))
        }
        return out
    }

    /// Trimmed, with "\n" as the only paragraph break and no page breaks.
    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n").replacingOccurrences(of: "\u{000C}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `content` with its plain text changed to `text`: only the words that differ are replaced, so
    /// the formatting, links and pictures of the rest stay.
    static func edited(_ content: NSAttributedString, to text: String, kind: DocNote.Kind, document: KtavDocument?) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: content)
        let shown = shownIndexes(content)
        guard !shown.isEmpty else {
            // Only a picture, or nothing: the text goes before it.
            result.insert(newContent(text, kind: kind, document: document), at: 0)
            unifyParagraphs(result)
            return result
        }
        let s = content.string as NSString
        let old = words(shown.map { s.character(at: $0) }), new = words(Array(text.utf16))
        let difference = new.difference(from: old)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        // Walks both texts and collects the places that differ (positions in `shown`).
        var hunks: [(range: Range<Int>, text: [unichar])] = []
        var i = 0, j = 0, position = 0
        while i < old.count || j < new.count {
            let start = position
            var units: [unichar] = []
            while i < old.count, removed.contains(i) { position += old[i].count; i += 1 }
            while j < new.count, inserted.contains(j) { units += new[j]; j += 1 }
            if position > start || !units.isEmpty {
                hunks.append((start..<position, units))
            } else {
                guard i < old.count, j < new.count else { break }
                position += old[i].count
                i += 1
                j += 1
            }
        }
        for h in hunks.reversed() { replace(h.range, with: h.text, in: result, content: content, shown: shown) }
        unifyParagraphs(result)
        return result
    }

    /// Words and the single characters between them; the pieces a changed text is compared by.
    private static func words(_ units: [unichar]) -> [[unichar]] {
        var result: [[unichar]] = []
        var inWord = false
        for u in units {
            // Surrogates count as letters, which keeps pairs (and joined emoji) together.
            let isWord = Unicode.Scalar(u).map { CharacterSet.alphanumerics.contains($0) || $0.value == 0x200D || $0.value == 0xFE0F } ?? true
            if isWord && inWord { result[result.count - 1].append(u) } else { result.append([u]) }
            inWord = isWord
        }
        return result
    }

    /// Replaces the characters `range` of `shown` in `result`, a copy of `content` that is still the
    /// same up to there. New text looks like the text before it.
    private static func replace(_ range: Range<Int>, with units: [unichar], in result: NSMutableAttributedString,
                                content: NSAttributedString, shown: [Int]) {
        let s = content.string as NSString
        // A replaced word keeps its formatting; added text continues the text before it.
        var source = !range.isEmpty ? shown[range.lowerBound] : range.lowerBound > 0 ? shown[range.lowerBound - 1] : shown[0]
        if EditorTextView.isParagraphBreak(s.character(at: source)) {
            if range.upperBound < shown.count { source = shown[range.upperBound] } else if range.lowerBound > 0 { source = shown[range.lowerBound - 1] }
        }
        var attrs = content.attributes(at: source, effectiveRange: nil)
        for k in [NSAttributedString.Key.attachment, .ktavImageInfo, .ktavField, .ktavNote, .toolTip, .ktavComplexField] {
            attrs.removeValue(forKey: k)
        }
        if range.isEmpty {
            // Text added inside a link belongs to it; text next to a link doesn't.
            let next = range.upperBound < shown.count
                ? content.attribute(.link, at: shown[range.upperBound], effectiveRange: nil) as? NSObject : nil
            if range.lowerBound == 0 || next == nil || next != attrs[.link] as? NSObject {
                attrs.removeValue(forKey: .link)
                attrs.removeValue(forKey: .ktavAnchor)
            }
        }
        let location = range.lowerBound < shown.count ? shown[range.lowerBound] : shown[shown.count - 1] + 1
        for i in shown[range].reversed() { result.deleteCharacters(in: NSRange(location: i, length: 1)) }
        if !units.isEmpty {
            result.insert(NSAttributedString(string: String(utf16CodeUnits: units, count: units.count), attributes: attrs), at: location)
        }
    }

    /// Every paragraph gets the paragraph attributes of its first character.
    private static func unifyParagraphs(_ text: NSMutableAttributedString) {
        let s = text.mutableString
        var i = 0
        while i < s.length {
            let r = s.paragraphRange(for: NSRange(location: i, length: 0))
            let attrs = text.attributes(at: r.location, effectiveRange: nil)
            for k in EditorTextView.paragraphKeys {
                if let v = attrs[k] { text.addAttribute(k, value: v, range: r) } else { text.removeAttribute(k, range: r) }
            }
            i = max(i + 1, NSMaxRange(r))
        }
    }

    // MARK: - Export

    /// Copy for print, PDF, plain text and the other formats that can't hold notes: the marks stay
    /// as text and the notes follow the document, footnotes first, each kind under a heading.
    /// Everything else (bookmarks, section properties, lists) is unchanged.
    static func flattened(_ text: NSAttributedString, document: KtavDocument?) -> NSAttributedString {
        let notes = entries(in: text)
        guard !notes.isEmpty else { return text }
        let out = NSMutableAttributedString(attributedString: text)
        for e in notes {
            out.removeAttribute(.ktavNote, range: e.range)
            out.removeAttribute(.toolTip, range: e.range)
        }
        var plain = AttributeMapping.runAttributes({
            var r = DocRun("")
            r.fontFamily = document?.bodyFontFamily
            r.fontSize = document?.bodyFontSize
            return r
        }())
        let ps = NSMutableParagraphStyle()
        ps.baseWritingDirection = .natural
        ps.paragraphSpacing = 4
        ps.defaultTabInterval = 36
        ps.tabStops = []
        plain[.paragraphStyle] = ps.copy()
        var heading = plain
        if let font = plain[.font] as? NSFont {
            heading[.font] = NSFontManager.shared.convert(font.withSize(font.pointSize + 2), toHaveTrait: .boldFontMask)
        }

        if out.length > 0, !EditorTextView.isParagraphBreak(out.mutableString.character(at: out.length - 1)) {
            // Ends the last paragraph, with that paragraph's own attributes.
            var last = out.attributes(at: out.length - 1, effectiveRange: nil)
            for k in [NSAttributedString.Key.attachment, .link, .ktavAnchor, .ktavField, .ktavImageInfo, .ktavComplexField] {
                last.removeValue(forKey: k)
            }
            out.append(NSAttributedString(string: "\n", attributes: last))
        }
        for kind in [DocNote.Kind.footnote, .endnote] {
            let group = notes.filter { $0.kind == kind }
            guard !group.isEmpty else { continue }
            if !EditorTextView.isParagraphBreak(out.mutableString.character(at: out.length - 1)) {
                out.append(NSAttributedString(string: "\n", attributes: plain))
            }
            out.append(NSAttributedString(string: "\n", attributes: plain))
            out.append(NSAttributedString(string: kind == .footnote ? L("Footnotes") : L("Endnotes"), attributes: heading))
            for e in group {
                out.append(NSAttributedString(string: "\n", attributes: out.attributes(at: out.length - 1, effectiveRange: nil)
                    .filter { EditorTextView.paragraphKeys.contains($0.key) || $0.key == .font }))
                out.append(body(of: e, plain: plain))
            }
        }
        return out
    }

    /// "3. " and the note's content (its formatting kept), without a break at the end.
    private static func body(of entry: Entry, plain: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: entry.attribute.content)
        let s = m.mutableString
        while s.length > 0, EditorTextView.isParagraphBreak(s.character(at: s.length - 1)) {
            m.deleteCharacters(in: NSRange(location: s.length - 1, length: 1))
        }
        while s.length > 0, s.character(at: 0) == 0x20 || s.character(at: 0) == 0x09 || s.character(at: 0) == 0xA0 {
            m.deleteCharacters(in: NSRange(location: 0, length: 1))
        }
        var attrs = m.length > 0 ? m.attributes(at: 0, effectiveRange: nil) : plain
        for k in [NSAttributedString.Key.attachment, .ktavImageInfo, .link, .ktavAnchor, .ktavField, .ktavComplexField] {
            attrs.removeValue(forKey: k)
        }
        EditorTextView.applyScript(0, to: &attrs)
        m.insert(NSAttributedString(string: entry.label + ". ", attributes: attrs), at: 0)
        return m
    }
}

// MARK: - Editing

extension EditorTextView {

    /// Inserts a note (`range` of length 0), changes the note whose mark is at `range`, or deletes
    /// it (`text` nil). A changed note keeps the formatting of the text that stays the same.
    func setNote(kind: DocNote.Kind, text: String?, range: NSRange) {
        guard let text else {
            setNote(kind: kind, content: nil, range: range)
            return
        }
        let new = DocumentNotes.normalized(text)
        guard range.length > 0, let storage = textStorage,
              let old = DocumentNotes.mark(at: range.location, in: storage)?.note else {
            guard range.length == 0, !new.isEmpty else { NSSound.beep(); return }
            setNote(kind: kind, content: DocumentNotes.newContent(new, kind: kind, document: ktavDocument), range: range)
            return
        }
        if new == DocumentNotes.normalized(DocumentNotes.plainText(of: old.content)) {
            if old.kind != kind { setNote(kind: kind, content: old.content, range: range) }
            return
        }
        guard !new.isEmpty else { NSSound.beep(); return }
        setNote(kind: kind, content: DocumentNotes.edited(old.content, to: new, kind: kind, document: ktavDocument), range: range)
    }

    /// The same with formatted content.
    func setNote(kind: DocNote.Kind, content: NSAttributedString?, range: NSRange) {
        // Notes belong to the body: Word has none in headers and footers.
        guard isEditable, isBodyTextView, !hasMarkedText(), let storage = textStorage else { NSSound.beep(); return }
        var target = clamped(range)
        if range.length > 0 {
            guard let mark = DocumentNotes.mark(at: target.location, in: storage) else { NSSound.beep(); return }
            target = mark.range
        } else {
            guard content != nil else { return }
            if let mark = DocumentNotes.mark(around: target.location, in: storage) { target.location = NSMaxRange(mark) }
        }

        // The text around the mark: what is typed after it looks like that.
        let paragraph = paragraphRange(at: target.location)
        var base: [NSAttributedString.Key: Any]
        if target.length == 0, selectedRange() == target {
            base = typingAttributes
        } else if target.location > paragraph.location {
            base = storage.attributes(at: target.location - 1, effectiveRange: nil)
        } else if NSMaxRange(target) < storage.length {
            base = storage.attributes(at: NSMaxRange(target), effectiveRange: nil)
        } else if target.location < storage.length {
            base = storage.attributes(at: target.location, effectiveRange: nil)
        } else {
            base = typingAttributes
        }
        let insideField = (base[.ktavComplexField] as? KtavComplexFieldAttribute)?.continues(after: target, in: storage) ?? false
        base = HeaderFooterFields.typingAttributesWithoutPlaceholders(base, keepComplexField: insideField)
        for k in [NSAttributedString.Key.attachment, .link, .ktavAnchor, .toolTip] { base.removeValue(forKey: k) }
        let own = paragraphAttributes(of: paragraph)
        for k in Self.paragraphKeys { base[k] = own[k] }

        let replacement = NSMutableAttributedString()
        if let content {
            replacement.append(DocumentNotes.mark(kind: kind, content: content, label: "1", base: base, styles: documentStyles))
            DocumentNotes.prepareCopies(in: replacement, for: storage, at: target.location)
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: target, replacementString: replacement.string) else { return }
        storage.replaceCharacters(in: target, with: replacement)
        notesNeedRenumbering = true
        didChangeText()
        undoManager?.setActionName(L("Edit Note"))
        setSelectedRange(NSRange(location: target.location + replacement.length, length: 0))
        typingAttributes = base
        breakUndoCoalescing()
    }

    /// Notes an edit that adds, removes or moves note marks; called for every change.
    func noteMarksWillChange(in ranges: [NSValue]) {
        guard !notesNeedRenumbering, !isRenumberingNotes, let storage = textStorage else { return }
        if ranges.contains(where: { DocumentNotes.containsNotes(storage, in: $0.rangeValue) }) { notesNeedRenumbering = true }
    }

    /// Numbers the marks again after an edit that changed the notes. It is part of the same undo
    /// step: undo and redo put the previous numbers back themselves.
    func renumberNotesIfNeeded() {
        guard notesNeedRenumbering, !isRenumberingNotes, !isPerformingDrop, !hasMarkedText() else { return }
        notesNeedRenumbering = false
        guard isBodyTextView, let storage = textStorage,
              undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return }
        let text = storage.mutableString
        let stale = DocumentNotes.entries(in: storage).filter { text.substring(with: $0.range) != $0.label }
        guard !stale.isEmpty else { return }
        isRenumberingNotes = true
        defer { isRenumberingNotes = false }
        breakUndoCoalescing()
        guard shouldChangeText(inRanges: stale.map { NSValue(range: $0.range) }, replacementStrings: stale.map(\.label)) else { return }
        storage.beginEditing()
        for e in stale.reversed() { storage.replaceCharacters(in: e.range, with: e.label) }
        storage.endEditing()
        didChangeText()
        breakUndoCoalescing()
    }

    /// Selection ends moved out of the middle of a mark: a number like "12" is one unit, and text
    /// typed inside it would make two notes of it.
    func rangesKeepingNoteMarksWhole(_ ranges: [NSValue]) -> [NSValue] {
        guard let storage = textStorage else { return ranges }
        let old = selectedRange()
        return ranges.map { value in
            let r = value.rangeValue
            guard r.location != NSNotFound, NSMaxRange(r) <= storage.length else { return value }
            var start = r.location, end = NSMaxRange(r)
            if let mark = DocumentNotes.mark(around: end, in: storage) {
                end = NSMaxRange(old) == NSMaxRange(mark) ? mark.location : NSMaxRange(mark)
            }
            if r.length == 0 {
                start = end
            } else if let mark = DocumentNotes.mark(around: start, in: storage) {
                start = old.location == mark.location && old.length > 0 ? NSMaxRange(mark) : mark.location
            }
            return start == r.location && end == NSMaxRange(r) ? value : NSValue(range: NSRange(location: min(start, end), length: abs(end - start)))
        }
    }

    /// Selects a number of several digits next to the insertion point, so that Delete removes all of it.
    func selectNoteMarkForDeletion(before: Bool) {
        let caret = selectedRange()
        guard caret.length == 0, let storage = textStorage,
              let mark = DocumentNotes.mark(at: before ? caret.location - 1 : caret.location, in: storage),
              mark.range.length > 1 else { return }
        setSelectedRange(mark.range)
    }

    /// The sheet for a new note at the selection's end, or for `existing`.
    func showNote(_ kind: DocNote.Kind, existing: DocumentNotes.Entry? = nil) {
        guard let window, window.attachedSheet == nil, isEditable, isBodyTextView else { NSSound.beep(); return }
        NoteSheet(editor: self, kind: existing?.kind ?? kind, existing: existing).present(on: window)
    }
}

/// Insert ▸ Footnote / Endnote, and editing an existing note. The text is edited with its
/// formatting; a note that isn't touched is left exactly as it was.
final class NoteSheet: SheetController, NSTextViewDelegate {
    private weak var editor: EditorTextView?
    private let kind: DocNote.Kind
    private let range: NSRange
    private let isNew: Bool
    private(set) var textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 150))
    private var isEdited = false

    init(editor: EditorTextView, kind: DocNote.Kind, existing: DocumentNotes.Entry?) {
        self.editor = editor
        self.kind = kind
        isNew = existing == nil
        range = existing?.range ?? NSRange(location: NSMaxRange(editor.selectedRange()), length: 0)
        super.init()

        let scroll = NSScrollView(frame: textView.frame)
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        // The page is white in Dark Mode too, and the note's text has the page's colours.
        scroll.appearance = NSAppearance(named: .aqua)
        scroll.documentView = textView
        // As wide as the visible part: the scroll bar must not cover the ends of the lines.
        textView.setFrameSize(NSSize(width: scroll.contentSize.width, height: textView.frame.height))
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalToConstant: 420).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 150).isActive = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.backgroundColor = .white
        textView.setAccessibilityLabel(kind == .footnote ? L("Footnote") : L("Endnote"))
        let document = editor.ktavDocument
        if let existing {
            textView.textStorage?.setAttributedString(existing.attribute.content)
        } else {
            textView.typingAttributes = DocumentNotes.contentAttributes(kind: kind, document: document, rtl: false)
        }
        textView.delegate = self

        let title = Self.label(kind == .footnote ? L("Footnote") : L("Endnote"))
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        var views: [NSView] = [title, scroll]
        if !isNew {
            let delete = NSButton(title: L("Delete"), target: self, action: #selector(deletePressed(_:)))
            delete.hasDestructiveAction = true
            views.append(delete)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        makePanel(content: stack, okTitle: isNew ? L("Insert") : L("OK"))
        panel.initialFirstResponder = textView
    }

    func textDidChange(_ notification: Notification) { isEdited = true }

    override func commit() -> Bool {
        guard let editor, let storage = textView.textStorage else { return true }
        guard isEdited || isNew else { return true }
        let content = NSMutableAttributedString(attributedString: storage)
        DocumentNotes.removeNotes(from: content)
        content.mutableString.replaceOccurrences(of: "\u{000C}", with: "", options: [],
                                                 range: NSRange(location: 0, length: content.length))
        guard !DocumentNotes.normalized(content.string).isEmpty else { return false }
        editor.setNote(kind: kind, content: content, range: range)
        return true
    }

    @objc func deletePressed(_ sender: Any?) {
        editor?.setNote(kind: kind, text: nil, range: range)
        close()
    }
}
