import Foundation

// MARK: - Footnotes and endnotes

extension DocxWriter {

    /// Writes a note's content into footnotes.xml / endnotes.xml and returns its id (1, 2, …; the
    /// ids −1 and 0 are the separators).
    func addNote(_ note: DocNote, _ ctx: Context) -> Int {
        let footnote = note.kind == .footnote
        let id = (footnote ? ctx.footnotes.count : ctx.endnotes.count) + 1
        let sheet = ctx.styles
        let refStyle = sheet.id(footnote ? .footnoteReference : .endnoteReference)
        let textStyle = sheet.id(footnote ? .footnoteText : .endnoteText)
        let mark = "<w:r><w:rPr><w:rStyle w:val=\"\(Self.esc(refStyle))\"/></w:rPr><w:\(footnote ? "footnoteRef" : "endnoteRef")/></w:r>"
        // Reserve the slot first: the id is fixed even if writing the content adds parts.
        if footnote { ctx.footnotes.append("") } else { ctx.endnotes.append("") }
        let content = ctx.inPart(footnote ? ctx.footnoteRels : ctx.endnoteRels, .note) {
            blocksXML(note.blocks, ctx, contentWidth: ctx.model.page.contentWidth, defaultStyle: textStyle,
                      firstParagraphPrefix: mark)
        }
        let element = footnote ? "w:footnote" : "w:endnote"
        let xml = "<\(element) w:id=\"\(id)\">\(content)</\(element)>"
        if footnote { ctx.footnotes[id - 1] = xml } else { ctx.endnotes[id - 1] = xml }
        return id
    }

    /// footnotes.xml or endnotes.xml: the separator (−1) and continuation separator (0) notes Word
    /// requires, then the document's notes.
    func notesXML(_ ctx: Context, kind: DocNote.Kind) -> String {
        let footnote = kind == .footnote
        let root = footnote ? "w:footnotes" : "w:endnotes"
        let element = footnote ? "w:footnote" : "w:endnote"
        let spacing = "<w:pPr><w:spacing w:after=\"0\" w:line=\"240\" w:lineRule=\"auto\"/></w:pPr>"
        var x = Self.xmlDeclaration + "<\(root) \(Self.contentNamespaces)>"
        x += "<\(element) w:type=\"separator\" w:id=\"-1\"><w:p>\(spacing)<w:r><w:separator/></w:r></w:p></\(element)>"
        x += "<\(element) w:type=\"continuationSeparator\" w:id=\"0\"><w:p>\(spacing)<w:r><w:continuationSeparator/></w:r></w:p></\(element)>"
        x += (footnote ? ctx.footnotes : ctx.endnotes).joined()
        return x + "</\(root)>"
    }
}
