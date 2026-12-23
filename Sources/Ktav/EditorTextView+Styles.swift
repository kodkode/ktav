import AppKit
import KtavCore

/// Word styles: the document's paragraph and character styles (`KtavDocument.styles`), applied
/// like Word applies them.
extension EditorTextView {

    var ktavDocument: KtavDocument? { window?.windowController?.document as? KtavDocument }

    /// The last built-in style set (built on a miss in `style(id:)`, possibly on every validation).
    private static var builtInCache: (family: String, size: Double, rtl: Bool, styles: [DocStyle])?

    /// Word's built-in styles in the document's body font (or the user's default font).
    func builtInStyles() -> [DocStyle] {
        let normal = ktavDocument?.styles.normal
        let family = normal?.run.fontFamily ?? settings.defaultFontFamily
        let size = normal?.run.fontSize ?? settings.defaultFontSize
        let rtl = TextDefaults.defaultWritingDirection == .rightToLeft
        if let c = Self.builtInCache, c.family == family, c.size == size, c.rtl == rtl { return c.styles }
        let styles = WordStyles.builtIn(bodyFont: family, bodySize: size, rtl: rtl)
        Self.builtInCache = (family, size, rtl, styles)
        return styles
    }

    /// The document's styles (Word's built-in set when there is no document).
    var documentStyles: [DocStyle] {
        if let styles = ktavDocument?.styles, !styles.isEmpty { return styles }
        return builtInStyles()
    }

    /// A style by id (ids of older Ktav versions are mapped). A Word built-in id the document
    /// doesn't use resolves to the document's own style of that role — a file from a localized Word
    /// has them under other ids (Hebrew Word: Normal "a", Heading 1 "1") — by the default flag, the
    /// heading level, then the built-in name; built-in styles the document lacks are found too.
    func style(id: String) -> DocStyle? {
        let resolved = WordStyles.legacyIds[id] ?? id
        let styles = documentStyles
        if let s = styles.style(id: resolved) { return s }
        if resolved == "Normal", let normal = styles.normal { return normal }
        if resolved.hasPrefix("Heading"), let level = Int(resolved.dropFirst("Heading".count)), (1...9).contains(level),
           let heading = styles.heading(level) {
            return heading
        }
        guard let builtIn = builtInStyles().style(id: resolved) else { return nil }
        if builtIn.isDefault, let match = styles.first(where: { $0.kind == builtIn.kind && $0.isDefault }) { return match }
        let name = builtIn.name.lowercased()
        if let match = styles.first(where: { $0.kind == builtIn.kind && $0.name.lowercased() == name }) { return match }
        return builtIn
    }

    var normalStyle: DocStyle? { documentStyles.normal ?? builtInStyles().normal }

    // MARK: - Commands

    /// Home ▸ Styles: the represented string is a style id (paragraph or character style).
    @objc func applyStyleFromSender(_ sender: Any?) {
        guard isEditable, let id = Self.represented(sender) as? String, let style = style(id: id) else { return }
        switch style.kind {
        case .paragraph:
            applyParagraphStyle(style, actionName: L(style.displayName))
        case .character:
            applyCharacterStyle(style)
        case .table:
            NSSound.beep()
        }
    }

    /// Clear All Formatting: the selection loses its character formatting and its paragraphs get
    /// the Normal style.
    @objc func clearFormatting(_ sender: Any?) {
        guard isEditable, let normal = normalStyle else { return }
        let sel = clamped(selectedRange())
        var clear = sel
        if sel.length == 0 {
            let paragraphs = selectedParagraphRanges()
            if let first = paragraphs.first, let last = paragraphs.last {
                clear = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
            }
        }
        applyParagraphStyle(normal, clearing: clear, actionName: L("Clear Formatting"))
        // Typing goes on in Normal's run formatting: direct formatting (including the slanted /
        // stroked stand-ins for italic / bold) goes, Normal's own extras (cs font…) stay.
        let rtl = resolvedParagraphDirection == .rightToLeft
        let base = AttributeMapping.runAttributes(rtl ? Self.complexRun(normal.run) ?? normal.run : normal.run)
        var ta = typingAttributes
        for k in [NSAttributedString.Key.underlineStyle, .strikethroughStyle, .backgroundColor, .superscript,
                  .baselineOffset, .shadow, .kern, .obliqueness, .expansion, .strokeWidth, .ktavCharacterStyle, .ktavRunExtras] {
            ta[k] = base[k]
        }
        typingAttributes = ta
    }

