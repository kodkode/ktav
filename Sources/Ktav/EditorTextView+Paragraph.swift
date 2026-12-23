import AppKit
import KtavCore

/// Paragraph indents, spacing and tabs set from the ruler and the Layout tab.
extension EditorTextView {

    private static func points(from sender: Any?) -> CGFloat? {
        if let n = represented(sender) as? NSNumber { return CGFloat(n.doubleValue) }
        if let c = sender as? NSControl { return CGFloat(c.doubleValue) }
        return nil
    }

    /// Sets any of the logical indents (points) of the selected paragraphs. `firstLine` is relative
    /// to `start` (negative = hanging).
    /// List items keep their first line at the start indent: the marker hangs before it by the
    /// list level's distance, so only `start` and `end` apply to them.
    func applyIndents(start: CGFloat?, end: CGFloat?, firstLine: CGFloat?) {
        let fallback = fallbackParagraphStyle
        changeParagraphs(selectedParagraphRanges(), actionName: L("Indent")) { attrs, _ in
            let ps = Self.mutableStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback)
            if attrs[.ktavList] != nil {
                if let start {
                    ps.headIndent = max(0, start)
                    ps.firstLineHeadIndent = ps.headIndent
                }
            } else {
                let oldFirst = ps.firstLineHeadIndent - ps.headIndent
                if let start {
                    ps.headIndent = max(0, start)
                    ps.firstLineHeadIndent = max(0, start + (firstLine ?? oldFirst))
                } else if let firstLine {
                    ps.firstLineHeadIndent = max(0, ps.headIndent + firstLine)
                }
            }
            if let end { ps.tailIndent = end > 0 ? -end : 0 }
            attrs[.paragraphStyle] = ps.copy()
        }
    }

    /// Replaces the tab stops of the selected paragraphs.
    func applyTabStops(_ tabs: [NSTextTab]) {
        modifyParagraphStyle(actionName: L("Tabs")) { ps in ps.tabStops = tabs }
    }

    @objc func setStartIndentFromSender(_ sender: Any?) {
        guard let v = Self.points(from: sender) else { return }
        applyIndents(start: v, end: nil, firstLine: nil)
    }

    @objc func setEndIndentFromSender(_ sender: Any?) {
        guard let v = Self.points(from: sender) else { return }
        applyIndents(start: nil, end: v, firstLine: nil)
    }

    @objc func setSpaceBeforeFromSender(_ sender: Any?) {
        guard let v = Self.points(from: sender) else { return }
        modifyParagraphStyle(actionName: L("Spacing")) { ps in ps.paragraphSpacingBefore = max(0, v) }
    }

    @objc func setSpaceAfterFromSender(_ sender: Any?) {
        guard let v = Self.points(from: sender) else { return }
        modifyParagraphStyle(actionName: L("Spacing")) { ps in ps.paragraphSpacing = max(0, v) }
    }

    @objc func applyFontSizeFromSender(_ sender: Any?) {
        guard let v = Self.points(from: sender) else { return }
        applyFontSize(v)
    }

    /// The width a positive `tailIndent` is measured in (it is the line's length from the start
    /// margin): the table cell's content width inside a table, else the text container's width;
    /// nil when not known (a cell that isn't laid out yet).
    func lineWidth(ofParagraph paragraph: NSRange) -> CGFloat? {
        let padding = textContainer?.lineFragmentPadding ?? 0
        let ps = paragraphStyle(of: paragraph)
        guard ps.textBlocks.contains(where: { $0 is NSTextTableBlock }) else {
            return textContainer.map { max(0, $0.size.width - 2 * padding) }
        }
        // In a cell the line fragments span the cell's content area (cheap: no layout is forced).
        guard let lm = layoutManager, paragraph.location < storageLength,
              paragraph.location < lm.firstUnlaidCharacterIndex() else { return nil }
        let glyph = lm.glyphIndexForCharacter(at: paragraph.location)
        guard glyph < lm.numberOfGlyphs else { return nil }
        let rect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
        guard rect.width > 0 else { return nil }
        return max(0, rect.width - 2 * padding)
    }

    // MARK: - Paragraph dialog

    /// Home ▸ Paragraph settings: Word's Paragraph dialog for the selected paragraphs.
    @objc func showParagraphDialog(_ sender: Any?) {
        guard isEditable, let window else { return }
        let paragraph = paragraphRange(at: selectedRange().location)
        let attrs = paragraphAttributes(of: paragraph)
        let ps = (attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallbackParagraphStyle
        var current = ParagraphSettings(style: ps,
                                        rightToLeft: resolvedDirection(ofParagraphAt: paragraph.location) == .rightToLeft,
                                        contextualSpacing: (attrs[.ktavParagraphExtras] as? KtavParagraphExtras)?.contextualSpacing ?? false,
                                        containerWidth: lineWidth(ofParagraph: paragraph) ?? 0)
        if let list = attrs[.ktavList] as? KtavListAttribute {
            // As in Word: a list item's marker hangs before its text.
            current.special = .hanging
            current.specialBy = CGFloat(list.levelDefinition.hanging)
        }
        let sheet = ParagraphSheet(settings: current, units: KtavSettings.shared.units) { [weak self] old, new in
            self?.applyParagraphSettings(from: old, to: new)
        }
        sheet.present(on: window)
    }

    /// Applies what changed in the Paragraph dialog to the selected paragraphs (one undoable step).
    /// Settings the user didn't touch keep each paragraph's own value.
    func applyParagraphSettings(from old: ParagraphSettings, to new: ParagraphSettings) {
        guard old != new else { return }
        let fallback = fallbackParagraphStyle
        let directionChanged = new.rightToLeft != old.rightToLeft
        let indentChanged = new.startIndent != old.startIndent || new.special != old.special || new.specialBy != old.specialBy
        let lineChanged = new.lineRule != old.lineRule || new.lineAt != old.lineAt
        var boxes = KtavParagraphBlock.Joiner()
        var previousEnd: Int?
        changeParagraphs(selectedParagraphRanges(), actionName: L("Paragraph")) { attrs, range in
            let ps = Self.mutableStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback)
            var rtl = self.resolvedDirection(ofParagraphAt: range.location) == .rightToLeft
            if directionChanged {
                rtl = new.rightToLeft
                ps.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
                // Like Word: the paragraph moves to its new starting edge.
                if ps.alignment == .left || ps.alignment == .right { ps.alignment = .natural }
                // Table cells are kept; a border box with different start/end sides is redrawn.
                if previousEnd != range.location { boxes.reset() }
                previousEnd = NSMaxRange(range)
                self.reorientBox(ps, extras: attrs[.ktavParagraphExtras] as? KtavParagraphExtras, paragraph: range,
                                 boxes: &boxes)
            }
            if new.alignment != old.alignment {
                switch new.alignment {
                case .center: ps.alignment = .center
                case .justified: ps.alignment = .justified
                case .left: ps.alignment = rtl ? .left : .natural
                case .right: ps.alignment = rtl ? .natural : .right
                }
            }
            if indentChanged, attrs[.ktavList] != nil {
                // List items: the text starts at the start indent; the marker's distance comes
                // from the list level.
                ps.headIndent = max(0, new.startIndent)
                ps.firstLineHeadIndent = ps.headIndent
            } else if indentChanged {
                let start = max(0, new.startIndent)
                ps.headIndent = start
                switch new.special {
                case .none: ps.firstLineHeadIndent = start
                case .firstLine: ps.firstLineHeadIndent = start + max(0, new.specialBy)
                case .hanging: ps.firstLineHeadIndent = max(0, start - max(0, new.specialBy))
                }
            }
            if new.endIndent != old.endIndent { ps.tailIndent = new.endIndent > 0 ? -new.endIndent : 0 }
            if new.spaceBefore != old.spaceBefore { ps.paragraphSpacingBefore = max(0, new.spaceBefore) }
            if new.spaceAfter != old.spaceAfter { ps.paragraphSpacing = max(0, new.spaceAfter) }
            if lineChanged {
                ps.lineSpacing = 0
                ps.minimumLineHeight = 0
                ps.maximumLineHeight = 0
                ps.lineHeightMultiple = 0
                switch new.lineRule {
                case .single: break
                case .onePointFive: ps.lineHeightMultiple = 1.5
                case .double: ps.lineHeightMultiple = 2
                case .multiple: ps.lineHeightMultiple = abs(new.lineAt - 1) < 0.001 ? 0 : max(0.06, new.lineAt)
                case .atLeast: ps.minimumLineHeight = max(0, new.lineAt)
                case .exactly:
                    ps.minimumLineHeight = max(0.7, new.lineAt)
                    ps.maximumLineHeight = max(0.7, new.lineAt)
                }
            }
            attrs[.paragraphStyle] = ps.copy()
            if new.contextualSpacing != old.contextualSpacing {
                // Every other property (section, borders, bookmarks…) is kept.
                attrs[.ktavParagraphExtras] = KtavParagraphExtras.updating(attrs[.ktavParagraphExtras] as? KtavParagraphExtras,
                                                                           contextualSpacing: new.contextualSpacing)
            }
        }
    }
}
