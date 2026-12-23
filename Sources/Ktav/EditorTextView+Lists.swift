import AppKit
import KtavCore

/// Word lists: paragraphs carry `.ktavList` (list definition + level); `KtavLayoutManager` draws
/// the markers. Older documents may contain text-marker lists ("\t1.\t"), which are converted when
/// touched.
extension EditorTextView {

    // MARK: - Queries

    /// Bullet / numbering / Hebrew numbering, for the ribbon buttons.
    static func listKind(of list: KtavListAttribute) -> ListKind {
        let format = list.levelDefinition.format
        if format == .bullet { return .bullet }
        if format == .hebrew1 || format == .hebrew2 { return .hebrew }
        if let first = list.list.levels.first?.format, first == .hebrew1 || first == .hebrew2 { return .hebrew }
        return .decimal
    }

    func listAttribute(ofParagraph paragraph: NSRange) -> KtavListAttribute? {
        paragraphAttributes(of: paragraph)[.ktavList] as? KtavListAttribute
    }

    /// The list of the insertion point's paragraph.
    var currentListAttribute: KtavListAttribute? {
        listAttribute(ofParagraph: paragraphRange(at: selectedRange().location))
    }

    /// The largest list id used in the text (new lists take the next one).
    func maxListId() -> Int {
        var result = 0
        if let storage = textStorage, storage.length > 0 {
            storage.enumerateAttribute(.ktavList, in: NSRange(location: 0, length: storage.length), options: []) { value, _, _ in
                if let list = value as? KtavListAttribute { result = max(result, list.listId) }
            }
        }
        if let list = typingAttributes[.ktavList] as? KtavListAttribute { result = max(result, list.listId) }
        return result
    }

    /// The paragraphs of list `listId` from `location` on (in order); the empty last paragraph is
    /// included when the insertion point is in it and it belongs to the list.
    func paragraphs(ofList listId: Int, from location: Int) -> [NSRange] {
        guard let storage = textStorage else { return [] }
        let s = storage.mutableString
        let length = s.length
        var result: [NSRange] = []
        let start = min(max(0, location), length)
        if start < length {
            storage.enumerateAttribute(.ktavList, in: NSRange(location: start, length: length - start), options: []) { value, range, _ in
                guard let list = value as? KtavListAttribute, list.listId == listId else { return }
                var p = range.location
                if p > 0, !Self.isParagraphBreak(s.character(at: p - 1)) {
                    p = NSMaxRange(s.paragraphRange(for: NSRange(location: p, length: 0)))
                }
                while p < NSMaxRange(range) {
                    let para = s.paragraphRange(for: NSRange(location: p, length: 0))
                    result.append(para)
                    if NSMaxRange(para) <= p { break }
                    p = NSMaxRange(para)
                }
            }
        }
        if selectedRange().location >= length, hasEmptyLastParagraph,
           (typingAttributes[.ktavList] as? KtavListAttribute)?.listId == listId {
            result.append(NSRange(location: length, length: 0))
        }
        return result
    }

    /// The nearest list before `location` that is numbered (not bulleted) and isn't `excludingId`.
    func previousNumberedList(before location: Int, excludingId: Int) -> KtavListAttribute? {
        guard let storage = textStorage, location > 0 else { return nil }
        var found: KtavListAttribute?
        let range = NSRange(location: 0, length: min(location, storage.length))
        storage.enumerateAttribute(.ktavList, in: range, options: [.reverse]) { value, _, stop in
            if let list = value as? KtavListAttribute, list.listId != excludingId, !list.list.isBulleted {
                found = list
                stop.pointee = true
            }
        }
        return found
    }

    // MARK: - Paragraph formatting of list items

    /// List paragraphs start their text at the level's indent; the marker hangs before it.
    static func listParagraphStyle(_ base: NSParagraphStyle, level: DocListLevel) -> NSParagraphStyle {
        let ps = mutableStyle(base)
        ps.textLists = []
        ps.headIndent = CGFloat(max(0, level.indent))
        ps.firstLineHeadIndent = ps.headIndent
        // Tab stops of the old text-marker lists ("\t1.\t") are no longer needed.
        if ps.tabStops.map(\.location) == [12, 36] { ps.tabStops = [] }
        return (ps.copy() as? NSParagraphStyle) ?? ps
    }