    // MARK: - Paragraph styles

    /// The paragraph-level attributes of `style` for a paragraph whose current attributes are
    /// `old`: the paragraph keeps its own writing direction, list and table cell and — unless
    /// `keepsSection` is false (a new paragraph made like `old`) — its section break and bookmarks.
    /// Its borders and shading (the paragraph box) become the style's.
    func styleParagraphAttributes(_ style: DocStyle, old: [NSAttributedString.Key: Any],
                                  paragraph: NSRange, keepsSection: Bool = true) -> [NSAttributedString.Key: Any] {
        var boxes = KtavParagraphBlock.Joiner()
        return styleParagraphAttributes(style, old: old, paragraph: paragraph, keepsSection: keepsSection, boxes: &boxes)
    }

    /// As above; `boxes` gives consecutive paragraphs restyled together one box (Word draws
    /// paragraphs with the same borders as one box).
    func styleParagraphAttributes(_ style: DocStyle, old: [NSAttributedString.Key: Any], paragraph: NSRange,
                                  keepsSection: Bool = true,
                                  boxes: inout KtavParagraphBlock.Joiner) -> [NSAttributedString.Key: Any] {
        let oldStyle = old[.paragraphStyle] as? NSParagraphStyle
        let explicit = oldStyle?.baseWritingDirection ?? fallbackParagraphStyle.baseWritingDirection
        let isRTL: Bool
        switch explicit {
        case .rightToLeft: isRTL = true
        case .leftToRight: isRTL = false
        default: isRTL = resolvedDirection(ofParagraphAt: paragraph.location) == .rightToLeft
        }
        var p = style.paragraph
        p.isRTL = isRTL
        p.styleId = style.id
        p.markRun = nil
        let list = old[.ktavList] as? KtavListAttribute
        if let list {
            p.list = list.ref
            p.startIndent = list.levelDefinition.indent
            p.firstLineIndent = -list.levelDefinition.hanging
        } else {
            p.list = nil
        }
        p.sectionBreak = nil
        p.section = nil
        p.bookmarks = []
        var attrs = AttributeMapping.paragraphAttributes(p, list: list?.list, headingLevel: style.headingLevel)
        // The section break (with the section's properties) and bookmarks aren't formatting.
        let fresh = attrs[.ktavParagraphExtras] as? KtavParagraphExtras
        attrs[.ktavParagraphExtras] = keepsSection
            ? KtavParagraphExtras.restyled(fresh, keeping: old[.ktavParagraphExtras] as? KtavParagraphExtras) : fresh
        let ps = Self.mutableStyle(attrs[.paragraphStyle] as? NSParagraphStyle)
        ps.baseWritingDirection = explicit
        // The paragraph stays in its table cell; its box shows the style's borders and shading.
        ps.textBlocks = boxes.textBlocks(oldStyle?.textBlocks ?? [], for: p)
        attrs[.paragraphStyle] = ps.copy()
        attrs[.ktavStyle] = style.id
        return attrs
    }

