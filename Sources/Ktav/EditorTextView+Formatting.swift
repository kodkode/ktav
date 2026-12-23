import AppKit
import KtavCore

/// Formatting copied by the format painter.
struct PaintedFormat {
    var character: [NSAttributedString.Key: Any]
    /// Paragraph formatting, when the source was a paragraph (no selection, or a selection that
    /// includes a paragraph break). Applied only to targets that cover whole paragraphs.
    var paragraph: [NSAttributedString.Key: Any]?
    /// Double-clicked: stays on until Esc or the button is clicked again.
    var sticky: Bool
}

/// Home ▸ Font and Paragraph commands that change formatting.
extension EditorTextView {

    // MARK: - Font

    @objc func toggleBold(_ sender: Any?) { toggleTrait(.boldFontMask, actionName: L("Bold")) }
    @objc func toggleItalic(_ sender: Any?) { toggleTrait(.italicFontMask, actionName: L("Italic")) }

    /// Bold / italic on or off for the selection (as its first character decides). A family
    /// without that face (Arial Hebrew has no italic) gets the slanted / stroked regular face that
    /// `AttributeMapping` uses for it, and loses it again when the trait is turned off.
    func toggleTrait(_ trait: NSFontTraitMask, actionName: String) {
        let fm = NSFontManager.shared
        let has = Self.hasTrait(trait, in: selectionCharacterAttributes)
        let fallback = TextDefaults.bodyFont()
        // Font conversion is a font-matching lookup; a selection has many runs but few fonts.
        var converted: [NSFont: NSFont] = [:]
        changeRuns(actionName: actionName) { attrs in
            let f = (attrs[.font] as? NSFont) ?? fallback
            let made: NSFont
            if let done = converted[f] {
                made = done
            } else {
                made = has ? fm.convert(f, toNotHaveTrait: trait) : fm.convert(f, toHaveTrait: trait)
                converted[f] = made
            }
            attrs[.font] = made
            Self.syncSyntheticTrait(trait, wanted: !has, in: &attrs)
        }
    }

    /// Whether run attributes are bold / italic: the font's face, or the slanted (`.obliqueness`)
    /// / stroked (negative `.strokeWidth`) regular face standing in for a missing one — the same
    /// rule as `AttributeMapping.run(from:)`, which saves them.
    static func hasTrait(_ trait: NSFontTraitMask, in attrs: [NSAttributedString.Key: Any]) -> Bool {
        if let f = attrs[.font] as? NSFont, NSFontManager.shared.traits(of: f).contains(trait) { return true }
        if trait == .boldFontMask { return AttributeMapping.number(attrs[.strokeWidth]) < -0.5 }
        if trait == .italicFontMask { return AttributeMapping.number(attrs[.obliqueness]) > 0.05 }
        return false
    }

    /// Makes the stand-in for a missing bold / italic face agree with `wanted` after the run's font
    /// changed: present when the trait is wanted and the font has no such face, else removed (a
    /// real face never gets it on top).
    static func syncSyntheticTrait(_ trait: NSFontTraitMask, wanted: Bool, in attrs: inout [NSAttributedString.Key: Any]) {
        let hasFace = (attrs[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0).contains(trait) } ?? false
        if trait == .boldFontMask {
            if wanted && !hasFace {
                attrs[.strokeWidth] = AttributeMapping.syntheticBoldStroke
            } else if AttributeMapping.number(attrs[.strokeWidth]) < -0.5 {
                attrs[.strokeWidth] = nil   // a positive width (outlined text) isn't bold: kept
            }
        } else if trait == .italicFontMask {
            if wanted && !hasFace {
                attrs[.obliqueness] = AttributeMapping.syntheticObliqueness
            } else if AttributeMapping.number(attrs[.obliqueness]) > 0.05 {
                attrs[.obliqueness] = nil
            }
        }
    }

    /// Home ▸ Underline ▸ Double Underline (the ribbon offers it when the editor responds to it).
    @objc func toggleDoubleUnderline(_ sender: Any?) {
        let current = (attributeAtSelection(.underlineStyle) as? Int) ?? 0
        let isDouble = NSUnderlineStyle(rawValue: current).contains(.double)
        setCharacterAttribute(.underlineStyle, isDouble ? nil : NSUnderlineStyle.double.rawValue,
                              actionName: L("Double Underline"))
    }

