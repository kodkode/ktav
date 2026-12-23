import AppKit
import KtavCore
import XCTest
@testable import Ktav

/// Headings by the document's own styles, and the table of contents made from them.
@MainActor
final class DocumentOutlineTests: DocumentToolsTestCase {

    private var headings: [DocumentHeading] { DocumentHeading.scan(storage, styles: document.styles) }
    private var contents: NSRange? { ContentsBuilder.existing(in: storage) }
    private var contentsText: String { contents.map(storage.mutableString.substring(with:)) ?? "" }

    private func updateContents() {
        pump()
        controller.insertOrUpdateContents(nil)
    }

    /// GitHub's templates, without the template gallery (another part of the port).
    private func setTemplate(_ sections: [String]) {
        setParagraphs([paragraph("Project", "Title"), paragraph("today", "Subtitle")]
            + sections.flatMap { [paragraph($0, "Heading1"), paragraph("")] } + [paragraph("")])
    }

    private func contentsStyles() -> [String?] {
        guard let r = contents else { return [] }
        var names: [String?] = []
        storage.mutableString.enumerateSubstrings(in: r, options: [.byParagraphs, .substringNotRequired]) { _, p, _, _ in
            let id = self.storage.attribute(.ktavStyle, at: p.location, effectiveRange: nil) as? String
            names.append(self.document.styles.style(id: id)?.name)
        }
        return names
    }

    // MARK: Ported from the GitHub version

    /// GitHub: testTemplatesOutlineSidebarAndContents (the outline and contents part).
    func testOutlineAndContents() throws {
        setTemplate(["Summary", "Findings", "Recommendations"])
        XCTAssertEqual(headings.count, 3)
        updateContents()
        let range = try XCTUnwrap(contents)
        XCTAssertTrue(storage.mutableString.substring(with: range).contains("Summary\t1"))
        let length = storage.length
        updateContents()
        XCTAssertEqual(storage.length, length)
        XCTAssertEqual(headings.count, 3)
        setParagraphs([paragraph("Dear"), paragraph("Subject", "Subtitle")])
        XCTAssertEqual(headings.count, 0)
    }