    /// Applies a paragraph style to the selected paragraphs (undoable). Run formatting is reset to
    /// the style, except — as in Word — character styles, superscript/subscript, links, and direct
    /// bold/italic/underline that covers less than half of a paragraph. Inside `clearing`
    /// (Clear Formatting) all character formatting is reset.
    func applyParagraphStyle(_ style: DocStyle, clearing: NSRange? = nil, actionName: String) {
        guard isEditable, let storage = textStorage else { return }
        let paragraphs = selectedParagraphRanges()
        let real = paragraphs.map(clamped).filter { $0.length > 0 }
        let baseRun = AttributeMapping.runAttributes(style.run)
        // Right-to-left (complex-script) text takes the style's cs font and size.
        let complexRun = Self.complexRun(style.run).map { AttributeMapping.runAttributes($0) }
        let normal = normalStyle
        // Character styles inside the paragraphs may need the split too (their cs font vs Normal's).
        let splitsScripts = complexRun != nil || normal.map { Self.complexRun($0.run) != nil } ?? false
        breakUndoCoalescing()
        // Consecutive paragraphs with the style's borders share one box.
        var boxes = KtavParagraphBlock.Joiner()
        var previousEnd: Int?
        if !real.isEmpty, shouldChangeText(inRanges: real.map { NSValue(range: $0) }, replacementStrings: nil) {
            storage.beginEditing()
            for p in real {
                if previousEnd != p.location { boxes.reset() }
                previousEnd = NSMaxRange(p)
                let old = paragraphAttributes(of: p)
                let oldStyle = (old[.ktavStyle] as? String).flatMap { self.style(id: $0) }
                let newParagraph = styleParagraphAttributes(style, old: old, paragraph: p, boxes: &boxes)
                let scripts = splitsScripts
                    ? scriptPieces(of: p, paragraphIsRTL: resolvedDirection(ofParagraphAt: p.location) == .rightToLeft) : []
                for (range, var attrs) in restyledRuns(in: p, oldStyle: oldStyle, baseRun: baseRun, complexRun: complexRun,
                                                       scripts: scripts, normal: normal, clearing: clearing) {
                    for k in Self.paragraphKeys { attrs[k] = newParagraph[k] }
                    storage.setAttributes(attrs, range: range)
                }
            }
            storage.endEditing()
            didChangeText()
            undoManager?.setActionName(actionName)
        }
        if let last = paragraphs.first(where: { $0.length == 0 }) {
            // The empty last paragraph: its formatting is the typing attributes.
            let rtl = resolvedDirection(ofParagraphAt: last.location) == .rightToLeft
            var attrs = rtl ? complexRun ?? baseRun : baseRun
            if previousEnd != last.location { boxes.reset() }
            for (k, v) in styleParagraphAttributes(style, old: paragraphAttributes(of: last), paragraph: last, boxes: &boxes) {
                attrs[k] = v
            }
            typingAttributes = attrs
        } else {
            refreshTypingAttributesFromText()
        }
    }

    /// The run formatting a style gives right-to-left (complex-script) text — its `w:cs` font and
    /// `w:szCs` size — or nil when that is the same as its Latin formatting.
    static func complexRun(_ run: DocRun) -> DocRun? {
        let family = run.csFontFamily.flatMap { $0.isEmpty ? nil : $0 }
        let size = run.csFontSize.flatMap { $0 > 0 ? $0 : nil }
        guard (family != nil && family != run.fontFamily) || (size != nil && size != run.fontSize) else { return nil }
        var r = run
        if let family { r.fontFamily = family }
        if let size { r.fontSize = size }
        r.csFontFamily = nil
        r.csFontSize = nil
        return r
    }

    /// `paragraph` split into right-to-left and left-to-right script pieces (in order, covering it),
    /// as Word stores mixed Hebrew/English text: neutral characters (spaces, digits, punctuation)
    /// take the direction of the strong text on both sides, else the paragraph's
    /// (`BidiDetector.scriptRuns`).
    func scriptPieces(of paragraph: NSRange, paragraphIsRTL: Bool) -> [(range: NSRange, isRTL: Bool)] {
        guard let s = textStorage?.mutableString else { return [] }
        let p = clamped(paragraph)
        guard p.length > 0 else { return [] }
        let text = s.substring(with: p)
        // Most paragraphs are in one script: no per-character work beyond the scan.
        if !paragraphIsRTL, !BidiDetector.containsRTL(text) { return [(p, false)] }
        var result: [(range: NSRange, isRTL: Bool)] = []
        var location = p.location
        let end = NSMaxRange(p)
        for run in BidiDetector.scriptRuns(text, paragraphIsRTL: paragraphIsRTL) {
            let length = min(run.text.utf16.count, end - location)
            guard length > 0 else { continue }
            if let last = result.last, last.isRTL == run.isRTL {
                result[result.count - 1].range.length += length
            } else {
                result.append((NSRange(location: location, length: length), run.isRTL))
            }
            location += length
        }
        if location < end {
            // Never leave a gap (the pieces must cover the paragraph).
            if result.isEmpty {
                result.append((NSRange(location: location, length: end - location), paragraphIsRTL))
            } else {
                result[result.count - 1].range.length += end - location
            }
        }
        return result
    }

    /// Script pieces of `range`, which may span paragraphs (each split with its own direction).
    func scriptPieces(in range: NSRange) -> [(range: NSRange, isRTL: Bool)] {
        let r = clamped(range)
        var result: [(range: NSRange, isRTL: Bool)] = []
        var location = r.location
        while location < NSMaxRange(r) {
            let paragraph = paragraphRange(at: location)
            guard NSMaxRange(paragraph) > location else { break }
            let rtl = resolvedDirection(ofParagraphAt: paragraph.location) == .rightToLeft
            for piece in scriptPieces(of: paragraph, paragraphIsRTL: rtl) {
                let part = NSIntersectionRange(piece.range, r)
                if part.length > 0 { result.append((part, piece.isRTL)) }
            }
            location = NSMaxRange(paragraph)
        }
        return result
    }

