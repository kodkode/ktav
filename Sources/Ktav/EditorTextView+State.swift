import AppKit
import KtavCore

/// The formatting shown by the ribbon, ruler and status bar, and menu/ribbon validation.
extension EditorTextView {

    /// Character attributes at the insertion point (typing attributes) or of the selection's first
    /// character.
    var selectionCharacterAttributes: [NSAttributedString.Key: Any] {
        let sel = clamped(selectedRange())
        if sel.length > 0, let storage = textStorage, sel.location < storage.length {
            return storage.attributes(at: sel.location, effectiveRange: nil)
        }
        return typingAttributes
    }

    func formattingState() -> FormattingState {
        var s = FormattingState()
        let sel = clamped(selectedRange())
        let chars = selectionCharacterAttributes
        let font = (chars[.font] as? NSFont) ?? TextDefaults.bodyFont()
        if let alias = chars[.ktavFontAlias] as? KtavFontAlias, alias.substitute == font.familyName {
            s.fontFamily = alias.original   // Word shows the document's font name
        } else {
            s.fontFamily = font.familyName ?? font.fontName
        }
        s.fontSize = Self.nominalFontSize(of: chars)
        // A family without that face shows it with a slanted/stroked regular face.
        s.bold = Self.hasTrait(.boldFontMask, in: chars)
        s.italic = Self.hasTrait(.italicFontMask, in: chars)
        s.underline = ((chars[.underlineStyle] as? Int) ?? 0) != 0
        s.strikethrough = ((chars[.strikethroughStyle] as? Int) ?? 0) != 0
        let script = (chars[.superscript] as? Int) ?? 0
        s.superscript = script > 0
        s.subscript = script < 0
        s.textColor = (chars[.foregroundColor] as? NSColor) ?? .black
        // A background that only shows the run's shading (`KtavRunExtras.shadingHex`) isn't a highlight.
        let background = chars[.backgroundColor] as? NSColor
        if let shading = (chars[.ktavRunExtras] as? KtavRunExtras)?.shadingHex, let hex = background?.hexString,
           hex.caseInsensitiveCompare(shading) == .orderedSame {
            s.highlightColor = nil
        } else {
            s.highlightColor = background
        }
        s.characterStyleId = chars[.ktavCharacterStyle] as? String

        let paragraph = paragraphRange(at: sel.location)
        let pattrs = paragraphAttributes(of: paragraph)
        let ps = (pattrs[.paragraphStyle] as? NSParagraphStyle) ?? fallbackParagraphStyle
        s.alignment = ps.alignment
        s.explicitDirection = ps.baseWritingDirection
        s.resolvedDirection = resolvedDirection(ofParagraphAt: sel.location)
        let styles = documentStyles
        if let id = pattrs[.ktavStyle] as? String {
            let mapped = WordStyles.legacyIds[id] ?? id
            // A built-in id the document doesn't use ("Heading1" in a file from Hebrew Word) shows
            // as the document's own style of that role.
            s.styleId = styles.style(id: mapped) != nil ? mapped : style(id: mapped)?.id ?? mapped
        } else if ps.headerLevel > 0 {
            s.styleId = styles.heading(ps.headerLevel)?.id ?? "Heading\(ps.headerLevel)"
        } else {
            // No paragraph style: the document's default one (not "Normal" in files from a localized Word).
            s.styleId = styles.normal?.id
        }
        if let list = pattrs[.ktavList] as? KtavListAttribute {
            s.listKind = Self.listKind(of: list)
            s.listLevel = list.level
        }
        s.lineHeightMultiple = ps.lineHeightMultiple > 0 ? ps.lineHeightMultiple : 1
        s.spaceBefore = ps.paragraphSpacingBefore
        s.spaceAfter = ps.paragraphSpacing
        s.startIndent = ps.headIndent
        if ps.tailIndent < 0 {
            s.endIndent = -ps.tailIndent
        } else if ps.tailIndent > 0, let width = lineWidth(ofParagraph: paragraph) {
            // A positive tail indent is the line's length from the start margin.
            s.endIndent = max(0, width - ps.tailIndent)
        }
        if let list = pattrs[.ktavList] as? KtavListAttribute {
            // As Word's ruler shows it: the marker hangs before the text.
            s.firstLineIndent = -CGFloat(list.levelDefinition.hanging)
        } else {
            s.firstLineIndent = ps.firstLineHeadIndent - ps.headIndent
        }
        s.tabStops = ps.tabStops
        s.inTable = ps.textBlocks.contains { $0 is NSTextTableBlock }
        s.hasSelection = sel.length > 0
        return s
    }