    @objc func toggleStrikethrough(_ sender: Any?) {
        let on = ((attributeAtSelection(.strikethroughStyle) as? Int) ?? 0) != 0
        setCharacterAttribute(.strikethroughStyle, on ? nil : NSUnderlineStyle.single.rawValue, actionName: L("Strikethrough"))
    }

    /// The represented string (or a pop-up's title) is the family. Families that aren't installed
    /// show a look-alike and keep their name for saving, as when opening a .docx.
    @objc func applyFontFamily(_ sender: Any?) {
        guard let family = (Self.represented(sender) as? String) ?? (sender as? NSPopUpButton)?.titleOfSelectedItem
                ?? (sender as? NSComboBox)?.stringValue,
              !family.isEmpty else { return }
        // The new font depends only on size, bold and italic: look each combination up once.
        struct Key: Hashable { let size: CGFloat; let bold: Bool; let italic: Bool }
        var made: [Key: (font: NSFont, alias: KtavFontAlias?)] = [:]
        changeRuns(actionName: L("Font")) { attrs in
            let font = (attrs[.font] as? NSFont) ?? TextDefaults.bodyFont()
            // Bold/italic shown with a stand-in face count too (the new family may have the face).
            let key = Key(size: font.pointSize, bold: Self.hasTrait(.boldFontMask, in: attrs),
                          italic: Self.hasTrait(.italicFontMask, in: attrs))
            let result: (font: NSFont, alias: KtavFontAlias?)
            if let cached = made[key] {
                result = cached
            } else {
                result = AttributeMapping.font(family: family, size: Double(key.size), bold: key.bold, italic: key.italic)
                made[key] = result
            }
            attrs[.font] = result.font
            attrs[.ktavFontAlias] = result.alias
            Self.syncSyntheticTrait(.boldFontMask, wanted: key.bold, in: &attrs)
            Self.syncSyntheticTrait(.italicFontMask, wanted: key.italic, in: &attrs)
        }
    }

    /// The size a run has in the document (super/subscript text is shown smaller).
    static func nominalFontSize(of attrs: [NSAttributedString.Key: Any]) -> CGFloat {
        let font = attrs[.font] as? NSFont
        if ((attrs[.superscript] as? Int) ?? 0) != 0 {
            if let n = (attrs[.ktavRunExtras] as? KtavRunExtras)?.scriptNominalSize, n > 0 { return CGFloat(n) }
            if let f = font { return (f.pointSize / AttributeMapping.scriptScale * 2).rounded() / 2 }
        }
        return font?.pointSize ?? CGFloat(KtavSettings.shared.defaultFontSize)
    }

    /// Converted fonts by (font, shown size), for commands that resize many runs at once.
    struct FontSizeCache {
        private struct Key: Hashable { let font: NSFont; let size: CGFloat }
        private var fonts: [Key: NSFont] = [:]

        mutating func font(_ font: NSFont, toSize size: CGFloat) -> NSFont {
            let key = Key(font: font, size: size)
            if let done = fonts[key] { return done }
            let made = NSFontManager.shared.convert(font, toSize: size)
            fonts[key] = made
            return made
        }
    }

    static func setNominalFontSize(_ size: CGFloat, in attrs: inout [NSAttributedString.Key: Any]) {
        var cache = FontSizeCache()
        setNominalFontSize(size, in: &attrs, cache: &cache)
    }

    static func setNominalFontSize(_ size: CGFloat, in attrs: inout [NSAttributedString.Key: Any],
                                   cache: inout FontSizeCache) {
        let font = (attrs[.font] as? NSFont) ?? TextDefaults.bodyFont()
        if ((attrs[.superscript] as? Int) ?? 0) != 0 {
            attrs[.font] = cache.font(font, toSize: size * AttributeMapping.scriptScale)
            let extras = (attrs[.ktavRunExtras] as? KtavRunExtras) ?? KtavRunExtras()
            attrs[.ktavRunExtras] = extras.withNominalSize(Double(size))
        } else {
            attrs[.font] = cache.font(font, toSize: size)
        }
    }

    func applyFontSize(_ size: CGFloat) {
        guard size >= 1, size <= 1638 else { return }
        var cache = FontSizeCache()
        changeRuns(actionName: L("Font Size")) { attrs in Self.setNominalFontSize(size, in: &attrs, cache: &cache) }
    }