    /// The parts of `range` in each script piece. `index` is a cursor into `scripts` that only moves
    /// forward (ranges are visited in order). No pieces: one left-to-right part.
    private static func split(_ range: NSRange, scripts: [(range: NSRange, isRTL: Bool)],
                              index: inout Int) -> [(NSRange, Bool)] {
        guard !scripts.isEmpty else { return [(range, false)] }
        while index < scripts.count - 1, NSMaxRange(scripts[index].range) <= range.location { index += 1 }
        var parts: [(NSRange, Bool)] = []
        var i = index
        while i < scripts.count, scripts[i].range.location < NSMaxRange(range) {
            let part = NSIntersectionRange(scripts[i].range, range)
            if part.length > 0 { parts.append((part, scripts[i].isRTL)) }
            i += 1
        }
        return parts.isEmpty ? [(range, scripts[index].isRTL)] : parts
    }

    /// The character attributes of `paragraph`'s runs after applying a paragraph style.
    /// `scripts` (from `scriptPieces`, empty when no script needs other fonts) splits the runs:
    /// right-to-left pieces start from `complexRun`.
    private func restyledRuns(in paragraph: NSRange, oldStyle: DocStyle?, baseRun: [NSAttributedString.Key: Any],
                              complexRun: [NSAttributedString.Key: Any]?, scripts: [(range: NSRange, isRTL: Bool)],
                              normal: DocStyle?, clearing: NSRange?) -> [(NSRange, [NSAttributedString.Key: Any])] {
        guard let storage = textStorage else { return [] }
        let content = contentRange(of: paragraph)
        let oldBold = oldStyle?.run.bold ?? false
        let oldItalic = oldStyle?.run.italic ?? false
        let oldUnderline = (oldStyle?.run.underline ?? false) || (oldStyle?.run.doubleUnderline ?? false)

        // Direct formatting that covers less than half of the paragraph survives (Word).
        var bold = 0, italic = 0, underline = 0
        if content.length > 0 {
            storage.enumerateAttributes(in: content, options: []) { attrs, r, _ in
                let t = Self.basicTraits(attrs)
                if t.bold != oldBold { bold += r.length }
                if t.italic != oldItalic { italic += r.length }
                if t.underline != oldUnderline { underline += r.length }
            }
        }
        let keepBold = bold * 2 < content.length
        let keepItalic = italic * 2 < content.length
        let keepUnderline = underline * 2 < content.length
        let fm = NSFontManager.shared

        var result: [(NSRange, [NSAttributedString.Key: Any])] = []
        var scriptIndex = 0
        storage.enumerateAttributes(in: paragraph, options: []) { attrs, run, _ in
            var pieces: [(range: NSRange, cleared: Bool, rtl: Bool)] = []
            for (part, cleared) in Self.split(run, by: clearing) {
                for (piece, rtl) in Self.split(part, scripts: scripts, index: &scriptIndex) { pieces.append((piece, cleared, rtl)) }
            }
            for (piece, cleared, rtl) in pieces {
                var n = rtl ? complexRun ?? baseRun : baseRun
                for k in [NSAttributedString.Key.link, .ktavAnchor, .attachment, .ktavNote, .ktavField, .ktavComplexField,
                          .ktavImageInfo, .toolTip] {
                    if let v = attrs[k] { n[k] = v }
                }
                if !cleared {
                    if let id = attrs[.ktavCharacterStyle] as? String, let cs = self.style(id: id), cs.kind == .character {
                        Self.overlayCharacterStyle(cs, on: &n, normal: normal, complex: rtl)
                    }
                    let t = Self.basicTraits(attrs)
                    if var font = n[.font] as? NSFont {
                        if keepBold, t.bold != oldBold {
                            font = t.bold ? fm.convert(font, toHaveTrait: .boldFontMask) : fm.convert(font, toNotHaveTrait: .boldFontMask)
                        }
                        if keepItalic, t.italic != oldItalic {
                            font = t.italic ? fm.convert(font, toHaveTrait: .italicFontMask) : fm.convert(font, toNotHaveTrait: .italicFontMask)
                        }
                        n[.font] = font
                        // A family without the face: the slanted/stroked stand-in follows.
                        if keepBold, t.bold != oldBold { Self.syncSyntheticTrait(.boldFontMask, wanted: t.bold, in: &n) }
                        if keepItalic, t.italic != oldItalic { Self.syncSyntheticTrait(.italicFontMask, wanted: t.italic, in: &n) }
                    }
                    // Hidden text stays hidden (it isn't shown, so restyling must not reveal it).
                    if (attrs[.ktavRunExtras] as? KtavRunExtras)?.hidden == true {
                        n[.ktavRunExtras] = ((n[.ktavRunExtras] as? KtavRunExtras) ?? KtavRunExtras()).with(hidden: true)
                    }
                    if keepUnderline, t.underline != oldUnderline { n[.underlineStyle] = attrs[.underlineStyle] }
                    if let script = attrs[.superscript] as? Int, script != 0 {
                        Self.applyScript(script > 0 ? 1 : -1, to: &n)
                    }
                }
                result.append((piece, n))
            }
        }
        return result
    }