    /// Start and first-line indent of the paragraph's style (where a paragraph goes when it leaves a list).
    func styleIndents(for attrs: [NSAttributedString.Key: Any]) -> (start: CGFloat, firstLine: CGFloat) {
        if let id = attrs[.ktavStyle] as? String, let style = style(id: id), style.kind == .paragraph {
            return (CGFloat(max(0, style.paragraph.startIndent)), CGFloat(style.paragraph.firstLineIndent))
        }
        return (0, 0)
    }

    static func makeList(_ kind: ListKind) -> (Int) -> DocList {
        switch kind {
        case .bullet: return { ListLibrary.bulleted(id: $0) }
        case .decimal: return { ListLibrary.numbered(id: $0, style: .decimalDot) }
        case .hebrew: return { ListLibrary.numbered(id: $0, style: .hebrewDot) }
        }
    }

    static func actionName(for kind: ListKind) -> String {
        kind == .bullet ? L("Bullets") : L("Numbering")
    }

    // MARK: - Commands

    @objc func toggleBulletList(_ sender: Any?) { toggleList(.bullet) }
    @objc func toggleNumberedList(_ sender: Any?) { toggleList(.decimal) }
    @objc func toggleHebrewList(_ sender: Any?) { toggleList(.hebrew) }

    /// True when `list` counts as a list of `kind` for its toggle (and checkmark): Numbering covers
    /// every numbered list — as in Word, it turns a Hebrew-letter list off instead of converting it.
    static func list(_ list: KtavListAttribute, isOfKind kind: ListKind) -> Bool {
        let own = listKind(of: list)
        return kind == .decimal ? own != .bullet : own == kind
    }

    /// Puts the selected paragraphs in a list of `kind`, or takes them out when they all are in one.
    func toggleList(_ kind: ListKind) {
        guard isEditable else { return }
        let paragraphs = selectedParagraphRanges()
        guard !paragraphs.isEmpty else { return }
        let inKind = paragraphs.allSatisfy { p in listAttribute(ofParagraph: p).map { Self.list($0, isOfKind: kind) } ?? false }
        if inKind {
            removeList(from: paragraphs, resetIndent: true, actionName: Self.actionName(for: kind))
        } else {
            applyList(to: paragraphs, actionName: Self.actionName(for: kind),
                      joins: { Self.listKind(of: $0) == kind }, make: Self.makeList(kind))
        }
    }

    /// Bullet Library: the represented string is the bullet character.
    @objc func applyBulletStyle(_ sender: Any?) {
        guard isEditable, let bullet = Self.represented(sender) as? String, !bullet.isEmpty else { return }
        applyList(to: selectedParagraphRanges(), actionName: L("Bullets"),
                  joins: { $0.list.isBulleted && $0.list.levels.first?.text == bullet },
                  make: { ListLibrary.bulleted(id: $0, bullet: bullet) })
    }

