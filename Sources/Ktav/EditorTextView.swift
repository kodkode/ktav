import AppKit
import KtavCore
import UniformTypeIdentifiers

/// Snapshot of the formatting at the insertion point, used to update the ribbon.
struct FormattingState {
    var fontFamily = ""
    var fontSize: CGFloat = 12
    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false
    var alignment: NSTextAlignment = .natural
    var explicitDirection: NSWritingDirection = .natural
    var resolvedDirection: NSWritingDirection = .leftToRight
    var styleId: String?
    var listKind: ListKind?
}

/// The editor text view: adds Word-like commands (direction, styles, lists, tables, images …)
/// on top of NSTextView. All edits go through shouldChangeText/didChangeText so they are undoable.
final class EditorTextView: NSTextView {

    private var pendingDirectionShiftKey: UInt16?
    private var settings: KtavSettings { .shared }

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

    /// Applies `transform` to the paragraph style of every selected paragraph (undoable) and to the
    /// typing attributes.
    func modifyParagraphStyle(actionName: String, _ transform: (NSMutableParagraphStyle) -> Void) {
        guard let storage = textStorage else { return }
        let rangeValues = rangesForUserParagraphAttributeChange ?? []
        let ranges = rangeValues.map(\.rangeValue).filter { $0.length > 0 }
        let fallback = defaultParagraphStyle ?? TextDefaults.paragraphStyle()
        if !ranges.isEmpty, shouldChangeText(inRanges: rangeValues, replacementStrings: nil) {
            storage.beginEditing()
            for r in ranges {
                storage.enumerateAttribute(.paragraphStyle, in: r, options: []) { value, sub, _ in
                    let ps = ((value as? NSParagraphStyle) ?? fallback).mutableCopy() as! NSMutableParagraphStyle
                    transform(ps)
                    storage.addAttribute(.paragraphStyle, value: ps.copy(), range: sub)
                }
            }
            storage.endEditing()
            didChangeText()
            undoManager?.setActionName(actionName)
        }
        var ta = typingAttributes
        let ps = ((ta[.paragraphStyle] as? NSParagraphStyle) ?? fallback).mutableCopy() as! NSMutableParagraphStyle
        transform(ps)
        ta[.paragraphStyle] = ps.copy()
        typingAttributes = ta
    }