    /// Splits `range` into the parts inside and outside `clearing`.
    private static func split(_ range: NSRange, by clearing: NSRange?) -> [(NSRange, Bool)] {
        guard let clearing, NSIntersectionRange(range, clearing).length > 0 else { return [(range, false)] }
        let inside = NSIntersectionRange(range, clearing)
        var parts: [(NSRange, Bool)] = []
        if inside.location > range.location {
            parts.append((NSRange(location: range.location, length: inside.location - range.location), false))
        }
        parts.append((inside, true))
        if NSMaxRange(inside) < NSMaxRange(range) {
            parts.append((NSRange(location: NSMaxRange(inside), length: NSMaxRange(range) - NSMaxRange(inside)), false))
        }
        return parts
    }

    /// Bold, italic (stand-in faces included, see `hasTrait`) and underline of run attributes.
    static func basicTraits(_ attrs: [NSAttributedString.Key: Any]) -> (bold: Bool, italic: Bool, underline: Bool) {
        let underline = ((attrs[.underlineStyle] as? Int) ?? 0) != 0
        return (hasTrait(.boldFontMask, in: attrs), hasTrait(.italicFontMask, in: attrs), underline)
    }

    /// Typing attributes after a change: those of the text at the insertion point.
    func refreshTypingAttributesFromText() {
        guard let storage = textStorage, storage.length > 0 else { return }
        let sel = clamped(selectedRange())
        let paragraph = paragraphRange(at: sel.location)
        let index = sel.length == 0 && sel.location > paragraph.location ? sel.location - 1 : sel.location
        guard index < storage.length else { return }
        var attrs = storage.attributes(at: index, effectiveRange: nil)
        for k in [NSAttributedString.Key.attachment, .link, .ktavAnchor, .ktavNote, .ktavField, .toolTip] { attrs[k] = nil }
        typingAttributes = attrs
    }

    // MARK: - Character styles