    @objc func increaseFontSize(_ sender: Any?) { stepFontSize(up: true) }
    @objc func decreaseFontSize(_ sender: Any?) { stepFontSize(up: false) }

    /// Word's Grow/Shrink Font sizes: 8 9 10 10.5 11 12 14 16 18 20 22 24 26 28 36 48 72, then
    /// tens; below 8 in steps of one point.
    static func steppedFontSize(_ current: CGFloat, up: Bool) -> CGFloat {
        let sizes = TextDefaults.fontSizes
        let smallest = sizes.first ?? 8
        let largest = sizes.last ?? 72
        if up {
            if current < smallest - 0.01 { return min(smallest, floor(current + 1)) }
            if let next = sizes.first(where: { $0 > current + 0.01 }) { return next }
            return min(1638, (floor(current / 10 + 0.001) + 1) * 10)
        } else {
            if current > largest + 0.01 { return max(largest, (ceil(current / 10 - 0.001) - 1) * 10) }
            if let previous = sizes.last(where: { $0 < current - 0.01 }) { return previous }
            return max(1, ceil(current - 0.001) - 1)
        }
    }

    func stepFontSize(up: Bool) {
        var cache = FontSizeCache()
        changeRuns(actionName: L("Font Size")) { attrs in
            Self.setNominalFontSize(Self.steppedFontSize(Self.nominalFontSize(of: attrs), up: up), in: &attrs, cache: &cache)
        }
    }

    /// The represented colour; nil = Automatic (black).
    @objc func applyTextColor(_ sender: Any?) {
        let color = (Self.represented(sender) as? NSColor) ?? .black
        setCharacterAttribute(.foregroundColor, color, actionName: L("Text Color"))
    }

    /// The represented colour; nil = No Color.
    @objc func applyHighlight(_ sender: Any?) {
        setCharacterAttribute(.backgroundColor, Self.represented(sender) as? NSColor, actionName: L("Highlight"))
    }

    // MARK: - Superscript / subscript

    @objc func toggleSuperscript(_ sender: Any?) { toggleScript(1, actionName: L("Superscript")) }
    @objc func toggleSubscript(_ sender: Any?) { toggleScript(-1, actionName: L("Subscript")) }

    /// Word-style: the text is shown at `AttributeMapping.scriptScale` of its size, which is kept
    /// in `KtavRunExtras.scriptNominalSize`. Toggling off restores the size.
    func toggleScript(_ value: Int, actionName: String) {
        let current = (attributeAtSelection(.superscript) as? Int) ?? 0
        let isOn = value > 0 ? current > 0 : current < 0
        let target = isOn ? 0 : value
        changeRuns(actionName: actionName) { attrs in Self.applyScript(target, to: &attrs) }
    }

    /// Sets `.superscript` to `value` (1, −1 or 0) and adjusts the shown size.
    static func applyScript(_ value: Int, to attrs: inout [NSAttributedString.Key: Any]) {
        let fm = NSFontManager.shared
        let current = (attrs[.superscript] as? Int) ?? 0
        let font = (attrs[.font] as? NSFont) ?? TextDefaults.bodyFont()
        let extras = attrs[.ktavRunExtras] as? KtavRunExtras
        let nominal = nominalFontSize(of: attrs)
        if value == 0 {
            guard current != 0 else { return }
            attrs[.superscript] = nil
            attrs[.font] = fm.convert(font, toSize: nominal)
            attrs[.ktavRunExtras] = extras?.withNominalSize(nil)
        } else {
            attrs[.superscript] = value > 0 ? 1 : -1
            // Switching between superscript and subscript keeps the size.
            if current == 0 { attrs[.font] = fm.convert(font, toSize: nominal * AttributeMapping.scriptScale) }
            attrs[.ktavRunExtras] = (extras ?? KtavRunExtras()).withNominalSize(Double(nominal))
            attrs[.baselineOffset] = nil
        }
    }

    // MARK: - Change Case