    /// Sets (or removes, when `value` is nil) a character attribute on the selection.
    func setCharacterAttribute(_ key: NSAttributedString.Key, _ value: Any?, actionName: String) {
        guard let storage = textStorage else { return }
        let rangeValues = rangesForUserCharacterAttributeChange ?? []
        let ranges = rangeValues.map(\.rangeValue).filter { $0.length > 0 }
        if !ranges.isEmpty, shouldChangeText(inRanges: rangeValues, replacementStrings: nil) {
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
        guard let storage = textStorage else { return }
        let rangeValues = rangesForUserCharacterAttributeChange ?? []
        let ranges = rangeValues.map(\.rangeValue).filter { $0.length > 0 }
        let fallback = TextDefaults.bodyFont()
        if !ranges.isEmpty, shouldChangeText(inRanges: rangeValues, replacementStrings: nil) {
            storage.beginEditing()
            for r in ranges {
                storage.enumerateAttribute(.font, in: r, options: []) { value, sub, _ in
                    let f = (value as? NSFont) ?? fallback
                    storage.addAttribute(.font, value: transform(f), range: sub)
                }
            }
            storage.endEditing()
            didChangeText()
            undoManager?.setActionName(actionName)
        }
        var ta = typingAttributes
        ta[.font] = transform((ta[.font] as? NSFont) ?? fallback)
        typingAttributes = ta
    }

    // MARK: - Writing direction

    @objc func makeParagraphsRightToLeft(_ sender: Any?) { setParagraphDirection(.rightToLeft) }
    @objc func makeParagraphsLeftToRight(_ sender: Any?) { setParagraphDirection(.leftToRight) }
    @objc func makeParagraphsNaturalDirection(_ sender: Any?) { setParagraphDirection(.natural) }

    func setParagraphDirection(_ direction: NSWritingDirection) {
        modifyParagraphStyle(actionName: L("Text Direction")) { ps in
            ps.baseWritingDirection = direction
            // Like Word: switching direction moves the paragraph to its new starting edge.
            if ps.alignment == .left || ps.alignment == .right { ps.alignment = .natural }
        }
    }

    /// The direction the selected paragraph is actually laid out in.
    var resolvedParagraphDirection: NSWritingDirection {
        let explicit = currentParagraphStyle.baseWritingDirection
        if explicit != .natural { return explicit }
        let ns = textStorage?.mutableString ?? NSMutableString(string: "")
        let loc = min(selectedRange().location, ns.length)
        let para = ns.paragraphRange(for: NSRange(location: loc, length: 0))
        switch BidiDetector.firstStrongDirection(ns.substring(with: para)) {
        case .rightToLeft: return .rightToLeft
        case .leftToRight: return .leftToRight
        case .neutral: return NSParagraphStyle.defaultWritingDirection(forLanguage: nil)
        }
    }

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

    /// Remember whether the ruler is shown, for new windows.
    override func toggleRuler(_ sender: Any?) {
        super.toggleRuler(sender)
        KtavSettings.shared.showRuler = enclosingScrollView?.rulersVisible ?? true
    }

    override func mouseDown(with event: NSEvent) {
        pendingDirectionShiftKey = nil
        super.mouseDown(with: event)
    }

    // MARK: - Character formatting

    @objc func toggleBold(_ sender: Any?) { toggleTrait(.boldFontMask, actionName: L("Bold")) }
    @objc func toggleItalic(_ sender: Any?) { toggleTrait(.italicFontMask, actionName: L("Italic")) }

    func toggleTrait(_ trait: NSFontTraitMask, actionName: String) {
        let fm = NSFontManager.shared
        let has = fm.traits(of: currentFont).contains(trait)
        changeFonts(actionName: actionName) { f in
            has ? fm.convert(f, toNotHaveTrait: trait) : fm.convert(f, toHaveTrait: trait)
        }
    }

    @objc func toggleStrikethrough(_ sender: Any?) {
        let on = ((attributeAtSelection(.strikethroughStyle) as? Int) ?? 0) != 0
        setCharacterAttribute(.strikethroughStyle, on ? nil : NSUnderlineStyle.single.rawValue, actionName: L("Strikethrough"))
    }

    @objc func applyFontFamily(_ sender: Any?) {
        guard let family = (Self.represented(sender) as? String) ?? (sender as? NSPopUpButton)?.titleOfSelectedItem,
              !family.isEmpty else { return }
        let fm = NSFontManager.shared
        changeFonts(actionName: L("Font")) { f in
            let converted = fm.convert(f, toFamily: family)
            if converted.familyName == family { return converted }
            // The family lacks this face (e.g. no italic): fall back to its regular face.
            return fm.font(withFamily: family, traits: fm.traits(of: f), weight: 5, size: f.pointSize)
                ?? fm.font(withFamily: family, traits: [], weight: 5, size: f.pointSize) ?? f
        }
    }

    func applyFontSize(_ size: CGFloat) {
        guard size >= 1, size <= 1638 else { return }
        changeFonts(actionName: L("Font Size")) { NSFontManager.shared.convert($0, toSize: size) }
    }

    @objc func increaseFontSize(_ sender: Any?) { stepFontSize(up: true) }
    @objc func decreaseFontSize(_ sender: Any?) { stepFontSize(up: false) }

    func stepFontSize(up: Bool) {
        let sizes = TextDefaults.fontSizes
        changeFonts(actionName: L("Font Size")) { f in
            let cur = f.pointSize
            let next = up ? (sizes.first { $0 > cur + 0.01 } ?? cur + 12)
                          : (sizes.last { $0 < cur - 0.01 } ?? max(1, cur - 1))
            return NSFontManager.shared.convert(f, toSize: next)
        }
    }

    @objc func applyTextColor(_ sender: Any?) {
        let color = (Self.represented(sender) as? NSColor) ?? .black
        setCharacterAttribute(.foregroundColor, color, actionName: L("Text Color"))
    }

    @objc func applyHighlight(_ sender: Any?) {
        setCharacterAttribute(.backgroundColor, Self.represented(sender) as? NSColor, actionName: L("Highlight"))
    }

    // MARK: - Paragraph formatting

    @objc func increaseIndent(_ sender: Any?) {
        if changeListDepth(1) { return }
        modifyParagraphStyle(actionName: L("Indent")) { ps in
            ps.headIndent += 36
            ps.firstLineHeadIndent += 36
        }
    }

    @objc func decreaseIndent(_ sender: Any?) {
        if changeListDepth(-1) { return }
        modifyParagraphStyle(actionName: L("Indent")) { ps in
            let delta = min(36, min(ps.headIndent, ps.firstLineHeadIndent))
            ps.headIndent = max(0, ps.headIndent - max(delta, 0))
            ps.firstLineHeadIndent = max(0, ps.firstLineHeadIndent - max(delta, 0))
        }
    }

    @objc func setLineSpacing(_ sender: Any?) {
        let tag = Self.tag(of: sender)
        guard tag > 0 else { return }
        modifyParagraphStyle(actionName: L("Line Spacing")) { ps in
            ps.lineHeightMultiple = CGFloat(tag) / 100
            ps.lineSpacing = 0
        }
    }

    // MARK: - Styles

    @objc func applyStyleFromSender(_ sender: Any?) {
        guard let id = Self.represented(sender) as? String, let style = StyleCatalog.style(id: id) else { return }
        applyParagraphStyle(style)
    }

    func applyParagraphStyle(_ style: ParagraphStyleDefinition) {
        guard let storage = textStorage else { return }
        let font = TextDefaults.font(for: style)
        let color = style.colorHex.flatMap { NSColor(hex: $0) } ?? .black
        let fallback = defaultParagraphStyle ?? TextDefaults.paragraphStyle()
        let ns = storage.mutableString

        func transform(_ ps: NSMutableParagraphStyle, isListItem: Bool) {
            ps.paragraphSpacingBefore = CGFloat(style.spaceBefore)
            ps.paragraphSpacing = CGFloat(style.spaceAfter)
            ps.lineHeightMultiple = CGFloat(style.lineHeightMultiple)
            ps.headerLevel = style.headingLevel
            if !isListItem {
                ps.headIndent = CGFloat(style.indent)
                ps.firstLineHeadIndent = CGFloat(style.indent)
                ps.tailIndent = style.indent > 0 ? -CGFloat(style.indent) : 0
            }
        }

        let rangeValues = rangesForUserParagraphAttributeChange ?? []
        let ranges = rangeValues.map(\.rangeValue).filter { $0.length > 0 }
        if !ranges.isEmpty, shouldChangeText(inRanges: rangeValues, replacementStrings: nil) {
            storage.beginEditing()
            for r in ranges {
                ns.enumerateSubstrings(in: r, options: [.byParagraphs, .substringNotRequired]) { _, sub, enclosing, _ in
                    let isList = ListMarker.parse(ns.substring(with: sub)) != nil
                    storage.enumerateAttribute(.paragraphStyle, in: enclosing, options: []) { value, pr, _ in
                        let ps = ((value as? NSParagraphStyle) ?? fallback).mutableCopy() as! NSMutableParagraphStyle
                        transform(ps, isListItem: isList)
                        storage.addAttribute(.paragraphStyle, value: ps.copy(), range: pr)
                    }
                }
                storage.addAttribute(.font, value: font, range: r)
                storage.addAttribute(.foregroundColor, value: color, range: r)
                storage.addAttribute(.ktavStyle, value: style.id, range: r)
            }
            storage.endEditing()
            didChangeText()
            undoManager?.setActionName(L(style.name))
        }
        var ta = typingAttributes
        let ps = ((ta[.paragraphStyle] as? NSParagraphStyle) ?? fallback).mutableCopy() as! NSMutableParagraphStyle
        transform(ps, isListItem: false)
        ta[.paragraphStyle] = ps.copy()
        ta[.font] = font
        ta[.foregroundColor] = color
        ta[.ktavStyle] = style.id
        typingAttributes = ta
    }

    @objc func clearFormatting(_ sender: Any?) {
        guard let storage = textStorage else { return }
        let keys: [NSAttributedString.Key] = [.underlineStyle, .strikethroughStyle, .backgroundColor, .superscript,
                                              .baselineOffset, .shadow, .kern, .obliqueness, .expansion, .strokeWidth]
        let rangeValues = rangesForUserCharacterAttributeChange ?? []
        let ranges = rangeValues.map(\.rangeValue).filter { $0.length > 0 }
        if !ranges.isEmpty, shouldChangeText(inRanges: rangeValues, replacementStrings: nil) {
            storage.beginEditing()
            for r in ranges { for k in keys { storage.removeAttribute(k, range: r) } }
            storage.endEditing()
            didChangeText()
        }
        var ta = typingAttributes
        for k in keys { ta[k] = nil }
        typingAttributes = ta
        applyParagraphStyle(StyleCatalog.normal)
        undoManager?.setActionName(L("Clear Formatting"))
    }

    // MARK: - Lists

    @objc func toggleBulletList(_ sender: Any?) { toggleList(.bullet) }
    @objc func toggleNumberedList(_ sender: Any?) { toggleList(.decimal) }
    @objc func toggleHebrewList(_ sender: Any?) { toggleList(.hebrew) }

    /// Ktav writes list markers as text ("\t•\t", "\t1.\t", "\tא.\t"), so `textLists` is cleared:
    /// otherwise AppKit would add its own marker on Return as well.
    static func listLevel(_ style: NSParagraphStyle?) -> Int {
        guard let indent = style?.headIndent, indent.isFinite else { return 0 }
        return Int(min(8, max(0, (indent / 36).rounded() - 1)))
    }

    static func listParagraphStyle(from base: NSParagraphStyle, inList: Bool, level: Int = 0) -> NSParagraphStyle {
        let ps = base.mutableCopy() as! NSMutableParagraphStyle
        ps.textLists = []
        if inList {
            let offset = CGFloat(level) * 36
            ps.headIndent = offset + 36
            ps.firstLineHeadIndent = offset
            ps.tabStops = [NSTextTab(textAlignment: .natural, location: offset + 12, options: [:]),
                           NSTextTab(textAlignment: .natural, location: offset + 36, options: [:])]
        } else {
            ps.headIndent = 0
            ps.firstLineHeadIndent = 0
            ps.tabStops = []
            ps.defaultTabInterval = 36
        }
        return ps.copy() as! NSParagraphStyle
    }

    /// Adds or removes list markers ("\t•\t", "\t1.\t", "\tא.\t") on the selected paragraphs.
    func toggleList(_ kind: ListKind) {
        guard let storage = textStorage else { return }
        let ns = storage.mutableString
        let sel = selectedRange()
        let union = ns.paragraphRange(for: sel)

        var paragraphs: [NSRange] = []
        ns.enumerateSubstrings(in: union, options: [.byParagraphs, .substringNotRequired]) { _, sub, _, _ in
            paragraphs.append(sub)
        }
        if paragraphs.isEmpty { paragraphs = [NSRange(location: union.location, length: 0)] }
        let parsed = paragraphs.map { ListMarker.parse(ns.substring(with: $0)) }
        let removing = parsed.allSatisfy { $0?.kind == kind }

        // Continue numbering from a list item just above the selection.
        var start = 1
        if !removing, union.location > 0 {
            let prev = ns.paragraphRange(for: NSRange(location: union.location - 1, length: 0))
            if let item = ListMarker.parse(ns.substring(with: prev)), item.kind == kind { start = item.index + 1 }
        }

        let mutable = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: union))
        for (i, r) in paragraphs.enumerated().reversed() {
            let rel = r.location - union.location
            if let item = parsed[i] {
                mutable.replaceCharacters(in: NSRange(location: rel, length: item.prefixUTF16Length), with: "")
            }
            if !removing {
                let attrs = rel < mutable.length ? mutable.attributes(at: rel, effectiveRange: nil) : typingAttributes
                mutable.insert(NSAttributedString(string: ListMarker.prefix(kind, index: start + i), attributes: attrs), at: rel)
            }
        }
        let full = NSRange(location: 0, length: mutable.length)
        let fallback = defaultParagraphStyle ?? TextDefaults.paragraphStyle()
        if full.length > 0 {
            mutable.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, r, _ in
                let base = (value as? NSParagraphStyle) ?? fallback
                mutable.addAttribute(.paragraphStyle, value: Self.listParagraphStyle(from: base, inList: !removing), range: r)
            }
        }

        guard shouldChangeText(in: union, replacementString: mutable.string) else { return }
        storage.replaceCharacters(in: union, with: mutable)
        didChangeText()
        undoManager?.setActionName(L("List"))

        var newEnd = union.location + mutable.length
        let newString = storage.mutableString
        if newEnd > union.location, newEnd <= newString.length {
            let c = newString.character(at: newEnd - 1)
            if c == 0x0A || c == 0x0D || c == 0x2029 { newEnd -= 1 }
        }
        if sel.length > 0 {
            setSelectedRange(NSRange(location: union.location, length: newEnd - union.location))
        } else {
            setSelectedRange(NSRange(location: newEnd, length: 0))
        }
        var ta = typingAttributes
        ta[.paragraphStyle] = Self.listParagraphStyle(from: (ta[.paragraphStyle] as? NSParagraphStyle) ?? fallback, inList: !removing)
        typingAttributes = ta
        // The items after the selection follow on (or, when removing, restart).
        renumberList(after: union.location + mutable.length)
    }

    private func listItem(at paragraph: NSRange, in s: NSString) -> ParsedListItem? {
        guard paragraph.length > 0 else { return nil }
        return ListMarker.parse(s.substring(with: paragraph))
    }

    private func changeListDepth(_ delta: Int) -> Bool {
        guard let storage = textStorage, let current = currentListItem(), !isInAppKitList else { return false }
        let start = current.paragraph.location
        let style = storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle
        guard let style, style.headIndent > style.firstLineHeadIndent, style.tabStops.count >= 2 else { return false }
        let target = Self.listLevel(style) + delta
        guard (0...8).contains(target), start > 0 else { return true }
        let s = storage.mutableString
        let previous = s.paragraphRange(for: NSRange(location: start - 1, length: 0))
        let priorStyle = storage.attribute(.paragraphStyle, at: previous.location, effectiveRange: nil) as? NSParagraphStyle
        guard listItem(at: previous, in: s)?.kind == current.item.kind,
              target <= Self.listLevel(priorStyle) + 1 else { return true }
        var cursor = start
        let end = NSMaxRange(s.paragraphRange(for: selectedRange()))
        while cursor < end {
            let paragraph = s.paragraphRange(for: NSRange(location: cursor, length: 0))
            guard paragraph.length > 0, listItem(at: paragraph, in: s)?.kind == current.item.kind else { return false }
            cursor = NSMaxRange(paragraph)
        }
        breakUndoCoalescing()
        let manager = undoManager
        manager?.beginUndoGrouping()
        defer { manager?.endUndoGrouping() }
        modifyParagraphStyle(actionName: L("Indent")) { ps in
            let level = min(8, max(0, Self.listLevel(ps) + delta))
            let updated = Self.listParagraphStyle(from: ps, inList: true, level: level)
            ps.headIndent = updated.headIndent
            ps.firstLineHeadIndent = updated.firstLineHeadIndent
            ps.tabStops = updated.tabStops
        }
        renumberList(after: start)
        undoManager?.setActionName(L("Indent"))
        breakUndoCoalescing()
        return true
    }

    /// Keep separate counters per depth. Moving back to a parent closes its child list.
    func renumberList(after location: Int) {
        guard let storage = textStorage else { return }
        let s = storage.mutableString
        guard location > 0, location <= s.length else { return }
        let previous = s.paragraphRange(for: NSRange(location: location - 1, length: 0))
        var kind = listItem(at: previous, in: s)?.kind
        var next = NSMaxRange(previous)
        var counters: [Int: Int] = [:]
        var scan = previous
        var depth = 9
        while let kind, let item = listItem(at: scan, in: s), item.kind == kind {
            let level = Self.listLevel(storage.attribute(.paragraphStyle, at: scan.location, effectiveRange: nil) as? NSParagraphStyle)
            if level < depth { counters[level] = item.index; depth = level }
            guard depth > 0, scan.location > 0 else { break }
            scan = s.paragraphRange(for: NSRange(location: scan.location - 1, length: 0))
        }

        var ranges: [NSRange] = []
        var replacements: [String] = []
        while next < s.length {
            let paragraph = s.paragraphRange(for: NSRange(location: next, length: 0))
            guard let item = listItem(at: paragraph, in: s), item.kind != .bullet,
                  kind == nil || item.kind == kind else { break }
            kind = item.kind
            let level = Self.listLevel(storage.attribute(.paragraphStyle, at: next, effectiveRange: nil) as? NSParagraphStyle)
            let expected = (counters[level] ?? 0) + 1
            counters = counters.filter { $0.key < level }
            counters[level] = expected
            if item.index != expected {
                ranges.append(NSRange(location: paragraph.location, length: item.prefixUTF16Length))
                replacements.append(ListMarker.prefix(item.kind, index: expected))
            }
            next = NSMaxRange(paragraph)
            if paragraph.length == 0 { break }
        }
        guard !ranges.isEmpty,
              shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: replacements) else { return }

        let original = selectedRange()
        var start = original.location
        var end = NSMaxRange(original)
        storage.beginEditing()
        for (r, text) in zip(ranges, replacements).reversed() {
            storage.replaceCharacters(in: r, with: text)
            let delta = (text as NSString).length - r.length
            func adjusted(_ offset: Int) -> Int {
                if offset <= r.location { return offset }
                if offset >= NSMaxRange(r) { return offset + delta }
                return min(offset, NSMaxRange(r) + delta)
            }
            start = adjusted(start)
            end = adjusted(end)
        }
        storage.endEditing()
        didChangeText()
        setSelectedRange(NSRange(location: start, length: end - start))
    }

    private func currentListItem() -> (item: ParsedListItem, paragraph: NSRange, contentLength: Int)? {
        guard let storage = textStorage else { return nil }
        let ns = storage.mutableString
        let loc = min(selectedRange().location, ns.length)
        let para = ns.paragraphRange(for: NSRange(location: loc, length: 0))
        var content = ns.substring(with: para)
        while let last = content.unicodeScalars.last, last == "\n" || last == "\r" || last == "\u{2029}" {
            content.unicodeScalars.removeLast()
        }
        guard let item = ListMarker.parse(content) else { return nil }
        return (item, para, content.utf16.count)
    }

    private func endListItem(_ info: (item: ParsedListItem, paragraph: NSRange, contentLength: Int)) {
        guard let storage = textStorage else { return }
        let prefix = NSRange(location: info.paragraph.location, length: info.item.prefixUTF16Length)
        guard shouldChangeText(in: prefix, replacementString: "") else { return }
        storage.replaceCharacters(in: prefix, with: "")
        didChangeText()
        setSelectedRange(NSRange(location: info.paragraph.location, length: 0))
        modifyParagraphStyle(actionName: L("List")) { ps in
            ps.headIndent = 0
            ps.firstLineHeadIndent = 0
            ps.tabStops = []
            ps.textLists = []
        }
        // Items after the one that was ended now form a new list starting at 1.
        let s = storage.mutableString
        let paragraph = s.paragraphRange(for: NSRange(location: min(info.paragraph.location, s.length), length: 0))
        renumberList(after: NSMaxRange(paragraph))
    }

    /// True for lists made by AppKit itself (List Options…, pasted or imported lists): AppKit
    /// already continues and ends those on Return/Backspace.
    private var isInAppKitList: Bool {
        !currentParagraphStyle.textLists.isEmpty
    }

    /// Return in a list item continues the list; Return in an empty item ends it.
    override func insertNewline(_ sender: Any?) {
        guard !isInAppKitList, selectedRange().length == 0, let info = currentListItem(),
              selectedRange().location >= info.paragraph.location + info.item.prefixUTF16Length else {
            super.insertNewline(sender)
            return
        }
        if info.contentLength <= info.item.prefixUTF16Length {
            endListItem(info)
            return
        }
        super.insertNewline(sender)
        insertText(ListMarker.prefix(info.item.kind, index: info.item.index + 1), replacementRange: selectedRange())
        renumberList(after: selectedRange().location)
    }

    /// The editor inserts a form feed and newline as one page break. Delete both
    /// together at the boundary, while leaving selections and IME edits to AppKit.
    private func deletePageBreak(backward: Bool) -> Bool {
        let selection = selectedRange()
        guard selection.length == 0, !hasMarkedText(), let storage = textStorage,
              selection.location <= storage.length else { return false }
        let start = selection.location - (backward ? 2 : 0)
        guard start >= 0, start + 2 <= storage.length,
              storage.mutableString.character(at: start) == 0x0C,
              storage.mutableString.character(at: start + 1) == 0x0A else { return false }
        insertText("", replacementRange: NSRange(location: start, length: 2))
        return true
    }

    override func deleteForward(_ sender: Any?) {
        if !deletePageBreak(backward: false) { super.deleteForward(sender) }
    }

    /// Backspace right after a list marker removes the marker (like Word).
    override func deleteBackward(_ sender: Any?) {
        if deletePageBreak(backward: true) { return }
        if !isInAppKitList, selectedRange().length == 0, let info = currentListItem(),
           selectedRange().location == info.paragraph.location + info.item.prefixUTF16Length {
            endListItem(info)
            return
        }
        super.deleteBackward(sender)
    }

    // MARK: - Insert

    /// A page break is U+000C followed by a paragraph break, so the text after it starts a new
    /// paragraph (as in Word); the layout delegate moves that paragraph to the next page.
    @objc func insertPageBreak(_ sender: Any?) {
        insertText("\u{000C}\n", replacementRange: selectedRange())
    }

    @objc func insertDate(_ sender: Any?) {
        let locale = isHebrewUI ? "he_IL" : Locale.current.identifier
        insertText(DateText.gregorian(Date(), localeIdentifier: locale), replacementRange: selectedRange())
    }

    @objc func insertHebrewDate(_ sender: Any?) {
        insertText(DateText.hebrewCalendar(Date()), replacementRange: selectedRange())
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
        attributed.addAttributes(typingAttributes.filter { $0.key == .paragraphStyle }, range: NSRange(location: 0, length: attributed.length))
        insertText(attributed, replacementRange: selectedRange())
    }

    @objc func insertLinkFromPanel(_ sender: Any?) {
        guard let window, let storage = textStorage else { return }
        var sel = selectedRange()
        var existing = attributeAtSelection(.link)
        // Editing from a caret inside a link should preserve the displayed text.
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
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                var text = field.stringValue.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return }
                if !text.contains(":") { text = (text.contains("@") ? "mailto:" : "https://") + text }
                guard let url = URL(string: text) else { NSSound.beep(); return }
                if sel.length > 0 {
                    self.setSelectedRange(sel)
                    self.setCharacterAttribute(.link, url, actionName: L("Link"))
                } else {
                    var attrs = self.typingAttributes
                    attrs[.link] = url
                    self.insertText(NSAttributedString(string: field.stringValue, attributes: attrs), replacementRange: sel)
                }
            case .alertThirdButtonReturn:
                var range = sel
                if range.length == 0, sel.location < storage.length {
                    _ = storage.attribute(.link, at: sel.location, longestEffectiveRange: &range,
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

    /// Inserts an empty table (rows × columns) at the insertion point.
    func insertTable(rows: Int, columns: Int) {
        guard rows > 0, columns > 0, let storage = textStorage else { return }
        let table = NSTextTable()
        table.numberOfColumns = columns
        table.layoutAlgorithm = .automaticLayoutAlgorithm
        table.collapsesBorders = true
        table.hidesEmptyCells = false

        let baseStyle = currentParagraphStyle
        let font = (typingAttributes[.font] as? NSFont) ?? TextDefaults.bodyFont()
        let result = NSMutableAttributedString()

        let ns = storage.mutableString
        let insertion = selectedRange()
        let para = ns.paragraphRange(for: NSRange(location: insertion.location, length: 0))
        // Tables must start on a new paragraph.
        let needsLeadingBreak = insertion.location != para.location
        if needsLeadingBreak {
            result.append(NSAttributedString(string: "\n", attributes: typingAttributes))
        }
        for r in 0..<rows {
            for c in 0..<columns {
                let block = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                block.setWidth(0.5, type: .absoluteValueType, for: .border)
                block.setBorderColor(NSColor(calibratedWhite: 0.45, alpha: 1))
                block.setWidth(4, type: .absoluteValueType, for: .padding)
                block.setValue(100.0 / CGFloat(columns), type: .percentageValueType, for: .width)
                let ps = NSMutableParagraphStyle()
                ps.baseWritingDirection = baseStyle.baseWritingDirection
                ps.textBlocks = [block]
                result.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: ps, .font: font, .foregroundColor: NSColor.black]))
            }
        }
        // At the end of the document add a normal paragraph so typing can continue below the table.
        if NSMaxRange(insertion) >= ns.length {
            var attrs = TextDefaults.typingAttributes()
            let ps = baseStyle.mutableCopy() as! NSMutableParagraphStyle
            ps.textBlocks = []
            attrs[.paragraphStyle] = ps.copy()
            result.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        guard shouldChangeText(in: insertion, replacementString: result.string) else { return }
        storage.replaceCharacters(in: insertion, with: result)
        didChangeText()
        undoManager?.setActionName(L("Insert Table"))
        // Caret into the first cell.
        setSelectedRange(NSRange(location: insertion.location + (needsLeadingBreak ? 1 : 0), length: 0))
    }

    // MARK: - State for the ribbon / menus

    func formattingState() -> FormattingState {
        var s = FormattingState()
        let f = currentFont
        let traits = NSFontManager.shared.traits(of: f)
        s.fontFamily = f.familyName ?? f.fontName
        s.fontSize = f.pointSize
        s.bold = traits.contains(.boldFontMask)
        s.italic = traits.contains(.italicFontMask)
        s.underline = ((attributeAtSelection(.underlineStyle) as? Int) ?? 0) != 0
        s.strikethrough = ((attributeAtSelection(.strikethroughStyle) as? Int) ?? 0) != 0
        let ps = currentParagraphStyle
        s.alignment = ps.alignment
        s.explicitDirection = ps.baseWritingDirection
        s.resolvedDirection = resolvedParagraphDirection
        s.styleId = attributeAtSelection(.ktavStyle) as? String
        if s.styleId == nil, ps.headerLevel > 0 { s.styleId = StyleCatalog.style(headingLevel: ps.headerLevel)?.id }
        let ns = textStorage?.mutableString ?? NSMutableString(string: "")
        let para = ns.paragraphRange(for: NSRange(location: min(selectedRange().location, ns.length), length: 0))
        s.listKind = ListMarker.parse(ns.substring(with: para))?.kind
        return s
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // While a sheet is open, menu shortcuts must not edit the hidden document behind it.
        if window?.attachedSheet != nil { return false }
        guard let action = item.action else { return super.validateMenuItem(item) }
        switch action {
        case #selector(makeParagraphsRightToLeft(_:)):
            item.state = currentParagraphStyle.baseWritingDirection == .rightToLeft ? .on : .off
            return isEditable
        case #selector(makeParagraphsLeftToRight(_:)):
            item.state = currentParagraphStyle.baseWritingDirection == .leftToRight ? .on : .off
            return isEditable
        case #selector(makeParagraphsNaturalDirection(_:)):
            item.state = currentParagraphStyle.baseWritingDirection == .natural ? .on : .off
            return isEditable
        case #selector(toggleBold(_:)):
            item.state = NSFontManager.shared.traits(of: currentFont).contains(.boldFontMask) ? .on : .off
            return isEditable
        case #selector(toggleItalic(_:)):
            item.state = NSFontManager.shared.traits(of: currentFont).contains(.italicFontMask) ? .on : .off
            return isEditable
        case #selector(toggleStrikethrough(_:)):
            item.state = ((attributeAtSelection(.strikethroughStyle) as? Int) ?? 0) != 0 ? .on : .off
            return isEditable
        case #selector(applyStyleFromSender(_:)):
            let current = formattingState().styleId ?? "Normal"
            item.state = (item.representedObject as? String) == current ? .on : .off
            return isEditable
        case #selector(setLineSpacing(_:)):
            let m = currentParagraphStyle.lineHeightMultiple
            item.state = abs((m == 0 ? 1 : m) * 100 - CGFloat(item.tag)) < 1 ? .on : .off
            return isEditable
        case #selector(toggleBulletList(_:)), #selector(toggleNumberedList(_:)), #selector(toggleHebrewList(_:)):
            let kind = formattingState().listKind
            let mine: ListKind = action == #selector(toggleBulletList(_:)) ? .bullet
                : action == #selector(toggleNumberedList(_:)) ? .decimal : .hebrew
            item.state = kind == mine ? .on : .off
            return isEditable
        case #selector(editTable(_:)):
            guard let cell = currentCell, isEditable, cell.rowSpan == 1, cell.columnSpan == 1,
                  let edit = TableEdit(rawValue: item.tag) else { return false }
            switch edit {
            case .rowBelow: return true
            case .columnAfter: return cell.table.numberOfColumns < 63
            default: return cell.table.numberOfColumns > 1
            }
        case #selector(paragraphOptions(_:)), #selector(insertPageBreak(_:)), #selector(insertDate(_:)), #selector(insertHebrewDate(_:)),
             #selector(insertImageFromFile(_:)), #selector(insertLinkFromPanel(_:)), #selector(applyTextColor(_:)),
             #selector(applyHighlight(_:)), #selector(increaseIndent(_:)), #selector(decreaseIndent(_:)),
             #selector(clearFormatting(_:)), #selector(applyFontFamily(_:)), #selector(increaseFontSize(_:)),
             #selector(decreaseFontSize(_:)):
            return isEditable
        default:
            return super.validateMenuItem(item)
        }
    }
}
