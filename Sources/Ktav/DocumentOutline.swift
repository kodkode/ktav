import AppKit
import KtavCore

struct DocumentHeading {
    let title: String
    let level: Int
    let range: NSRange

    static func scan(_ text: NSAttributedString) -> [Self] {
        let ns = text.string as NSString
        var headings: [Self] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, r, _, _ in
            guard r.length > 0 else { return }
            let style = text.attribute(.ktavStyle, at: r.location, effectiveRange: nil) as? String
            guard style != "KtavContents" else { return }
            let ps = text.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle
            let level = style.flatMap { StyleCatalog.style(id: $0)?.headingLevel } ?? ps?.headerLevel ?? 0
            guard (1...3).contains(level) else { return }
            let title = ns.substring(with: r).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            if !title.isEmpty { headings.append(Self(title: title, level: level, range: r)) }
        }
        return headings
    }
}

enum ContentsBuilder {
    static func existing(in text: NSAttributedString) -> NSRange? {
        var found: NSRange?
        text.enumerateAttribute(.ktavStyle, in: NSRange(location: 0, length: text.length)) { value, range, stop in
            guard value as? String == "KtavContents" else { return }
            found = range
            stop.pointee = true
        }
        return found
    }

    private static func render(_ headings: [DocumentHeading], pages: [Int], width: CGFloat) -> NSAttributedString {
        let contents = NSMutableAttributedString()
        var attrs = TextDefaults.typingAttributes()
        attrs[.ktavStyle] = "KtavContents"
        attrs[.font] = NSFont.boldSystemFont(ofSize: 17)
        contents.append(NSAttributedString(string: L("Table of Contents") + "\n", attributes: attrs))
        for (heading, page) in zip(headings, pages) {
            let style = NSMutableParagraphStyle()
            let rtl = BidiDetector.firstStrongDirection(heading.title) == .rightToLeft
            style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            style.firstLineHeadIndent = CGFloat(heading.level - 1) * 15
            style.headIndent = style.firstLineHeadIndent
            style.paragraphSpacing = 4
            style.tabStops = [NSTextTab(textAlignment: rtl ? .left : .right, location: max(36, width - 8), options: [:])]
            attrs[.paragraphStyle] = style
            attrs[.font] = heading.level == 1 ? NSFont.boldSystemFont(ofSize: 12) : TextDefaults.bodyFont()
            contents.append(NSAttributedString(string: "\(heading.title)\t\(page)\n", attributes: attrs))
        }
        return contents
    }

    /// Paginate a temporary copy with the proposed contents already in place.
    /// Reflow again if wider page labels change the number of lines.
    static func build(in text: NSAttributedString, replacing range: NSRange, engine: PagedTextEngine) -> NSAttributedString? {
        let headings = DocumentHeading.scan(text)
        guard !headings.isEmpty else { return nil }
        let first = engine.headerFooter.validatedForDocument.startNumber
        var pages = Array(repeating: first, count: headings.count)
        for _ in 0..<5 {
            let block = render(headings, pages: pages, width: engine.geometry.contentWidth)
            let draft = NSMutableAttributedString(attributedString: text)
            draft.replaceCharacters(in: range, with: block)
            let storage = NSTextStorage(attributedString: DocumentNotes.flattened(draft))
            let layout = PagedTextEngine(textStorage: storage, geometry: engine.geometry, headerFooter: engine.headerFooter,
                                         bodyFontFamily: engine.bodyFontFamily, bodyFontSize: engine.bodyFontSize, interactive: false)
            defer { layout.detach() }
            guard layout.paginationComplete else { return nil }
            let lm = layout.layoutManager
            let indices = Dictionary(uniqueKeysWithValues: lm.textContainers.enumerated().map { (ObjectIdentifier($0.element), $0.offset) })
            var next: [Int] = []
            for h in DocumentHeading.scan(storage) {
                let glyph = lm.glyphIndexForCharacter(at: h.range.location)
                guard let container = lm.textContainer(forGlyphAt: glyph, effectiveRange: nil),
                      let index = indices[ObjectIdentifier(container)] else { return nil }
                next.append(first + index)
            }
            guard next.count == pages.count else { return nil }
            if next == pages { return block }
            pages = next
        }
        return nil
    }
}

extension DocumentWindowController {
    @objc func insertOrUpdateContents(_ sender: Any?) {
        focusEditor()
        guard let editor = engine.activeTextView, editor.isEditable else { return }
        let storage = engine.textStorage
        let selection = editor.selectedRange()
        let start = storage.mutableString.paragraphRange(for: NSRange(location: selection.location, length: 0)).location
        // A generated block must stay outside the selected table.
        let anchor = editor.currentCell.map { storage.range(of: $0.table, at: selection.location).location } ?? start
        let range = ContentsBuilder.existing(in: storage) ?? NSRange(location: anchor, length: 0)
        guard range.location != NSNotFound else { return }
        guard let block = ContentsBuilder.build(in: storage, replacing: range, engine: engine) else {
            let alert = NSAlert()
            alert.messageText = L("Table of Contents")
            alert.informativeText = L("Apply Heading 1, 2 or 3 to your section titles and check that the document fits the page.")
            alert.addButton(withTitle: L("OK"))
            if let window { alert.beginSheetModal(for: window) }
            return
        }
        editor.breakUndoCoalescing()
        guard editor.shouldChangeText(in: range, replacementString: block.string) else { return }
        storage.replaceCharacters(in: range, with: block)
        editor.didChangeText()
        editor.setSelectedRange(NSRange(location: range.location + block.length, length: 0))
        editor.typingAttributes = TextDefaults.typingAttributes()
        editor.scrollRangeToVisible(NSRange(location: range.location, length: 0))
        editor.undoManager?.setActionName(L("Table of Contents"))
        editor.breakUndoCoalescing()
    }
}
