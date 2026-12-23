import AppKit

/// Format ▸ Position Image.
extension EditorTextView {

    /// The selected picture, when it can be put on a line of its own: one picture in the body text.
    /// Not in lists (the picture's line would become an item), table cells and bordered paragraphs
    /// (their box would be split), Word fields, or for floating Word pictures (Word places those by
    /// the position kept in the file, not by the paragraph).
    var positionablePicture: NSRange? {
        guard let storage = textStorage, selectedRanges.count == 1, selectedRange().length == 1, isBodyTextView else { return nil }
        let range = clamped(selectedRange())
        guard range.length == 1, storage.mutableString.character(at: range.location) == 0xFFFC else { return nil }
        let attrs = storage.attributes(at: range.location, effectiveRange: nil)
        guard let attachment = attrs[.attachment] as? NSTextAttachment,
              attrs[.ktavNote] == nil, attrs[.ktavField] == nil, attrs[.ktavComplexField] == nil,
              KtavImageInfo.info(attrs[.ktavImageInfo], for: attachment)?.anchor == nil else { return nil }
        let paragraph = paragraphAttributes(of: paragraphRange(at: range.location))
        let ps = paragraph[.paragraphStyle] as? NSParagraphStyle
        guard paragraph[.ktavList] == nil, ps?.textBlocks.isEmpty ?? true, ps?.textLists.isEmpty ?? true else { return nil }
        return range
    }

    /// Tag 0 left, 1 centre, 2 right: puts the selected picture on a line of its own, aligned there.
    /// The text around it keeps its alignment.
    @objc func positionImage(_ sender: Any?) {
        let positions: [NSTextAlignment] = [.left, .center, .right]
        let tag = Self.tag(of: sender)
        guard isEditable, let storage = textStorage, let picture = positionablePicture, positions.indices.contains(tag) else { return }
        let actionName = L("Position Image")
        let paragraph = paragraphRange(at: picture.location)
        let content = contentRange(of: paragraph)
        let before = picture.location > content.location
        let after = NSMaxRange(picture) < NSMaxRange(content)
        let fallback = fallbackParagraphStyle

        guard before || after else {
            changeParagraphs([paragraph], actionName: actionName) { attrs, _ in
                let ps = Self.mutableStyle((attrs[.paragraphStyle] as? NSParagraphStyle) ?? fallback)
                ps.alignment = positions[tag]
                attrs[.paragraphStyle] = ps.copy()
            }
            return
        }

        // The paragraph is split as by Return: every part keeps its formatting. Its bookmarks and
        // page break stay at its start, its section break at its end.
        let extras = paragraphAttributes(of: paragraph)[.ktavParagraphExtras] as? KtavParagraphExtras
        func part(_ range: NSRange, isFirst: Bool, isLast: Bool) -> NSMutableAttributedString {
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            if !isLast {
                var attrs = text.attributes(at: text.length - 1, effectiveRange: nil)
                for k in [NSAttributedString.Key.attachment, .link, .ktavAnchor, .ktavNote, .ktavField, .ktavComplexField,
                          .ktavImageInfo, .toolTip] {
                    attrs[k] = nil
                }
                text.append(NSAttributedString(string: "\n", attributes: attrs))
            }
            let full = NSRange(location: 0, length: text.length)
            if let own = extras?.with(pageBreakBefore: isFirst ? nil : false, sectionBreak: isLast ? nil : .some(nil),
                                      bookmarks: isFirst ? nil : []) {
                text.addAttribute(.ktavParagraphExtras, value: own, range: full)
            } else {
                text.removeAttribute(.ktavParagraphExtras, range: full)
            }
            return text
        }
        let result = NSMutableAttributedString()
        if before {
            result.append(part(NSRange(location: paragraph.location, length: picture.location - paragraph.location),
                               isFirst: true, isLast: false))
        }
        let offset = result.length
        let line = part(after ? picture : NSRange(location: picture.location, length: NSMaxRange(paragraph) - picture.location),
                        isFirst: !before, isLast: !after)
        let ps = Self.mutableStyle((line.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle) ?? fallback)
        ps.alignment = positions[tag]
        ps.firstLineHeadIndent = ps.headIndent   // a first-line indent would move the picture off its place
        line.addAttribute(.paragraphStyle, value: ps.copy(), range: NSRange(location: 0, length: line.length))
        result.append(line)
        if after {
            result.append(part(NSRange(location: NSMaxRange(picture), length: NSMaxRange(paragraph) - NSMaxRange(picture)),
                               isFirst: false, isLast: true))
        }

        breakUndoCoalescing()
        guard shouldChangeText(in: paragraph, replacementString: result.string) else { return }
        storage.replaceCharacters(in: paragraph, with: result)
        didChangeText()
        undoManager?.setActionName(actionName)
        // Still selected, for another position.
        setSelectedRange(NSRange(location: paragraph.location + offset, length: 1))
        scrollRangeToVisible(selectedRange())
    }
}