    /// Validation for the editor's actions: sets the check mark of menu items and returns whether
    /// the action is available, or nil for actions the editor doesn't handle itself.
    func validateEditorAction(_ action: Selector, item: NSValidatedUserInterfaceItem?) -> Bool? {
        let menuItem = item as? NSMenuItem
        func check(_ on: Bool) { menuItem?.state = on ? .on : .off }
        let represented = menuItem?.representedObject

        switch action {
        // Direction
        case #selector(makeParagraphsRightToLeft(_:)):
            check(currentParagraphStyle.baseWritingDirection == .rightToLeft)
            return isEditable
        case #selector(makeParagraphsLeftToRight(_:)):
            check(currentParagraphStyle.baseWritingDirection == .leftToRight)
            return isEditable
        case #selector(makeParagraphsNaturalDirection(_:)):
            check(currentParagraphStyle.baseWritingDirection == .natural)
            return isEditable

        // Character formatting
        case #selector(toggleBold(_:)):
            check(Self.hasTrait(.boldFontMask, in: selectionCharacterAttributes))
            return isEditable
        case #selector(toggleItalic(_:)):
            check(Self.hasTrait(.italicFontMask, in: selectionCharacterAttributes))
            return isEditable
        case #selector(toggleStrikethrough(_:)):
            check(((attributeAtSelection(.strikethroughStyle) as? Int) ?? 0) != 0)
            return isEditable
        case #selector(toggleDoubleUnderline(_:)):
            check(NSUnderlineStyle(rawValue: (attributeAtSelection(.underlineStyle) as? Int) ?? 0).contains(.double))
            return isEditable
        case #selector(toggleSuperscript(_:)):
            check(((attributeAtSelection(.superscript) as? Int) ?? 0) > 0)
            return isEditable
        case #selector(toggleSubscript(_:)):
            check(((attributeAtSelection(.superscript) as? Int) ?? 0) < 0)
            return isEditable
        case #selector(applyFontFamily(_:)):
            if let family = represented as? String { check(formattingState().fontFamily == family) }
            return isEditable
        case #selector(applyFontSizeFromSender(_:)):
            if let n = represented as? NSNumber {
                check(abs(Self.nominalFontSize(of: selectionCharacterAttributes) - CGFloat(n.doubleValue)) < 0.01)
            }
            return isEditable
        case #selector(formatPainter(_:)):
            check(Self.painter != nil)
            return isEditable
        case #selector(applyStyleFromSender(_:)):
            if let id = represented as? String {
                let state = formattingState()
                // Built-in ids ("Normal", "Heading1") name the document's own style of that role.
                let mapped = style(id: id)?.id ?? WordStyles.legacyIds[id] ?? id
                check(mapped == (state.styleId ?? "Normal") || mapped == state.characterStyleId)
            }
            return isEditable
        case #selector(increaseFontSize(_:)), #selector(decreaseFontSize(_:)), #selector(changeCase(_:)),
             #selector(clearFormatting(_:)), #selector(applyTextColor(_:)), #selector(applyHighlight(_:)):
            return isEditable

        // Paragraph formatting
        case #selector(setLineSpacing(_:)):
            let ps = currentParagraphStyle
            let m = ps.lineHeightMultiple > 0 ? ps.lineHeightMultiple : 1
            check(ps.minimumLineHeight == 0 && abs(m * 100 - CGFloat(menuItem?.tag ?? 0)) < 1)
            return isEditable
        case #selector(toggleSpaceBeforeParagraph(_:)), #selector(toggleSpaceAfterParagraph(_:)),
             #selector(increaseIndent(_:)), #selector(decreaseIndent(_:)), #selector(showParagraphDialog(_:)),
             #selector(setStartIndentFromSender(_:)), #selector(setEndIndentFromSender(_:)),
             #selector(setSpaceBeforeFromSender(_:)), #selector(setSpaceAfterFromSender(_:)):
            return isEditable

        // Lists
        case #selector(toggleBulletList(_:)), #selector(toggleNumberedList(_:)), #selector(toggleHebrewList(_:)):
            let mine: ListKind = action == #selector(toggleBulletList(_:)) ? .bullet
                : action == #selector(toggleNumberedList(_:)) ? .decimal : .hebrew
            check(currentListAttribute.map { Self.list($0, isOfKind: mine) } ?? false)
            return isEditable
        case #selector(applyBulletStyle(_:)):
            if let bullet = represented as? String, let list = currentListAttribute {
                check(list.levelDefinition.format == .bullet && list.levelDefinition.text == bullet)
            } else {
                check(false)
            }
            return isEditable
        case #selector(applyNumberingStyle(_:)):
            if let raw = represented as? String, let style = ListLibrary.NumberingStyle(rawValue: raw),
               let list = currentListAttribute {
                check(list.list.levels == ListLibrary.numbered(id: 0, style: style).levels)
            } else {
                check(false)
            }
            return isEditable
        case #selector(restartNumbering(_:)):
            guard isEditable, let list = currentListAttribute else { return false }
            return !list.list.isBulleted
        case #selector(continueNumbering(_:)):
            guard isEditable, let list = currentListAttribute, !list.list.isBulleted else { return false }
            return previousNumberedList(before: paragraphRange(at: selectedRange().location).location,
                                        excludingId: list.listId) != nil

        // Tables
        case #selector(insertTableRowAbove(_:)), #selector(insertTableRowBelow(_:)),
             #selector(insertTableColumnLeft(_:)), #selector(insertTableColumnRight(_:)),
             #selector(deleteTableRows(_:)), #selector(deleteTableColumns(_:)), #selector(deleteTable(_:)):
            return isEditable && isInTable
        case #selector(toggleTableBorders(_:)):
            // Validated on every selection change while the Table tab is shown: look only at the
            // current cell (the command sets all cells alike), never at the whole table.
            guard isEditable, let block = currentTableCellBlock else {
                check(false)
                return false
            }
            check(Self.hasBorders(block))
            return true

        // Insert
        case #selector(insertPageBreak(_:)), #selector(insertBlankPage(_:)):
            // Headers and footers can't hold page breaks (one container, no break handling).
            return isEditable && isBodyTextView
        case #selector(insertDate(_:)), #selector(insertHebrewDate(_:)), #selector(insertImageFromFile(_:)),
             #selector(insertLinkFromPanel(_:)), #selector(insertSymbolFromSender(_:)):
            return isEditable

        default:
            return validateExtraAction(action, item: item)
        }
    }
}