    /// Tag 0 Sentence case, 1 lowercase, 2 UPPERCASE, 3 Capitalize Each Word, 4 tOGGLE cASE.
    /// Without a selection, the word at the insertion point changes. Hebrew has no case.
    @objc func changeCase(_ sender: Any?) {
        guard isEditable, let storage = textStorage else { return }
        let mode = Self.tag(of: sender)
        guard (0...4).contains(mode) else { return }
        var range = clamped(selectedRange())
        let originalSelection = range
        if range.length == 0 { range = clamped(selectionRange(forProposedRange: range, granularity: .selectByWord)) }
        guard range.length > 0 else { return }
        let s = storage.mutableString

        // Context before the range: start of a sentence? inside a word?
        var sentenceStart = true
        var inWord = false
        var i = range.location - 1
        if i >= 0 { inWord = Self.isWordCharacter(s.character(at: i)) }
        while i >= 0 {
            let c = s.character(at: i)
            if Self.isParagraphBreak(c) { break }
            if let scalar = Unicode.Scalar(c), CharacterSet.whitespaces.contains(scalar) { i -= 1; continue }
            sentenceStart = c == 0x2E || c == 0x21 || c == 0x3F   // . ! ?
            break
        }

        let original = storage.attributedSubstring(from: range)
        let changed = Self.changingCase(of: original, mode: mode, sentenceStart: sentenceStart, inWord: inWord)
        guard changed.string != original.string else { return }
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: changed.string) else { return }
        storage.replaceCharacters(in: range, with: changed)
        didChangeText()
        undoManager?.setActionName(L("Change Case"))
        if originalSelection.length > 0 {
            setSelectedRange(NSRange(location: range.location, length: changed.length))
        } else {
            let delta = originalSelection.location >= NSMaxRange(range) ? changed.length - range.length : 0
            setSelectedRange(clamped(NSRange(location: originalSelection.location + delta, length: 0)))
        }
    }

    private static func isWordCharacter(_ c: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(c) else { return true }   // surrogate: part of a letter
        return CharacterSet.alphanumerics.contains(scalar) || c == 0x27 || c == 0x2019
    }

    /// The text with its case changed; attributes are kept per character.
    static func changingCase(of text: NSAttributedString, mode: Int, sentenceStart: Bool, inWord: Bool) -> NSAttributedString {
        let ns = text.string as NSString
        let result = NSMutableAttributedString()
        var atSentenceStart = sentenceStart
        var previousInWord = inWord
        text.enumerateAttributes(in: NSRange(location: 0, length: ns.length), options: []) { attrs, run, _ in
            var out = ""
            var i = run.location
            while i < NSMaxRange(run) {
                let r = ns.rangeOfComposedCharacterSequence(at: i)
                let piece = ns.substring(with: r)
                let scalar = piece.unicodeScalars.first
                let isLetter = scalar.map { CharacterSet.letters.contains($0) } ?? false
                let isDigit = scalar.map { CharacterSet.decimalDigits.contains($0) } ?? false
                switch mode {
                case 0:
                    if isLetter {
                        out += atSentenceStart ? piece.uppercased() : piece.lowercased()
                        atSentenceStart = false
                    } else {
                        out += piece
                        if piece == "." || piece == "!" || piece == "?" || piece == "\n" || piece == "\u{2029}" {
                            atSentenceStart = true
                        } else if isDigit {
                            atSentenceStart = false
                        }
                    }
                case 1: out += piece.lowercased()
                case 2: out += piece.uppercased()
                case 3: out += isLetter ? (previousInWord ? piece.lowercased() : piece.uppercased()) : piece
                default:
                    let upper = piece.uppercased()
                    out += piece == upper ? piece.lowercased() : upper
                }
                previousInWord = isLetter || isDigit || piece == "'" || piece == "\u{2019}"
                i = NSMaxRange(r)
            }
            result.append(NSAttributedString(string: out, attributes: attrs))
        }
        return result
    }

    // MARK: - Format Painter

    static var painter: PaintedFormat?

    static let paintedCharacterKeys: [NSAttributedString.Key] = [
        .font, .foregroundColor, .backgroundColor, .underlineStyle, .underlineColor, .strikethroughStyle,
        .strikethroughColor, .superscript, .baselineOffset, .kern, .ktavRunExtras, .ktavCharacterStyle,
        .ktavFontAlias, .shadow, .obliqueness, .expansion, .strokeWidth, .strokeColor,
    ]

    /// A paintbrush cursor drawn from an SF Symbol (with a white outline for contrast).
    static let painterCursor: NSCursor = {
        let canvas = NSSize(width: 22, height: 22)
        guard let symbol = NSImage(systemSymbolName: "paintbrush.pointed.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)) else {
            return NSCursor.iBeam
        }
        func tinted(_ color: NSColor) -> NSImage {
            NSImage(size: symbol.size, flipped: false) { rect in
                symbol.draw(in: rect)
                color.set()
                rect.fill(using: .sourceAtop)
                return true
            }
        }
        let white = tinted(.white)
        let black = tinted(.black)
        let image = NSImage(size: canvas, flipped: false) { _ in
            let origin = NSPoint(x: 3, y: 3)
            for dx in [-1.0, 0, 1] {
                for dy in [-1.0, 0, 1] where dx != 0 || dy != 0 {
                    white.draw(at: NSPoint(x: origin.x + dx, y: origin.y + dy), from: .zero, operation: .sourceOver, fraction: 1)
                }
            }
            black.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        // The brush tip is at the bottom left (cursor coordinates start at the top left).
        return NSCursor(image: image, hotSpot: NSPoint(x: 3, y: canvas.height - 3))
    }()

    /// Copies the formatting of the selection; the next selection made with the mouse receives it.
    /// Clicking the button again (or Esc) cancels; double-clicking keeps it on.
    @objc func formatPainter(_ sender: Any?) {
        // clickCount is only valid for mouse events (a keyboard shortcut must not raise).
        var doubleClick = false
        if let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp {
            doubleClick = event.clickCount >= 2
        }
        if Self.painter != nil {
            if doubleClick {
                Self.painter?.sticky = true
            } else {
                endFormatPainter()
            }
            return
        }
        guard let storage = textStorage else { return }
        let sel = clamped(selectedRange())
        let source = sel.length > 0 && sel.location < storage.length
            ? storage.attributes(at: sel.location, effectiveRange: nil) : typingAttributes
        var character: [NSAttributedString.Key: Any] = [:]
        for k in Self.paintedCharacterKeys { character[k] = source[k] }
        var includesParagraph = sel.length == 0
        if sel.length > 0 {
            let s = storage.mutableString
            var i = sel.location
            while i < NSMaxRange(sel), !includesParagraph {
                includesParagraph = Self.isParagraphBreak(s.character(at: i))
                i += 1
            }
        }
        let paragraph = includesParagraph ? paragraphAttributes(of: paragraphRange(at: sel.location)) : nil
        Self.painter = PaintedFormat(character: character, paragraph: paragraph, sticky: doubleClick)
        updatePainterCursor()
    }

    func endFormatPainter() {
        Self.painter = nil
        updatePainterCursor()
        // The ribbon's Format Painter button un-presses now (Esc doesn't change the selection).
        (window?.windowController as? DocumentWindowController)?.refreshFormatting()
    }

    private func updatePainterCursor() {
        let views = layoutManager?.textContainers.compactMap(\.textView) ?? [self]
        for tv in views { tv.window?.invalidateCursorRects(for: tv) }
        (Self.painter != nil ? Self.painterCursor : NSCursor.iBeam).set()
    }

    /// After a mouse click or drag: paint the new selection (or the clicked word).
    func finishFormatPainterClick() {
        guard let format = Self.painter else { return }
        var target = clamped(selectedRange())
        if target.length == 0 {
            let word = clamped(selectionRange(forProposedRange: target, granularity: .selectByWord))
            if word.length > 0, let s = textStorage?.mutableString,
               !(s.substring(with: word).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                target = word
            }
        }
        applyPaintedFormat(format, to: target)
        if !format.sticky { endFormatPainter() }
    }

    func applyPaintedFormat(_ format: PaintedFormat, to target: NSRange) {
        guard isEditable, let storage = textStorage else { return }
        breakUndoCoalescing()
        var changed = false
        if target.length > 0, shouldChangeText(in: target, replacementString: nil) {
            storage.beginEditing()
            var runs: [(NSRange, [NSAttributedString.Key: Any])] = []
            storage.enumerateAttributes(in: target, options: []) { attrs, r, _ in runs.append((r, attrs)) }
            for (r, attrs) in runs {
                var updated = attrs
                for k in Self.paintedCharacterKeys { updated[k] = format.character[k] }
                storage.setAttributes(updated, range: r)
            }
            storage.endEditing()
            didChangeText()
            changed = true
        }
        if let paragraphFormat = format.paragraph {
            // Paragraph formatting goes to targets that cover whole paragraphs (or an empty one).
            let first = paragraphRange(at: target.location)
            let containsBreak = NSMaxRange(target) > NSMaxRange(contentRange(of: first)) && target.length > 0
            let coversFirst = target.location <= first.location && NSMaxRange(target) >= NSMaxRange(contentRange(of: first))
            if containsBreak || coversFirst {
                let s = storage.mutableString
                let paragraphs: [NSRange]
                if target.length > 0 {
                    let union = s.paragraphRange(for: target)
                    var list: [NSRange] = []
                    var p = union.location
                    while p < NSMaxRange(union) {
                        let para = s.paragraphRange(for: NSRange(location: p, length: 0))
                        list.append(para)
                        if NSMaxRange(para) <= p { break }
                        p = NSMaxRange(para)
                    }
                    paragraphs = list
                } else {
                    paragraphs = [first]
                }
                let fallback = fallbackParagraphStyle
                let sourceStyle = (paragraphFormat[.paragraphStyle] as? NSParagraphStyle) ?? fallback
                let sourceExtras = paragraphFormat[.ktavParagraphExtras] as? KtavParagraphExtras
                let sourceBox = KtavParagraphBlock.box(in: sourceStyle.textBlocks)
                // Consecutive painted paragraphs share one box, as in Word.
                var boxes = KtavParagraphBlock.Joiner()
                var previousEnd: Int?
                changeParagraphs(paragraphs, actionName: nil) { attrs, range in
                    let targetStyle = attrs[.paragraphStyle] as? NSParagraphStyle
                    let targetExtras = attrs[.ktavParagraphExtras] as? KtavParagraphExtras
                    for k in Self.paragraphKeys { attrs[k] = paragraphFormat[k] }
                    // Section breaks and bookmarks aren't formatting: the target keeps its own.
                    attrs[.ktavParagraphExtras] = KtavParagraphExtras.restyled(sourceExtras, keeping: targetExtras)
                    // The paragraph stays in its own table cell, if any; its box shows the
                    // source's borders and shading.
                    let ps = Self.mutableStyle(sourceStyle)
                    let rtl = ps.baseWritingDirection == .rightToLeft
                        || (ps.baseWritingDirection == .natural
                            && self.resolvedDirection(ofParagraphAt: range.location) == .rightToLeft)
                    if previousEnd != range.location { boxes.reset() }
                    previousEnd = NSMaxRange(range)
                    let box = KtavParagraphBlock.boxSource(extras: sourceExtras, box: sourceBox, isRTL: rtl, style: ps)
                    ps.textBlocks = boxes.textBlocks(targetStyle?.textBlocks ?? [], for: box)
                    attrs[.paragraphStyle] = ps.copy()
                }
                changed = true
            }
        }
        if changed {
            undoManager?.setActionName(L("Format Painter"))
            refreshTypingAttributesFromText()
        }
    }

    // MARK: - Paragraph spacing

    @objc func setLineSpacing(_ sender: Any?) {
        let tag = Self.tag(of: sender)
        guard tag > 0 else { return }
        modifyParagraphStyle(actionName: L("Line Spacing")) { ps in
            ps.lineHeightMultiple = tag == 100 ? 0 : CGFloat(tag) / 100
            ps.lineSpacing = 0
            ps.minimumLineHeight = 0
            ps.maximumLineHeight = 0
        }
    }

    /// Add/Remove Space Before Paragraph (12 pt).
    @objc func toggleSpaceBeforeParagraph(_ sender: Any?) {
        let has = currentParagraphStyle.paragraphSpacingBefore > 0
        modifyParagraphStyle(actionName: L("Spacing")) { ps in ps.paragraphSpacingBefore = has ? 0 : 12 }
    }

    /// Add/Remove Space After Paragraph (8 pt).
    @objc func toggleSpaceAfterParagraph(_ sender: Any?) {
        let has = currentParagraphStyle.paragraphSpacing > 0
        modifyParagraphStyle(actionName: L("Spacing")) { ps in ps.paragraphSpacing = has ? 0 : 8 }
    }
}