    /// Numbering Library: the represented string is a `ListLibrary.NumberingStyle` raw value. In a
    /// numbered list the whole list takes the new format (keeping its numbering), as in Word.
    @objc func applyNumberingStyle(_ sender: Any?) {
        guard isEditable, let raw = Self.represented(sender) as? String,
              let style = ListLibrary.NumberingStyle(rawValue: raw) else { return }
        let paragraphs = selectedParagraphRanges()
        let template = ListLibrary.numbered(id: 0, style: style)
        if let first = paragraphs.first, let current = listAttribute(ofParagraph: first), !current.list.isBulleted,
           paragraphs.allSatisfy({ listAttribute(ofParagraph: $0)?.listId == current.listId }) {
            var redefined = current.list
            redefined.levels = template.levels
            let fallback = fallbackParagraphStyle
            changeParagraphs(self.paragraphs(ofList: current.listId, from: 0), actionName: L("Numbering")) { attrs, _ in
                guard let old = attrs[.ktavList] as? KtavListAttribute, old.listId == current.listId else { return }
                let list = KtavListAttribute(list: redefined, level: old.level)
                attrs[.ktavList] = list
                attrs[.paragraphStyle] = Self.listParagraphStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback,
                                                                 level: list.levelDefinition)
            }
            return
        }
        applyList(to: paragraphs, actionName: L("Numbering"), joins: { $0.list.levels == template.levels },
                  make: { id in
                      var list = template
                      list.id = id
                      return list
                  })
    }

    /// Restart at 1: this paragraph and the rest of its list become a new list with the same format.
    @objc func restartNumbering(_ sender: Any?) {
        guard isEditable else { return }
        let paragraph = paragraphRange(at: selectedRange().location)
        guard let current = listAttribute(ofParagraph: paragraph) else { return }
        var fresh = current.list
        fresh.id = maxListId() + 1
        fresh.counterGroup = nil
        fresh.startOverrides = [:]
        changeParagraphs(paragraphs(ofList: current.listId, from: paragraph.location), actionName: L("Restart Numbering")) { attrs, _ in
            guard let old = attrs[.ktavList] as? KtavListAttribute, old.listId == current.listId else { return }
            attrs[.ktavList] = KtavListAttribute(list: fresh, level: old.level)
        }
    }

    /// Continue numbering: this paragraph and the rest of its list join the previous numbered list.
    @objc func continueNumbering(_ sender: Any?) {
        guard isEditable else { return }
        let paragraph = paragraphRange(at: selectedRange().location)
        guard let current = listAttribute(ofParagraph: paragraph),
              let previous = previousNumberedList(before: paragraph.location, excludingId: current.listId) else {
            NSSound.beep()
            return
        }
        let fallback = fallbackParagraphStyle
        changeParagraphs(paragraphs(ofList: current.listId, from: paragraph.location), actionName: L("Continue Numbering")) { attrs, _ in
            guard let old = attrs[.ktavList] as? KtavListAttribute, old.listId == current.listId else { return }
            let list = KtavListAttribute(list: previous.list, level: old.level)
            attrs[.ktavList] = list
            attrs[.paragraphStyle] = Self.listParagraphStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback,
                                                             level: list.levelDefinition)
        }
    }

    @objc func increaseIndent(_ sender: Any?) { changeIndent(up: true) }
    @objc func decreaseIndent(_ sender: Any?) { changeIndent(up: false) }

    /// Increase/Decrease Indent: list items change level; other paragraphs move to the next/previous
    /// half-inch stop, keeping their first-line indent.
    func changeIndent(up: Bool) {
        let fallback = fallbackParagraphStyle
        changeParagraphs(selectedParagraphRanges(), actionName: L("Indent")) { attrs, _ in
            let base = (attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback
            if let list = attrs[.ktavList] as? KtavListAttribute {
                let level = max(0, min(8, list.level + (up ? 1 : -1)))
                guard level != list.level else { return }
                let moved = list.with(level: level)
                attrs[.ktavList] = moved
                attrs[.paragraphStyle] = Self.listParagraphStyle(base, level: moved.levelDefinition)
                return
            }
            let ps = Self.mutableStyle(base)
            let firstLine = ps.firstLineHeadIndent - ps.headIndent
            let step: CGFloat = 36
            let head = up ? (floor(ps.headIndent / step + 0.001) + 1) * step
                          : max(0, (ceil(ps.headIndent / step - 0.001) - 1) * step)
            ps.headIndent = head
            ps.firstLineHeadIndent = max(0, head + firstLine)
            attrs[.paragraphStyle] = ps.copy()
        }
    }

    /// Moves list paragraphs one level deeper (`delta` = 1) or up (−1).
    func changeListLevel(by delta: Int, paragraphs: [NSRange]) {
        let changes = paragraphs.contains { p in
            guard let list = listAttribute(ofParagraph: p) else { return false }
            return max(0, min(8, list.level + delta)) != list.level
        }
        guard changes else { return }
        let fallback = fallbackParagraphStyle
        changeParagraphs(paragraphs, actionName: L("List")) { attrs, _ in
            guard let list = attrs[.ktavList] as? KtavListAttribute else { return }
            let level = max(0, min(8, list.level + delta))
            guard level != list.level else { return }
            let moved = list.with(level: level)
            attrs[.ktavList] = moved
            attrs[.paragraphStyle] = Self.listParagraphStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback,
                                                             level: moved.levelDefinition)
        }
    }

    // MARK: - Applying and removing

    /// Puts `paragraphs` in a list. Like Word, a list of the same kind right before (or after) the
    /// paragraphs is continued (`joins`); otherwise a new list is made with `make(newId)`.
    /// Paragraphs already in a list keep their level.
    func applyList(to paragraphs: [NSRange], actionName: String, joins: (KtavListAttribute) -> Bool,
                   make: (Int) -> DocList) {
        guard isEditable, !paragraphs.isEmpty else { return }
        breakUndoCoalescing()
        let ranges = stripLegacyMarkers(paragraphs)
        guard let first = ranges.first, let last = ranges.last else { return }
        var list: DocList?
        if first.location > 0, let previous = listAttribute(ofParagraph: paragraphRange(at: first.location - 1)),
           joins(previous) {
            list = previous.list
        } else if last.length > 0, NSMaxRange(last) < storageLength,
                  let next = listAttribute(ofParagraph: paragraphRange(at: NSMaxRange(last))), joins(next) {
            list = next.list
        }
        let chosen = list ?? make(maxListId() + 1)
        let fallback = fallbackParagraphStyle
        changeParagraphs(ranges, actionName: actionName) { attrs, _ in
            let level = (attrs[.ktavList] as? KtavListAttribute)?.level ?? 0
            let item = KtavListAttribute(list: chosen, level: level)
            attrs[.ktavList] = item
            attrs[.paragraphStyle] = Self.listParagraphStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback,
                                                             level: item.levelDefinition)
        }
    }

    /// Takes `paragraphs` out of their list. `resetIndent`: back to the style's indent (Bullets
    /// button, Return in an empty item); otherwise the text keeps its position (Backspace).
    func removeList(from paragraphs: [NSRange], resetIndent: Bool, actionName: String) {
        let fallback = fallbackParagraphStyle
        changeParagraphs(paragraphs, actionName: actionName) { attrs, _ in
            guard attrs[.ktavList] != nil else { return }
            attrs[.ktavList] = nil
            let ps = Self.mutableStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback)
            ps.textLists = []
            if resetIndent {
                let indents = styleIndents(for: attrs)
                ps.headIndent = indents.start
                ps.firstLineHeadIndent = max(0, indents.start + indents.firstLine)
            } else {
                ps.firstLineHeadIndent = ps.headIndent
            }
            attrs[.paragraphStyle] = ps.copy()
        }
    }

    // MARK: - Old text-marker lists

    /// The old-style marker ("\t1.\t") at the start of `paragraph`, if any.
    func legacyListItem(in paragraph: NSRange) -> ParsedListItem? {
        guard let s = textStorage?.mutableString, paragraph.length > 0 else { return nil }
        let content = contentRange(of: paragraph)
        guard content.length >= 3, s.character(at: content.location) == 0x09 else { return nil }
        let sample = s.substring(with: NSRange(location: content.location, length: min(content.length, 24)))
        return ListMarker.parse(sample)
    }

    /// Removes old text markers from the start of `paragraphs` (one undoable change) and returns
    /// the paragraph ranges after the change. The selection follows the text.
    @discardableResult
    func stripLegacyMarkers(_ paragraphs: [NSRange]) -> [NSRange] {
        guard let storage = textStorage else { return paragraphs }
        var deletions: [NSRange] = []
        for p in paragraphs {
            if let item = legacyListItem(in: p) {
                deletions.append(NSRange(location: p.location, length: item.prefixUTF16Length))
            }
        }
        guard !deletions.isEmpty,
              shouldChangeText(inRanges: deletions.map { NSValue(range: $0) },
                               replacementStrings: deletions.map { _ in "" }) else { return paragraphs }
        let selection = selectedRange()
        storage.beginEditing()
        for d in deletions.reversed() { storage.replaceCharacters(in: d, with: "") }
        storage.endEditing()
        didChangeText()

        func map(_ location: Int) -> Int {
            var result = location
            for d in deletions {
                if d.location >= location { break }
                result -= min(d.length, location - d.location)
            }
            return result
        }
        let start = map(selection.location)
        setSelectedRange(clamped(NSRange(location: start, length: max(0, map(NSMaxRange(selection)) - start))))
        return paragraphs.map { p in
            let a = map(p.location)
            return NSRange(location: a, length: max(0, map(NSMaxRange(p)) - a))
        }
    }

    /// Converts the run of consecutive old-style items of the same kind around `paragraph` into a
    /// real list (keeping its first number). Returns false when `paragraph` isn't such an item.
    func convertLegacyListBlock(around paragraph: NSRange) -> Bool {
        guard let item = legacyListItem(in: paragraph) else { return false }
        var paragraphs = [paragraph]
        var firstNumber = item.index
        var p = paragraph.location
        while p > 0 {
            let previous = paragraphRange(at: p - 1)
            guard let it = legacyListItem(in: previous), it.kind == item.kind else { break }
            paragraphs.insert(previous, at: 0)
            firstNumber = it.index
            p = previous.location
        }
        var q = NSMaxRange(paragraph)
        while q < storageLength {
            let next = paragraphRange(at: q)
            guard next.length > 0, let it = legacyListItem(in: next), it.kind == item.kind else { break }
            paragraphs.append(next)
            q = NSMaxRange(next)
        }
        let make = Self.makeList(item.kind)
        applyList(to: paragraphs, actionName: L("List"), joins: { _ in false }, make: { id in
            var list = make(id)
            if item.kind != .bullet, firstNumber > 1 { list.startOverrides = [0: firstNumber] }
            return list
        })
        return true
    }

    // MARK: - Keys

    /// Return in a list item or after a heading. Returns true when handled.
    func handleReturn() -> Bool {
        var sel = clamped(selectedRange())
        var paragraph = paragraphRange(at: sel.location)
        var attrs = paragraphAttributes(of: paragraph)
        // AppKit's own lists (pasted or imported NSTextList) are continued by AppKit.
        if let ps = attrs[.paragraphStyle] as? NSParagraphStyle, !ps.textLists.isEmpty { return false }

        // An old text-marker list becomes a real list, then Return works as in any list.
        if attrs[.ktavList] == nil, sel.length == 0, let item = legacyListItem(in: paragraph),
           sel.location >= paragraph.location + item.prefixUTF16Length, convertLegacyListBlock(around: paragraph) {
            sel = clamped(selectedRange())
            paragraph = paragraphRange(at: sel.location)
            attrs = paragraphAttributes(of: paragraph)
        }

        let content = contentRange(of: paragraph)
        let atEnd = sel.length == 0 && sel.location >= NSMaxRange(content)
        let next = nextStyle(after: attrs)

        if let list = attrs[.ktavList] as? KtavListAttribute {
            guard sel.length == 0 else { return false }   // replaces the selection; the list continues
            if content.length == 0 {
                // Return in an empty item: one level up, or out of the list (Word).
                if list.level > 0 {
                    changeListLevel(by: -1, paragraphs: [paragraph])
                } else {
                    removeList(from: [paragraph], resetIndent: true, actionName: L("List"))
                }
                return true
            }
            // A numbered heading is followed by its next style, without the number.
            if atEnd, let next, let current = (attrs[.ktavStyle] as? String).flatMap({ self.style(id: $0) }),
               current.headingLevel > 0 {
                insertParagraph(withStyle: next, after: paragraph, at: sel.location)
                return true
            }
            return false   // AppKit inserts the break; the new paragraph inherits the list
        }

        if atEnd, let next {
            insertParagraph(withStyle: next, after: paragraph, at: sel.location)
            return true
        }
        return false
    }

    /// The style that follows a paragraph with these attributes when pressing Return at its end
    /// (Heading 1 → Normal), when it differs from the paragraph's own.
    func nextStyle(after attrs: [NSAttributedString.Key: Any]) -> DocStyle? {
        guard let id = attrs[.ktavStyle] as? String, let current = style(id: id), current.kind == .paragraph,
              let nextId = current.next, nextId != current.id,
              let next = style(id: nextId), next.kind == .paragraph, next.id != current.id else { return nil }
        return next
    }

    /// Return at the end of `paragraph`: the new paragraph gets `style` (one undoable change).
    private func insertParagraph(withStyle style: DocStyle, after paragraph: NSRange, at location: Int) {
        guard let storage = textStorage else { return }
        let content = contentRange(of: paragraph)
        let breakRange = NSRange(location: NSMaxRange(content), length: NSMaxRange(paragraph) - NSMaxRange(content))
        var old = paragraphAttributes(of: paragraph)
        old[.ktavList] = nil
        // A right-to-left paragraph types in the style's complex-script font and size.
        let rtl = resolvedDirection(ofParagraphAt: paragraph.location) == .rightToLeft
        var newAttrs = AttributeMapping.runAttributes(rtl ? Self.complexRun(style.run) ?? style.run : style.run)
        // A new paragraph: the current one keeps its section break and bookmarks.
        for (k, v) in styleParagraphAttributes(style, old: old, paragraph: paragraph, keepsSection: false) { newAttrs[k] = v }
        newAttrs[.ktavList] = nil

        let replacement = NSMutableAttributedString()
        let range: NSRange
        let oldExtras = old[.ktavParagraphExtras] as? KtavParagraphExtras
        if breakRange.length > 0, let sectionBreak = oldExtras?.sectionBreak {
            // The paragraph ends a section: the section now ends after the new paragraph (as with
            // a plain Return), so the new paragraph stays in it. One change over the paragraph:
            // its text again, its break without the section, then the new paragraph's break.
            let moved = (newAttrs[.ktavParagraphExtras] as? KtavParagraphExtras ?? KtavParagraphExtras())
                .with(sectionBreak: .some(sectionBreak), section: .some(oldExtras?.section))
            newAttrs[.ktavParagraphExtras] = moved
            range = paragraph
            replacement.append(storage.attributedSubstring(from: content))
            replacement.append(NSAttributedString(string: "\n", attributes: storage.attributes(at: breakRange.location, effectiveRange: nil)))
            let oldPart = NSRange(location: 0, length: replacement.length)
            if let kept = oldExtras?.with(sectionBreak: .some(nil)) {
                replacement.addAttribute(.ktavParagraphExtras, value: kept, range: oldPart)
            } else {
                replacement.removeAttribute(.ktavParagraphExtras, range: oldPart)
            }
            replacement.append(NSAttributedString(string: "\n", attributes: newAttrs))
            breakUndoCoalescing()
            guard shouldChangeText(in: range, replacementString: replacement.string) else { return }
            storage.replaceCharacters(in: range, with: replacement)
            didChangeText()
            setSelectedRange(NSRange(location: paragraph.location + oldPart.length, length: 0))
            typingAttributes = newAttrs
            scrollRangeToVisible(selectedRange())
            return
        }
        if breakRange.length > 0 {
            // The old break keeps ending the current paragraph; a second one makes the new paragraph.
            range = breakRange
            replacement.append(NSAttributedString(string: "\n", attributes: storage.attributes(at: breakRange.location, effectiveRange: nil)))
            replacement.append(NSAttributedString(string: "\n", attributes: newAttrs))
        } else {
            range = NSRange(location: min(location, storage.length), length: 0)
            replacement.append(NSAttributedString(string: "\n", attributes: typingAttributes))
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: replacement.string) else { return }
        storage.replaceCharacters(in: range, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + 1, length: 0))
        typingAttributes = newAttrs
        scrollRangeToVisible(selectedRange())
    }

    /// Backspace at the start of a list item removes it from the list (the text keeps its
    /// position). Returns true when handled.
    func handleBackspace() -> Bool {
        let location = selectedRange().location
        let paragraph = paragraphRange(at: location)
        let attrs = paragraphAttributes(of: paragraph)
        if let ps = attrs[.paragraphStyle] as? NSParagraphStyle, !ps.textLists.isEmpty { return false }
        if location == paragraph.location, attrs[.ktavList] is KtavListAttribute {
            removeList(from: [paragraph], resetIndent: false, actionName: L("List"))
            return true
        }
        // Old text-marker list: Backspace right after the marker removes it.
        if attrs[.ktavList] == nil, let item = legacyListItem(in: paragraph),
           location == paragraph.location + item.prefixUTF16Length {
            breakUndoCoalescing()
            let stripped = stripLegacyMarkers([paragraph])
            let fallback = fallbackParagraphStyle
            changeParagraphs(stripped, actionName: L("List")) { attrs, _ in
                let ps = Self.mutableStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback)
                ps.headIndent = 0
                ps.firstLineHeadIndent = 0
                ps.textLists = []
                if ps.tabStops.map(\.location) == [12, 36] { ps.tabStops = [] }
                attrs[.paragraphStyle] = ps.copy()
            }
            return true
        }
        return false
    }

    /// Tab / Shift-Tab at the start of a list item (or with several list items selected) changes
    /// the level. Returns true when handled.
    func handleListTab(demote: Bool) -> Bool {
        let paragraphs = selectedParagraphRanges()
        guard let first = paragraphs.first,
              paragraphs.allSatisfy({ listAttribute(ofParagraph: $0) != nil }) else { return false }
        let sel = clamped(selectedRange())
        let atStart = sel.length == 0 && sel.location == first.location
        let whole = sel.length > 0 && sel.location <= first.location && NSMaxRange(sel) >= NSMaxRange(contentRange(of: first))
        guard atStart || whole || paragraphs.count > 1 else { return false }
        changeListLevel(by: demote ? 1 : -1, paragraphs: paragraphs)
        return true
    }
}