    /// GitHub: testDocxSaveReopenAndRefresh.
    func testDocxSaveReopenAndRefresh() throws {
        setTemplate(["Agenda", "Decisions", "Action Items"])
        updateContents()
        editor.setNote(kind: .footnote, text: "מקור ראשון", range: NSRange(location: storage.length - 1, length: 0))
        let url = try save(document)
        let xml = try documentXML(url)
        XCTAssertTrue(xml.contains(#"TOC \o "1-3""#) || xml.contains("TOC \\o &quot;1-3&quot;"))
        XCTAssertTrue(xml.contains("w:footnoteReference"))
        let shown = NSAttributedString(attributedString: storage)
        try open(url)
        XCTAssertEqual(notes.map(\.text), ["מקור ראשון"])
        XCTAssertEqual(notes.map(\.kind), [.footnote])
        XCTAssertEqual(headings.count, 3)
        XCTAssertEqual(storage.string, shown.string)
        let before = try XCTUnwrap(contents)
        updateContents()
        XCTAssertEqual(contents, before)
        XCTAssertEqual(headings.count, 3)
        XCTAssertEqual(storage.string, shown.string)
    }

    /// GitHub: testContentsAccountsForPageBreakAndCustomFirstPage.
    func testContentsAccountsForPageBreakAndCustomFirstPage() throws {
        setParagraphs([paragraph("First", "Heading1"), paragraph("Body\u{c}"), paragraph("כותרת", "Heading1", rtl: true), paragraph("")])
        var options = document.headerFooterContent.options
        options.pageNumberStart = 7
        document.setHeaderFooterOptions(options, actionName: nil)
        let change = try XCTUnwrap(ContentsBuilder.change(in: document, insertingAt: 0))
        XCTAssertTrue(change.block.string.contains("First\t7"), change.block.string)
        XCTAssertTrue(change.block.string.contains("כותרת\t8"), change.block.string)

        options.pageNumberFormat = .lowerRoman
        document.setHeaderFooterOptions(options, actionName: nil)
        let roman = try XCTUnwrap(ContentsBuilder.change(in: document, insertingAt: 0))
        XCTAssertTrue(roman.block.string.contains("First\tvii"), roman.block.string)
    }

    // MARK: Outline

    func testLevelsComeFromTheDocumentsStyles() throws {
        // A Hebrew Word file: ids are "1", "2"; "Mine" inherits its level; TOC Heading has none.
        let styles = """
        <w:style w:type="paragraph" w:default="1" w:styleId="a"><w:name w:val="Normal"/></w:style>\
        <w:style w:type="paragraph" w:styleId="1"><w:name w:val="heading 1"/><w:basedOn w:val="a"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr></w:style>\
        <w:style w:type="paragraph" w:styleId="2"><w:name w:val="heading 2"/><w:basedOn w:val="a"/><w:pPr><w:outlineLvl w:val="1"/></w:pPr></w:style>\
        <w:style w:type="paragraph" w:customStyle="1" w:styleId="Mine"><w:name w:val="Mine"/><w:basedOn w:val="2"/></w:style>\
        <w:style w:type="paragraph" w:styleId="a3"><w:name w:val="TOC Heading"/><w:basedOn w:val="1"/><w:pPr><w:outlineLvl w:val="9"/></w:pPr></w:style>
        """
        func p(_ style: String, _ text: String) -> String {
            "<w:p><w:pPr><w:pStyle w:val=\"\(style)\"/><w:bidi/></w:pPr><w:r><w:t xml:space=\"preserve\">\(text)</w:t></w:r></w:p>"
        }
        try openFile(body: p("a3", "תוכן") + p("1", "פרק א") + p("a", "גוף") + p("2", "סעיף  1") + p("Mine", "שלי"), styles: styles)
        XCTAssertEqual(headings.map(\.title), ["פרק א", "סעיף 1", "שלי"])
        XCTAssertEqual(headings.map(\.level), [1, 2, 2])
        XCTAssertEqual(headings.map { storage.mutableString.substring(with: $0.range) }, ["פרק א", "סעיף  1", "שלי"])
    }

    func testTitlesLeaveOutNoteMarksAndHeadingFourIsNotListed() {
        setParagraphs([paragraph("Intro here", "Heading1"), paragraph("Deep", "Heading4"), paragraph("", "Heading2")])
        editor.setNote(kind: .footnote, text: "n", range: end(of: "Intro"))
        XCTAssertEqual(headings.map(\.title), ["Intro here"])
    }

    // MARK: Contents

    func testInsertedContentsIsAWordField() throws {
        setParagraphs([paragraph("One", "Heading1"), paragraph("Two", "Heading2"), paragraph("Three", "Heading3"), paragraph("Body")])
        let before = NSAttributedString(attributedString: storage)
        let styleCount = document.styles.count
        editor.setSelectedRange(end(of: "One"))
        updateContents()
        let title = L("Table of Contents")
        XCTAssertEqual(storage.string, title + "\nOne\t1\nTwo\t1\nThree\t1\nOne\nTwo\nThree\nBody")
        XCTAssertEqual(contentsText, "One\t1\nTwo\t1\nThree\t1\n")
        XCTAssertEqual(contentsStyles(), ["toc 1", "toc 2", "toc 3"])
        XCTAssertEqual(headings.map(\.title), ["One", "Two", "Three"])
        XCTAssertEqual(storage.mutableString.substring(from: editor.selectedRange().location), "\nTwo\nThree\nBody", "the caret stays in its text")

        let r = try XCTUnwrap(contents)
        let field = try XCTUnwrap(attributes(at: r.location)[.ktavComplexField] as? KtavComplexFieldAttribute)
        XCTAssertEqual(field.instruction, #" TOC \o "1-3" \h \z \u "#)
        let tab = try XCTUnwrap((attributes(at: r.location)[.paragraphStyle] as? NSParagraphStyle)?.tabStops.last)
        XCTAssertEqual(tab.alignment, .right)
        XCTAssertEqual(tab.options[AttributeMapping.tabLeaderOption] as? String, "dot")
        // Every entry is a link to a bookmark on its heading.
        for (h, entry) in zip(headings, ["One\t", "Two\t", "Three\t"]) {
            let anchor = try XCTUnwrap(attributes(at: storage.mutableString.range(of: entry).location)[.ktavAnchor] as? String)
            XCTAssertEqual((attributes(at: h.range.location)[.ktavParagraphExtras] as? KtavParagraphExtras)?.bookmarks, [anchor])
        }
        let after = NSAttributedString(attributedString: storage)
        undo()
        XCTAssertTrue(storage.isEqual(to: before), "one undo step: \(storage.string)")
        XCTAssertEqual(document.styles.count, styleCount)
        redo()
        XCTAssertTrue(storage.isEqual(to: after))
        XCTAssertEqual(document.styles.count, styleCount + 4)

        let url = try save(document)
        let xml = try documentXML(url)
        XCTAssertEqual(xml.components(separatedBy: "fldCharType=\"begin\"").count, 2)
        XCTAssertTrue(xml.contains("w:pos=\"\(Int((document.geometry.contentWidth * 20).rounded()))\""), "the tab is at the margin")
        try open(url)
        XCTAssertEqual(storage.string, after.string)
        XCTAssertEqual(contentsStyles(), ["toc 1", "toc 2", "toc 3"])
        updateContents()
        XCTAssertEqual(storage.string, after.string, "updating neither repeats nor leaves anything")
        updateContents()
        XCTAssertEqual(try documentXML(save(document, "b.docx")), xml)
    }

    func testUpdateFollowsTheHeadings() throws {
        setParagraphs([paragraph("One", "Heading1"), paragraph("Two", "Heading1"), paragraph("Body")])
        updateContents()
        pump()
        // "Two" is renamed, "One" becomes body text.
        editor.insertText("Second", replacementRange: headings[1].range)
        let one = storage.mutableString.paragraphRange(for: headings[0].range)
        storage.addAttribute(.ktavStyle, value: "Normal", range: one)
        updateContents()
        XCTAssertEqual(storage.string, L("Table of Contents") + "\nSecond\t1\nOne\nSecond\nBody")
        XCTAssertEqual((attributes(at: storage.mutableString.range(of: "\nOne").location + 1)[.ktavParagraphExtras] as? KtavParagraphExtras)?.bookmarks ?? [], [],
                       "the bookmark of the entry that went away is gone")
    }

    func testHebrewHeadingsAreMirrored() throws {
        setParagraphs([paragraph("מבוא", "Heading1", rtl: true), paragraph("רקע", "Heading2", rtl: true), paragraph("גוף", rtl: true)])
        updateContents()
        XCTAssertEqual(contentsText, "מבוא\t1\nרקע\t1\n")
        func check() throws {
            let r = try XCTUnwrap(contents)
            let ps = try XCTUnwrap(attributes(at: r.location)[.paragraphStyle] as? NSParagraphStyle)
            XCTAssertEqual(ps.baseWritingDirection, .rightToLeft)
            XCTAssertEqual(ps.tabStops.last?.alignment, .left, "the page number ends at the left margin")
            XCTAssertEqual(ps.tabStops.last?.options[AttributeMapping.tabLeaderOption] as? String, "dot")
        }
        try check()
        // Every entry fits on one line, with the number at the far left.
        let lm = controller.engine.layoutManager
        let r = try XCTUnwrap(contents)
        let digit = storage.mutableString.range(of: "1", options: [], range: r)
        lm.ensureLayout(forCharacterRange: r)
        let rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: digit, actualCharacterRange: nil),
                                   in: controller.engine.textViews[0].textContainer!)
        XCTAssertLessThan(rect.minX, 20)
        let first = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: r.location), effectiveRange: nil)
        let last = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: digit.location), effectiveRange: nil)
        XCTAssertEqual(first.minY, last.minY)
        try reopen()
        try check()
        let text = storage.string
        updateContents()
        XCTAssertEqual(storage.string, text)
    }

    /// Long contents push the headings to later pages; the numbers follow.
    func testPageNumbersCountTheContentsThemselves() throws {
        let many = (1...70).flatMap { [paragraph("Chapter \($0)", "Heading1"), paragraph("Body")] }
        setParagraphs(many)
        updateContents()
        let engine = try document.makePrintEngine()
        defer { engine.detach() }
        let lm = engine.layoutManager
        let listed = contentsText.split(separator: "\n").map { $0.split(separator: "\t").last.map(String.init) ?? "" }
        XCTAssertEqual(listed.count, 70)
        let scanned = DocumentHeading.scan(engine.textStorage, styles: document.styles)
        XCTAssertEqual(scanned.count, 70)
        for (h, page) in zip(scanned, listed) {
            let c = lm.textContainer(forGlyphAt: lm.glyphIndexForCharacter(at: h.range.location), effectiveRange: nil)
            XCTAssertEqual(lm.textContainers.firstIndex { $0 === c }.map { String($0 + 1) }, page, h.title)
        }
        XCTAssertNotEqual(listed.first, "1")
    }

    func testContentsOfAWordFileIsUpdatedInPlace() throws {
        let field = #" TOC \o "1-2" \h \z \u "#
        func entry(_ text: String, _ page: String, _ anchor: String, before: String = "", after: String = "") -> String {
            "<w:p><w:pPr><w:pStyle w:val=\"TOC1\"/><w:tabs><w:tab w:val=\"right\" w:leader=\"dot\" w:pos=\"9000\"/></w:tabs></w:pPr>\(before)"
            + "<w:hyperlink w:anchor=\"\(anchor)\"><w:r><w:t>\(text)</w:t></w:r><w:r><w:tab/></w:r><w:r><w:t>\(page)</w:t></w:r></w:hyperlink>\(after)</w:p>"
        }
        func heading(_ style: String, _ text: String, _ mark: String) -> String {
            "<w:p><w:pPr><w:pStyle w:val=\"\(style)\"/></w:pPr><w:bookmarkStart w:id=\"\(mark.suffix(1))\" w:name=\"\(mark)\"/>"
            + "<w:r><w:t>\(text)</w:t></w:r><w:bookmarkEnd w:id=\"\(mark.suffix(1))\"/></w:p>"
        }
        let begin = "<w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText xml:space=\"preserve\">\(field)</w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"separate\"/></w:r>"
        let body = "<w:p><w:r><w:t>Front page</w:t></w:r></w:p>"
            + "<w:p><w:pPr><w:pStyle w:val=\"TOCHeading\"/></w:pPr><w:r><w:t>Contents</w:t></w:r></w:p>"
            + entry("Old name", "9", "_Toc101", before: begin) + entry("Gone", "12", "_Toc102")
            + "<w:p><w:r><w:fldChar w:fldCharType=\"end\"/></w:r></w:p>"
            + heading("Heading1", "New name", "_Toc101") + "<w:p><w:r><w:t>Text</w:t></w:r></w:p>"
            + "<w:p><w:pPr><w:pStyle w:val=\"Heading2\"/></w:pPr><w:r><w:t>Added</w:t></w:r></w:p>"
            + "<w:p><w:pPr><w:pStyle w:val=\"Heading3\"/></w:pPr><w:r><w:t>Too deep</w:t></w:r></w:p>"
        let styles = """
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>\
        <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr></w:style>\
        <w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="1"/></w:pPr></w:style>\
        <w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="2"/></w:pPr></w:style>\
        <w:style w:type="paragraph" w:styleId="TOC1"><w:name w:val="toc 1"/><w:basedOn w:val="Normal"/></w:style>\
        <w:style w:type="paragraph" w:styleId="TOCHeading"><w:name w:val="TOC Heading"/><w:basedOn w:val="Heading1"/><w:pPr><w:outlineLvl w:val="9"/></w:pPr></w:style>
        """
        try openFile(body: body, styles: styles)
        XCTAssertEqual(contentsText, "Old name\t9\nGone\t12\n")
        // The caret is at the end of the document: the table is still updated where it is.
        editor.setSelectedRange(NSRange(location: storage.length, length: 0))
        updateContents()
        let expected = "Front page\nContents\nNew name\t1\nAdded\t1\n\nNew name\nText\nAdded\nToo deep"
        XCTAssertEqual(storage.string, expected)
        XCTAssertEqual(contentsStyles(), ["toc 1", "toc 2"])
        let first = attributes(at: try XCTUnwrap(contents).location)
        XCTAssertEqual((first[.ktavComplexField] as? KtavComplexFieldAttribute)?.instruction, field, "Word's instruction is kept")
        XCTAssertEqual(first[.ktavAnchor] as? String, "_Toc101", "the heading keeps its bookmark")
        updateContents()
        XCTAssertEqual(storage.string, expected)
        try reopen()
        XCTAssertEqual(storage.string, expected)
        XCTAssertEqual(contentsText, "New name\t1\nAdded\t1\n")
    }

    func testContentsGoesBeforeATableAndLeavesTheHeaderEditor() throws {
        let cell = DocTableCell(row: 0, column: 0, paragraphs: [paragraph("cell")])
        setBlocks([.paragraph(paragraph("One", "Heading1")), .table(DocTable(numberOfColumns: 1, cells: [cell])), .paragraph(paragraph("End"))])
        editor.setSelectedRange(end(of: "cell"))
        controller.engine.beginHeaderFooterEditing(.header, pageIndex: 0)
        updateContents()
        XCTAssertFalse(controller.engine.isEditingHeaderFooter)
        XCTAssertEqual(storage.string, "One\n" + L("Table of Contents") + "\nOne\t1\ncell\nEnd")
        let r = try XCTUnwrap(contents)
        XCTAssertEqual((attributes(at: r.location)[.paragraphStyle] as? NSParagraphStyle)?.textBlocks.count, 0)
        XCTAssertEqual((attributes(at: NSMaxRange(r))[.paragraphStyle] as? NSParagraphStyle)?.textBlocks.count, 1)
    }

    func testNoHeadingsShowsAnAlertAndChangesNothing() {
        setParagraphs([paragraph("Only text")])
        let before = NSAttributedString(attributedString: storage)
        updateContents()
        pump(0.1)
        XCTAssertNotNil(controller.window?.attachedSheet)
        XCTAssertTrue(storage.isEqual(to: before))
        XCTAssertFalse(document.undoManager?.canUndo ?? true)
    }

    func testTextNextToTheFieldAndASectionBreakSurviveAnUpdate() throws {
        setParagraphs([paragraph("One", "Heading1"), paragraph("Two", "Heading1"), paragraph("Body")])
        updateContents()
        let r = try XCTUnwrap(contents)
        let last = storage.mutableString.paragraphRange(for: NSRange(location: NSMaxRange(r) - 1, length: 0))
        let e = try XCTUnwrap(attributes(at: last.location)[.ktavParagraphExtras] as? KtavParagraphExtras)
        storage.addAttribute(.ktavParagraphExtras, value: try XCTUnwrap(e.with(sectionBreak: .some(.continuous))), range: last)
        updateContents()
        let after = try XCTUnwrap(contents)
        XCTAssertEqual(after, r)
        XCTAssertEqual((attributes(at: NSMaxRange(after) - 1)[.ktavParagraphExtras] as? KtavParagraphExtras)?.sectionBreak, .continuous)
        XCTAssertNil((attributes(at: after.location)[.ktavParagraphExtras] as? KtavParagraphExtras)?.sectionBreak)

        editor.setSelectedRange(NSRange(location: NSMaxRange(after) - 1, length: 0))
        editor.insertText(" mine", replacementRange: editor.selectedRange())
        updateContents()
        XCTAssertEqual(storage.string, L("Table of Contents") + "\nOne\t1\nTwo\t1\n mine\nOne\nTwo\nBody", "typed text isn't lost")
        updateContents()
        XCTAssertEqual(storage.string, L("Table of Contents") + "\nOne\t1\nTwo\t1\n mine\nOne\nTwo\nBody")
    }

    func testNumberedHeadingsAreListedWithTheirNumbers() {
        let list = DocList(id: 5, levels: [DocListLevel(format: .decimal, text: "%1.")])
        func numbered(_ s: String) -> DocParagraph {
            var p = paragraph(s, "Heading1")
            p.list = DocListRef(listId: 5, level: 0)
            return p
        }
        var model = DocModel()
        model.styles = document.styles
        model.lists = [list]
        storage.setAttributedString(DocxImport.attributedString(blocks: [numbered("One"), paragraph("Body"), numbered("Two")].map { .paragraph($0) },
                                                                model: model, contentWidth: document.geometry.contentWidth))
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(headings.map(\.title), ["One", "Two"])
        updateContents()
        XCTAssertEqual(contentsText, "1. One\t1\n2. Two\t1\n")
    }

    func testOnlyATableOfTheHeadingsCountsAsTheContents() {
        func found(_ instruction: String) -> Bool {
            let field = KtavComplexFieldAttribute(DocComplexField(id: 1, instruction: instruction))
            return ContentsBuilder.existing(in: NSAttributedString(string: "Entry\t1\n", attributes: [.ktavComplexField: field])) != nil
        }
        XCTAssertTrue(found(#" TOC \o "1-3" \h \z \u "#))
        XCTAssertTrue(found(#"TOC \t "My heading,1""#))
        XCTAssertTrue(found(" toc "))
        XCTAssertFalse(found(#" TOC \h \z \c "Figure" "#), "a table of figures")
        XCTAssertFalse(found(" PAGEREF _Toc1 \\h "))
        XCTAssertFalse(found(" TOCX "))
    }

    // MARK: Helpers

    /// Opens a .docx with this body and these styles.
    private func openFile(body: String, styles: String) throws {
        let base = try ZipReader(data: DocxWriter().write(DocModel()))
        let zip = try XCTUnwrap(base)
        let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        var writer = ZipWriter()
        for name in zip.names {
            var data = try XCTUnwrap(zip.contents(of: name))
            if name == "word/document.xml" {
                data = Data((head + "<w:document \(ns)><w:body>\(body)<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/></w:sectPr></w:body></w:document>").utf8)
            } else if name == "word/styles.xml" {
                data = Data((head + "<w:styles \(ns)>\(styles)</w:styles>").utf8)
            }
            writer.add(name, data: data)
        }
        let url = directory.appendingPathComponent("word.docx")
        try writer.finalize().write(to: url, options: .atomic)
        try open(url)
    }
}