    /// Applies a character style to the selection (or the typing attributes). Applying the
    /// default ("Default Paragraph Font") removes the character style.
    func applyCharacterStyle(_ style: DocStyle) {
        let normal = normalStyle
        let isDefault = style.isDefault || style.id == "DefaultParagraphFont"
        let transform: (inout [NSAttributedString.Key: Any], Bool) -> Void = { attrs, rtl in
            if let oldId = attrs[.ktavCharacterStyle] as? String, let old = self.style(id: oldId), old.kind == .character {
                Self.removeCharacterStyle(old, from: &attrs)
            }
            attrs[.ktavCharacterStyle] = nil
            if !isDefault { Self.overlayCharacterStyle(style, on: &attrs, normal: normal, complex: rtl) }
        }
        // Right-to-left text takes the style's complex-script font and size: split the selection
        // by script only when that differs from the Latin formatting (style or Normal).
        guard Self.complexRun(style.run) != nil || normal.map({ Self.complexRun($0.run) != nil }) ?? false else {
            changeRuns(actionName: L(style.displayName)) { transform(&$0, false) }
            return
        }
        guard let storage = textStorage, isEditable else { return }
        let ranges = (rangesForUserCharacterAttributeChange ?? []).map(\.rangeValue).map(clamped).filter { $0.length > 0 }
        if !ranges.isEmpty, shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: nil) {
            storage.beginEditing()
            for r in ranges {
                var runs: [(NSRange, [NSAttributedString.Key: Any], Bool)] = []
                for piece in scriptPieces(in: r) {
                    storage.enumerateAttributes(in: piece.range, options: []) { attrs, sub, _ in runs.append((sub, attrs, piece.isRTL)) }
                }
                for (sub, attrs, rtl) in runs {
                    var updated = attrs
                    transform(&updated, rtl)
                    storage.setAttributes(updated, range: sub)
                }
            }
            storage.endEditing()
            didChangeText()
            undoManager?.setActionName(L(style.displayName))
        }
        var ta = typingAttributes
        transform(&ta, resolvedParagraphDirection == .rightToLeft)
        typingAttributes = ta
    }

    /// Adds a character style's formatting to run attributes. Family and size count only when they
    /// differ from Normal's (styles are stored fully resolved). `complex`: right-to-left text, which
    /// takes the complex-script font and size of both styles.
    static func overlayCharacterStyle(_ style: DocStyle, on attrs: inout [NSAttributedString.Key: Any], normal: DocStyle?,
                                      complex: Bool = false) {
        let r = complex ? complexRun(style.run) ?? style.run : style.run
        let base = complex ? normal.map { complexRun($0.run) ?? $0.run } : normal?.run
        let fm = NSFontManager.shared
        var font = (attrs[.font] as? NSFont) ?? TextDefaults.bodyFont()
        // Bold/italic before the change, stand-in faces included.
        let bold = r.bold || hasTrait(.boldFontMask, in: attrs)
        let italic = r.italic || hasTrait(.italicFontMask, in: attrs)
        if let family = r.fontFamily, family != base?.fontFamily {
            let made = AttributeMapping.font(family: family, size: Double(font.pointSize), bold: bold, italic: italic)
            font = made.font
            attrs[.ktavFontAlias] = made.alias
        }
        if let size = r.fontSize, size != base?.fontSize, size > 0, ((attrs[.superscript] as? Int) ?? 0) == 0 {
            font = fm.convert(font, toSize: CGFloat(size))
        }
        if r.bold { font = fm.convert(font, toHaveTrait: .boldFontMask) }
        if r.italic { font = fm.convert(font, toHaveTrait: .italicFontMask) }
        attrs[.font] = font
        // A family without the face shows it slanted/stroked (as `AttributeMapping` does).
        syncSyntheticTrait(.boldFontMask, wanted: bold, in: &attrs)
        syncSyntheticTrait(.italicFontMask, wanted: italic, in: &attrs)
        if let hex = r.colorHex, let c = NSColor(hex: hex) { attrs[.foregroundColor] = c }
        if r.doubleUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.double.rawValue
        } else if r.underline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if r.doubleStrikethrough {
            attrs[.strikethroughStyle] = NSUnderlineStyle.double.rawValue
        } else if r.strikethrough {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if let h = r.highlightHex, let c = NSColor(hex: h) { attrs[.backgroundColor] = c }
        if r.characterSpacing != 0 { attrs[.kern] = CGFloat(r.characterSpacing) }
        attrs[.ktavCharacterStyle] = style.id
    }

    /// Removes what a character style added (when replacing it with another).
    static func removeCharacterStyle(_ style: DocStyle, from attrs: inout [NSAttributedString.Key: Any]) {
        let r = style.run
        let fm = NSFontManager.shared
        if var font = attrs[.font] as? NSFont {
            if r.bold { font = fm.convert(font, toNotHaveTrait: .boldFontMask) }
            if r.italic { font = fm.convert(font, toNotHaveTrait: .italicFontMask) }
            attrs[.font] = font
        }
        if r.bold { syncSyntheticTrait(.boldFontMask, wanted: false, in: &attrs) }
        if r.italic { syncSyntheticTrait(.italicFontMask, wanted: false, in: &attrs) }
        if r.colorHex != nil { attrs[.foregroundColor] = NSColor.black }
        if r.underline || r.doubleUnderline { attrs[.underlineStyle] = nil }
        if r.strikethrough || r.doubleStrikethrough { attrs[.strikethroughStyle] = nil }
        if r.highlightHex != nil { attrs[.backgroundColor] = nil }
        if r.characterSpacing != 0 { attrs[.kern] = nil }
    }
}
