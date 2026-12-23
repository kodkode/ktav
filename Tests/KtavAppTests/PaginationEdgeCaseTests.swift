import AppKit
import XCTest
import KtavCore
@testable import Ktav

/// Pagination edge cases in the real editor (document, window, page engine and text views):
/// page breaks, content taller than a page, view-mode and page-setup changes, undo of big edits.
/// Every test checks that each page's view shows its own container at its own place, that all
/// the text is laid out on some page and that the page count fits the text.
@MainActor
final class PaginationEdgeCaseTests: XCTestCase {

    private var document: KtavDocument!
    private var controller: DocumentWindowController!

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        document = KtavDocument()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? DocumentWindowController
        XCTAssertNotNil(controller)
        controller.window?.orderFront(nil)
        pump(0.2)
    }

    override func tearDown() async throws {
        document?.updateChangeCount(.changeCleared)
        controller?.window?.orderOut(nil)
        document?.close()
        document = nil
        controller = nil
        pump(0.1)
    }

    // MARK: Page breaks

    /// Insert ▸ Page Break at several places, then delete each break again.
    func testInsertAndDeletePageBreaks() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 1_500))
        let pagesBefore = engine.pageCount
        try checkLayout(context: "after paste")

        // Breaks at paragraph starts at 20 %, 50 % and 80 % of the text.
        var breakLocations: [Int] = []
        for fraction in [0.8, 0.5, 0.2] {
            let ns = storage.string as NSString
            let p = ns.paragraphRange(for: NSRange(location: Int(Double(ns.length) * fraction), length: 0))
            let view = focus(at: NSRange(location: p.location, length: 0))
            view.insertPageBreak(nil)
            waitForLayout()
            breakLocations.append(p.location)
        }
        XCTAssertEqual((storage.string as NSString).components(separatedBy: "\u{000C}\n").count - 1, 3)
        try checkLayout(context: "after inserting 3 page breaks", pageBreaks: 3)
        XCTAssertGreaterThanOrEqual(engine.pageCount, max(pagesBefore, 4), "page breaks didn't add pages")

        // Each break starts a new page: the paragraph after it is at the top of its page.
        for r in pageBreakRanges() {
            let after = NSMaxRange(r)
            guard after < storage.length else { continue }
            let page = try pageIndex(ofCharacter: after)
            let before = try pageIndex(ofCharacter: r.location > 0 ? r.location - 1 : 0)
            XCTAssertEqual(page, before + 1, "text after a page break is not on the next page")
            let glyph = engine.layoutManager.glyphIndexForCharacter(at: after)
            let frag = engine.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            XCTAssertLessThan(frag.minY, 30, "text after a page break isn't at the top of its page")
        }

        // Delete the breaks (caret after the break, Delete twice: the paragraph break and the \f).
        for _ in 0..<3 {
            let r = try XCTUnwrap(pageBreakRanges().first)
            let view = focus(at: NSRange(location: NSMaxRange(r), length: 0))
            view.deleteBackward(nil)
            view.deleteBackward(nil)
            waitForLayout()
            try checkLayout(context: "after deleting a page break")
        }
        XCTAssertTrue(pageBreakRanges().isEmpty, "page breaks left: \(pageBreakRanges())")
        XCTAssertEqual(engine.pageCount, pagesBefore, accuracy: 1)
    }

    /// Selecting a page break and deleting it in one go.
    func testDeleteSelectedPageBreak() throws {
        try pastePlain("First page.\nStill first.")
        let view = focus(at: NSRange(location: 11, length: 0))
        view.insertPageBreak(nil)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, 2)
        try checkLayout(context: "after page break", pageBreaks: 1)
        let r = try XCTUnwrap(pageBreakRanges().first)
        let v = focus(at: r)
        v.deleteBackward(nil)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, 1, "a page stays after its page break is deleted")
        try checkLayout(context: "after deleting the selected break")
    }

    /// A bare U+000C (as imported) breaks the page by itself.
    func testBarePageBreaks() throws {
        let text = (1...6).map { "Page \($0) text." }.joined(separator: "\u{000C}")
        try pastePlain(text)
        XCTAssertEqual(engine.pageCount, 6, "bare page breaks")
        try checkLayout(context: "bare page breaks", pageBreaks: 5)
        for page in 0..<6 {
            let loc = (storage.string as NSString).range(of: "Page \(page + 1) ").location
            XCTAssertEqual(try pageIndex(ofCharacter: loc), page)
        }
        // Delete one bare break (caret after it, Delete).
        let loc = (storage.string as NSString).range(of: "Page 4 ").location
        let view = focus(at: NSRange(location: loc, length: 0))
        view.deleteBackward(nil)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, 5)
        try checkLayout(context: "after deleting a bare break", pageBreaks: 4)
    }

    /// A page break at the very end opens an empty page for the caret; typing goes there.
    func testPageBreakAtEndThenType() throws {
        try pastePlain("Only text.")
        let view = focus(at: NSRange(location: storage.length, length: 0))
        view.insertPageBreak(nil)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, 2)
        XCTAssertEqual(engine.currentPageIndex(), 1, "caret isn't on the new page")
        type("Second", into: engine.activeTextView!)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, 2)
        XCTAssertEqual(try pageIndex(ofCharacter: storage.length - 1), 1)
        try checkLayout(context: "typing after a trailing page break", pageBreaks: 1)
        // Delete it all back to the break, then the break: one page again.
        let v = focus(at: NSRange(location: storage.length, length: 0))
        for _ in 0..<("Second".count + 2) { v.deleteBackward(nil) }
        waitForLayout()
        XCTAssertEqual(storage.string, "Only text.")
        XCTAssertEqual(engine.pageCount, 1)
        try checkLayout(context: "after deleting the trailing break")
    }

    /// Many consecutive page breaks (Insert ▸ Blank Page ×5) and undo.
    func testBlankPagesAndUndo() throws {
        try pastePlain("Start.\nEnd.")
        let view = focus(at: NSRange(location: 7, length: 0))
        for _ in 0..<5 { view.insertBlankPage(nil); waitForLayout(); _ = focus(at: engine.activeTextView!.selectedRange()) }
        XCTAssertEqual(engine.pageCount, 11)
        try checkLayout(context: "after 5 blank pages", pageBreaks: 10)
        let um = try XCTUnwrap(engine.activeTextView?.undoManager)
        while um.canUndo, pageBreakRanges().count > 0 { um.undo(); waitForLayout() }
        XCTAssertEqual(storage.string, "Start.\nEnd.")
        XCTAssertEqual(engine.pageCount, 1)
        try checkLayout(context: "after undoing the blank pages")
    }

    // MARK: Long content without breaks

    /// One paragraph of ~5,000 words: lines flow across many pages.
    func testSingleParagraphLongerThanSeveralPages() throws {
        let one = PasteAndTypeTests.sampleText(words: 5_000).replacingOccurrences(of: "\n", with: " ")
        try pastePlain(one)
        XCTAssertGreaterThan(engine.pageCount, 5)
        try checkLayout(context: "one long paragraph")
        // Type in the middle and at the end.
        for fraction in [0.5, 1.0] {
            let v = focus(at: NSRange(location: Int(Double(storage.length) * fraction), length: 0))
            type("x", into: v)
            waitForLayout()
            try checkLayout(context: "typing in one long paragraph at \(fraction)")
        }
    }

    /// A table whose rows fill several pages; then typing in its last cell.
    func testTableLongerThanAPage() throws {
        try pastePlain("Before the table.\n")
        let v = focus(at: NSRange(location: storage.length, length: 0))
        v.insertTable(rows: 150, columns: 3)
        waitForLayout()
        XCTAssertGreaterThan(engine.pageCount, 2, "150 table rows should fill several pages")
        try checkLayout(context: "after inserting a long table")
        // Type into the last cell (the paragraph before the final normal paragraph).
        let lastCell = storage.length - 2
        let tv = focus(at: NSRange(location: lastCell, length: 0))
        type("z", into: tv)
        waitForLayout()
        try checkLayout(context: "after typing in the last cell")
    }

    /// One table cell holding more text than fits on a page.
    func testTableCellTallerThanAPage() throws {
        // TextKit 1 never splits a table row across text containers: the row is split into rows
        // no taller than a page (`TableRowSplitter`).
        try pastePlain("Before.\n")
        let tv = focus(at: NSRange(location: storage.length, length: 0))
        tv.insertTable(rows: 1, columns: 2)
        waitForLayout()
        // Into the first cell.
        let cellStart = ("Before.\n" as NSString).length
        let v = focus(at: NSRange(location: cellStart, length: 0))
        let text = PasteAndTypeTests.sampleText(words: 1_500).replacingOccurrences(of: "\n", with: " ")
        v.insertText(text, replacementRange: v.selectedRange())
        waitForLayout()
        XCTAssertGreaterThan(engine.pageCount, 1, "a cell with 1,500 words should take several pages")
        try checkLayout(context: "after filling a cell beyond a page")
        type("q", into: focus(at: NSRange(location: storage.length, length: 0)))
        waitForLayout()
        try checkLayout(context: "after typing after the tall table")
        XCTAssertTrue(storage.string.hasSuffix("q"))
    }

    /// A row split at page ends: printed whole, saved as one row, split again when reopened and
    /// joined again when its text gets short.
    func testTallTableRowSavesAsOneRowAndRejoins() throws {
        try pastePlain("Before.\n")
        let tv = focus(at: NSRange(location: storage.length, length: 0))
        tv.insertTable(rows: 2, columns: 2)
        waitForLayout()
        let cellStart = ("Before.\n" as NSString).length
        let text = PasteAndTypeTests.sampleText(words: 1_500).replacingOccurrences(of: "\n", with: " ")
        let v = focus(at: NSRange(location: cellStart, length: 0))
        v.insertText(text, replacementRange: v.selectedRange())
        waitForLayout()
        // The caret stays after the inserted text.
        let caret = engine.textViews.first!.selectedRange().location
        XCTAssertTrue((storage.string as NSString).substring(to: caret).hasSuffix(String(text.suffix(30))), "caret moved")
        XCTAssertGreaterThan(rowCount(storage), 3, "the tall row wasn't split")
        try checkLayout(context: "after splitting a tall row")

        // Printing shows every line.
        let printEngine = try document.makePrintEngine()
        defer { printEngine.detach() }
        for c in printEngine.layoutManager.textContainers {
            XCTAssertLessThanOrEqual(printEngine.layoutManager.usedRect(for: c).maxY, c.size.height + 1, "printed text cut off")
        }

        // Saved as one row (plus the second) with all the text.
        let joined = TableRowSplitter.joined(storage)
        XCTAssertEqual(rowCount(joined), 2)
        XCTAssertTrue(joined.string.contains(text), "joined text differs")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ktav-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("tall-row.docx")
        let docx = "org.openxmlformats.wordprocessingml.document"
        try document.write(to: url, ofType: docx, for: .saveToOperation, originalContentsURL: nil)
        let model = try DocxReader().read(Data(contentsOf: url))
        let tables = model.blocks.compactMap { block -> DocTable? in if case .table(let t) = block { return t }; return nil }
        XCTAssertEqual(tables.count, 1)
        XCTAssertEqual(Set(tables.first?.cells.map(\.row) ?? []), [0, 1], "saved with more rows than the table has")

        // Reopened: split again.
        let reopened = try KtavDocument(contentsOf: url, ofType: docx)
        reopened.makeWindowControllers()
        let wc = try XCTUnwrap(reopened.windowControllers.first as? DocumentWindowController)
        defer { reopened.close() }
        waitForLayout(engine: wc.engine)
        XCTAssertGreaterThan(rowCount(reopened.textStorage), 3, "the reopened tall row wasn't split")
        XCTAssertTrue(TableRowSplitter.joined(reopened.textStorage).string.contains(text))

        // Deleting most of the cell's text joins the parts again.
        let cell = NSRange(location: cellStart, length: (text as NSString).length - 20)
        let d = focus(at: cell)
        d.insertText("", replacementRange: cell)
        waitForLayout()
        XCTAssertEqual(rowCount(storage), 2, "the parts weren't joined")
        XCTAssertEqual(TableRowSplitter.joined(storage).string, storage.string)
        try checkLayout(context: "after shortening the tall row")
        // Undo brings the split row back.
        let um = try XCTUnwrap(document.undoManager)
        um.undo()
        waitForLayout()
        XCTAssertTrue(TableRowSplitter.joined(storage).string.contains(text), "undo didn't bring the text back")
        XCTAssertGreaterThan(rowCount(storage), 3, "undo didn't bring the split back")
        try checkLayout(context: "after undoing the deletion")
    }

    private func rowCount(_ s: NSAttributedString) -> Int {
        var rows = Set<Int>()
        s.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: s.length)) { v, _, _ in
            if let b = (v as? NSParagraphStyle)?.textBlocks.first as? NSTextTableBlock { rows.insert(b.startingRow) }
        }
        return rows.count
    }

    /// Paragraphs in one bordered box, together taller than a page.
    func testBorderedBoxTallerThanAPage() throws {
        let text = PasteAndTypeTests.sampleText(words: 2_500)
        try pastePlain(text)
        let box = KtavParagraphBlock()
        box.setWidth(1, type: .absoluteValueType, for: .border)
        box.setBorderColor(.black)
        box.setWidth(4, type: .absoluteValueType, for: .padding)
        let full = NSRange(location: 0, length: storage.length)
        let v = focus(at: full)
        XCTAssertTrue(v.shouldChangeText(in: full, replacementString: nil))
        storage.beginEditing()
        storage.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, range, _ in
            let ps = ((value as? NSParagraphStyle) ?? .default).mutableCopy() as! NSMutableParagraphStyle
            ps.textBlocks = [box]
            storage.addAttribute(.paragraphStyle, value: ps.copy(), range: range)
        }
        storage.endEditing()
        v.didChangeText()
        waitForLayout()
        XCTAssertGreaterThan(engine.pageCount, 3)
        try checkLayout(context: "text in one box taller than a page")
        type("x", into: focus(at: NSRange(location: storage.length / 2, length: 0)))
        waitForLayout()
        try checkLayout(context: "typing inside a box spanning pages")
    }

    /// An image taller than a page is scaled down so it (and the text after it) is shown.
    func testImageTallerThanAPage() throws {
        try pastePlain("Before the picture.\nAfter the picture.")
        let image = NSImage(size: NSSize(width: 300, height: 3_000))
        image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 300, height: 3_000).fill(); image.unlockFocus()
        let attachment = NSTextAttachment()
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        let insert = NSMutableAttributedString(attachment: attachment)
        insert.addAttributes(TextDefaults.typingAttributes(), range: NSRange(location: 0, length: insert.length))
        let loc = ("Before the picture.\n" as NSString).length
        let v = focus(at: NSRange(location: loc, length: 0))
        v.insertText(insert, replacementRange: NSRange(location: loc, length: 0))
        waitForLayout()
        let size = try XCTUnwrap(attachment.attachmentCell).cellSize()
        XCTAssertLessThanOrEqual(size.height, engine.contentSize.height, "the picture wasn't scaled to the page")
        try checkLayout(context: "after inserting a tall picture")
        XCTAssertEqual(try pageIndex(ofCharacter: storage.length - 1), engine.pageCount - 1)
    }

    /// A tall picture in a bordered paragraph with Word's largest border spacing (31 pt) above
    /// and below: scaled to fit including the box's padding and lines.
    func testTallImageInBorderedParagraph() throws {
        try pastePlain("Before the picture.\nAfter the picture.")
        let image = NSImage(size: NSSize(width: 200, height: 3_000))
        image.lockFocus(); NSColor.blue.setFill(); NSRect(x: 0, y: 0, width: 200, height: 3_000).fill(); image.unlockFocus()
        let attachment = NSTextAttachment()
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        let box = KtavParagraphBlock()
        box.setWidth(6, type: .absoluteValueType, for: .border)
        box.setBorderColor(.black)
        box.setWidth(31, type: .absoluteValueType, for: .padding)
        let ps = NSMutableParagraphStyle()
        ps.textBlocks = [box]
        let insert = NSMutableAttributedString(attachment: attachment)
        insert.append(NSAttributedString(string: "\n"))
        var attrs = TextDefaults.typingAttributes()
        attrs[.paragraphStyle] = ps.copy()
        insert.addAttributes(attrs, range: NSRange(location: 0, length: insert.length))
        let loc = ("Before the picture.\n" as NSString).length
        let v = focus(at: NSRange(location: loc, length: 0))
        v.insertText(insert, replacementRange: NSRange(location: loc, length: 0))
        waitForLayout()
        let size = try XCTUnwrap(attachment.attachmentCell).cellSize()
        try checkLayout(context: "after inserting a tall picture in a bordered paragraph", estimate: false)
        XCTAssertEqual(try pageIndex(ofCharacter: storage.length - 1), engine.pageCount - 1)
    }

    /// Consecutive bare page breaks (as imported) and one at the very end.
    func testConsecutiveAndTrailingBarePageBreaks() throws {
        try pastePlain("A\u{000C}\u{000C}\u{000C}B\u{000C}")
        XCTAssertEqual(engine.pageCount, 5, "A, two empty pages, B, and an empty page for the caret")
        XCTAssertEqual(try pageIndex(ofCharacter: 4), 3, "B isn't on page 4")
        try checkLayout(context: "consecutive bare page breaks", estimate: false)
        let v = focus(at: NSRange(location: storage.length, length: 0))
        XCTAssertEqual(engine.currentPageIndex(), 4)
        v.deleteBackward(nil)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, 4)
        try checkLayout(context: "after deleting the trailing bare break", estimate: false)
    }

    /// A word at a font size taller than the page (Word allows up to 1638 pt): the text after it
    /// must still be laid out (TextKit can't place a line taller than its container).
    func testHugeFontLineDoesNotHideFollowingText() throws {
        try pastePlain("Small text before.\nBIG\nText after the big word. More text after it.")
        let big = (storage.string as NSString).range(of: "BIG")
        let v = focus(at: big)
        v.applyFontSize(1_000)
        waitForLayout()
        let font = storage.attribute(.font, at: big.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(font?.pointSize ?? 0, 1_000, accuracy: 1, "font size not applied")
        try checkLayout(context: "after making a word 1000 pt", estimate: false)
    }

    /// Space before a paragraph larger than a page (Word allows up to 1584 pt).
    func testHugeSpaceBeforeDoesNotHideText() throws {
        try pastePlain("First paragraph.\nSecond paragraph.\nThird paragraph.")
        let second = (storage.string as NSString).range(of: "Second paragraph.")
        let v = focus(at: NSRange(location: second.location, length: 0))
        let ps = (v.typingAttributes[.paragraphStyle] as? NSParagraphStyle ?? .default).mutableCopy() as! NSMutableParagraphStyle
        ps.paragraphSpacingBefore = 1_000
        XCTAssertTrue(v.shouldChangeText(in: second, replacementString: nil))
        storage.addAttribute(.paragraphStyle, value: ps.copy(), range: second)
        v.didChangeText()
        waitForLayout()
        try checkLayout(context: "after 1000 pt space before", estimate: false)
    }

    // MARK: View mode and page setup

    func testSwitchToDraftAndBackThenType() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 4_000))
        let pages = engine.pageCount
        try checkLayout(context: "after paste")
        controller.setMode(.draft)
        waitForLayout()
        XCTAssertEqual(engine.textViews.count, 1)
        XCTAssertEqual(engine.layoutManager.textContainers.count, 1)
        XCTAssertEqual(engine.layoutManager.firstUnlaidCharacterIndex(), storage.length)
        type("d", into: focus(at: NSRange(location: storage.length / 2, length: 0)))
        waitForLayout()
        let tv = try XCTUnwrap(engine.textViews.first)
        let used = engine.layoutManager.usedRect(for: tv.textContainer!).height
        XCTAssertGreaterThanOrEqual(tv.frame.height + 1, used, "draft view is shorter than its text")
        XCTAssertGreaterThanOrEqual(engine.canvas.frame.height, tv.frame.maxY, "canvas cuts the draft text off")

        controller.setMode(.page)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, pages, accuracy: 1)
        try checkLayout(context: "back in page mode")
        type("p", into: focus(at: NSRange(location: storage.length * 3 / 4, length: 0)))
        waitForLayout()
        try checkLayout(context: "typing after switching back")
    }

    /// Page breaks are ordinary paragraph breaks in Draft and pages again after switching back.
    func testPageBreaksAcrossViewModes() throws {
        try pastePlain("One.\nTwo.\nThree.")
        for loc in [(storage.string as NSString).range(of: "Three").location, (storage.string as NSString).range(of: "Two").location] {
            focus(at: NSRange(location: loc, length: 0)).insertPageBreak(nil)
            waitForLayout()
        }
        XCTAssertEqual(engine.pageCount, 3)
        controller.setMode(.draft)
        waitForLayout()
        let tv = try XCTUnwrap(engine.textViews.first)
        XCTAssertLessThan(engine.layoutManager.usedRect(for: tv.textContainer!).height, 200, "page breaks take room in Draft")
        controller.setMode(.page)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, 3)
        try checkLayout(context: "page breaks after Draft → Page", pageBreaks: 2)
    }

    func testChangePageGeometryOnLongDocument() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 5_000))
        try checkLayout(context: "after paste")
        let base = document.geometry
        let variants: [(String, PageGeometry)] = [
            ("A4", PageGeometry(paper: .a4, orientation: .portrait, margins: base.margins)),
            ("Letter landscape", PageGeometry(paper: .letter, orientation: .landscape, margins: base.margins)),
            ("narrow margins", PageGeometry(width: base.width, height: base.height,
                                            margins: PageMargins(top: 36, bottom: 36, left: 36, right: 36))),
            ("wide margins", PageGeometry(width: base.width, height: base.height,
                                          margins: PageMargins(top: 144, bottom: 144, left: 144, right: 144))),
            ("original", base),
        ]
        for (name, g) in variants {
            document.setGeometry(g)
            waitForLayout()
            XCTAssertEqual(engine.geometry, g)
            try checkLayout(context: "after page setup \(name)")
            type("g", into: focus(at: NSRange(location: storage.length / 3, length: 0)))
            waitForLayout()
            try checkLayout(context: "typing after page setup \(name)")
        }
        // Undo all page setups.
        let um = try XCTUnwrap(document.undoManager)
        um.undo(); waitForLayout()   // the last typing
        try checkLayout(context: "after undo")
    }

    /// Page setup while the caret is near the end (the rebuild lays out to the caret first).
    func testGeometryChangeWithCaretAtEnd() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 4_000))
        _ = focus(at: NSRange(location: storage.length, length: 0))
        document.setGeometry(PageGeometry(paper: .a5, orientation: .portrait, margins: document.geometry.margins))
        waitForLayout()
        try checkLayout(context: "after A5 with caret at end")
        XCTAssertEqual(engine.currentPageIndex(), engine.pageCount - 1)
    }

    // MARK: Undo, delete, paste

    func testUndoRedoBigPaste() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 4_000))
        let pages = engine.pageCount
        let text = storage.string
        let um = try XCTUnwrap(engine.textViews.first?.undoManager)
        um.undo()
        waitForLayout()
        XCTAssertEqual(storage.length, 0)
        XCTAssertEqual(engine.pageCount, 1)
        try checkLayout(context: "after undoing the paste")
        um.redo()
        waitForLayout()
        XCTAssertEqual(storage.string, text)
        XCTAssertEqual(engine.pageCount, pages)
        try checkLayout(context: "after redoing the paste")
        type("r", into: focus(at: NSRange(location: storage.length / 2, length: 0)))
        waitForLayout()
        try checkLayout(context: "after typing after redo")
    }

    /// Select pages 2–4 and delete them; undo; redo.
    func testDeletePagesTwoToFourThenUndoRedo() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 5_000))
        let pages = engine.pageCount
        XCTAssertGreaterThan(pages, 6)
        let lm = engine.layoutManager
        let start = lm.characterRange(forGlyphRange: lm.glyphRange(for: lm.textContainers[1]), actualGlyphRange: nil).location
        let endR = lm.characterRange(forGlyphRange: lm.glyphRange(for: lm.textContainers[3]), actualGlyphRange: nil)
        let range = NSRange(location: start, length: NSMaxRange(endR) - start)
        let text = storage.string
        let v = focus(at: range)
        v.deleteBackward(nil)
        waitForLayout()
        XCTAssertEqual(storage.length, (text as NSString).length - range.length)
        XCTAssertEqual(engine.pageCount, pages - 3, accuracy: 1)
        try checkLayout(context: "after deleting pages 2–4")
        let um = try XCTUnwrap(v.undoManager)
        um.undo(); waitForLayout()
        XCTAssertEqual(storage.string, text)
        XCTAssertEqual(engine.pageCount, pages)
        try checkLayout(context: "after undoing the delete")
        um.redo(); waitForLayout()
        XCTAssertEqual(engine.pageCount, pages - 3, accuracy: 1)
        try checkLayout(context: "after redoing the delete")
        type("y", into: focus(at: NSRange(location: start, length: 0)))
        waitForLayout()
        try checkLayout(context: "after typing at the seam")
    }

    func testSelectAllDeleteThenPasteAgain() throws {
        let text = PasteAndTypeTests.sampleText(words: 4_000)
        try pastePlain(text)
        let pages = engine.pageCount
        let v = focus(at: NSRange(location: 0, length: storage.length))
        v.deleteBackward(nil)
        waitForLayout()
        XCTAssertEqual(storage.length, 0)
        XCTAssertEqual(engine.pageCount, 1)
        try checkLayout(context: "after deleting everything")
        try pastePlain(text)
        XCTAssertEqual(engine.pageCount, pages)
        try checkLayout(context: "after pasting again")
    }

    /// Deleting the last paragraph of the last page (and the break before it).
    func testDeleteLastParagraphOfLastPage() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 3_000))
        let ns = storage.string as NSString
        let lastPara = ns.paragraphRange(for: NSRange(location: ns.length - 1, length: 0))
        let v = focus(at: NSRange(location: lastPara.location - 1, length: lastPara.length + 1))
        v.deleteBackward(nil)
        waitForLayout()
        try checkLayout(context: "after deleting the last paragraph")
        // Then delete back until the last page empties.
        let lm = engine.layoutManager
        let pages = engine.pageCount
        let lastPageStart = lm.characterRange(forGlyphRange: lm.glyphRange(for: lm.textContainers[pages - 1]), actualGlyphRange: nil).location
        let w = focus(at: NSRange(location: lastPageStart, length: storage.length - lastPageStart))
        w.deleteBackward(nil)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, pages - 1, accuracy: 0, "the emptied last page wasn't removed")
        try checkLayout(context: "after emptying the last page")
        type("e", into: engine.activeTextView!)
        waitForLayout()
        try checkLayout(context: "after typing at the new end")
    }

    /// Typing at the first character of page 2 and at the last of page 1, and Return there.
    func testTypingAtPageBoundary() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 3_000))
        let lm = engine.layoutManager
        for _ in 0..<3 {
            let start = lm.characterRange(forGlyphRange: lm.glyphRange(for: lm.textContainers[1]), actualGlyphRange: nil).location
            type("b", into: focus(at: NSRange(location: start, length: 0)))
            waitForLayout()
            try checkLayout(context: "typing at the start of page 2")
            let v = focus(at: NSRange(location: start, length: 0))
            v.insertNewline(nil)
            waitForLayout()
            try checkLayout(context: "Return at the start of page 2")
            v.deleteBackward(nil)
            waitForLayout()
            try checkLayout(context: "Delete at the start of page 2")
        }
        // Many Returns at the end of page 1 push lines to page 2 and beyond.
        let end1 = NSMaxRange(lm.characterRange(forGlyphRange: lm.glyphRange(for: lm.textContainers[0]), actualGlyphRange: nil)) - 1
        let v = focus(at: NSRange(location: end1, length: 0))
        let pages = engine.pageCount
        for _ in 0..<60 { v.insertNewline(nil) }
        waitForLayout()
        XCTAssertGreaterThanOrEqual(engine.pageCount, pages + 1)
        try checkLayout(context: "after 60 Returns at the end of page 1")
        for _ in 0..<60 { engine.activeTextView!.deleteBackward(nil) }
        waitForLayout()
        XCTAssertEqual(engine.pageCount, pages)
        try checkLayout(context: "after deleting the 60 Returns")
    }

    func testPasteTwiceInARow() throws {
        let text = PasteAndTypeTests.sampleText(words: 3_000)
        try pastePlain(text)
        let pages = engine.pageCount
        try pastePlain("\n" + text, waitBetween: false)
        XCTAssertEqual(engine.pageCount, 2 * pages, accuracy: 2)
        try checkLayout(context: "after pasting twice")
        // And twice without letting layout finish in between.
        let v = focus(at: NSRange(location: storage.length / 2, length: 0))
        try paste(text, into: v)
        try paste(text, into: engine.activeTextView!)
        waitForLayout()
        try checkLayout(context: "after two quick pastes in the middle")
    }

    /// ~30,000 words pasted: layout must finish in reasonable time and typing stays fast.
    func testLargePastePerformance() throws {
        let text = PasteAndTypeTests.sampleText(words: 30_000)
        let tv = try XCTUnwrap(engine.textViews.first)
        controller.window?.makeFirstResponder(tv)
        let t0 = Date()
        try paste(text, into: tv)
        let pasteTime = Date().timeIntervalSince(t0)
        waitForLayout(timeout: 120)
        let layoutTime = Date().timeIntervalSince(t0)
        print("[perf] 30k words: paste \(String(format: "%.2f", pasteTime)) s, laid out \(String(format: "%.2f", layoutTime)) s, \(engine.pageCount) pages")
        XCTAssertLessThan(pasteTime, 5, "pasting 30k words blocked the main thread too long")
        XCTAssertLessThan(layoutTime, 30, "laying out 30k words took too long")
        try checkLayout(context: "after 30k words")
        var worst: TimeInterval = 0
        for fraction in [0.1, 0.5, 0.95] {
            let v = focus(at: NSRange(location: Int(Double(storage.length) * fraction), length: 0))
            let t = Date()
            type("x", into: v)
            v.displayIfNeeded()
            worst = max(worst, Date().timeIntervalSince(t))
        }
        print("[perf] worst keystroke \(String(format: "%.3f", worst)) s")
        XCTAssertLessThan(worst, 0.5, "a keystroke in a 30k-word document is slow")
        waitForLayout(timeout: 60)
        try checkLayout(context: "after typing in 30k words")
    }

    // MARK: Header/footer editing while pages come and go

    /// Pages added by background layout while a header is being edited go below the shield.
    func testPagesAddedWhileEditingHeader() throws {
        let tv = try XCTUnwrap(engine.textViews.first)
        controller.window?.makeFirstResponder(tv)
        try paste(PasteAndTypeTests.sampleText(words: 8_000), into: tv)   // no wait: layout continues in the background
        engine.beginHeaderFooterEditing(.header, pageIndex: 0)
        XCTAssertTrue(engine.isEditingHeaderFooter)
        waitForLayout()
        XCTAssertGreaterThan(engine.pageCount, 5)
        try checkLayout(context: "pages added while editing the header")
        let subviews = engine.canvas.subviews
        let shieldIndex = try XCTUnwrap(subviews.firstIndex { $0 === engine.headerFooterShield })
        for (i, page) in engine.textViews.enumerated() {
            let pi = try XCTUnwrap(subviews.firstIndex { $0 === page })
            XCTAssertLessThan(pi, shieldIndex, "page \(i + 1) is above the header/footer shield")
        }
        XCTAssertEqual(engine.headerFooterShield.frame.height, engine.canvas.bounds.height, accuracy: 1,
                       "the shield doesn't cover the new pages")
        engine.endHeaderFooterEditing()
    }

    /// Editing the header of the last page, then Undo removes most of the body text (Edit ▸ Undo
    /// acts on the document's shared undo stack): the header editor must stay on an existing page.
    func testHeaderEditorFollowsWhenItsPageDisappears() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 5_000))
        let pages = engine.pageCount
        XCTAssertGreaterThan(pages, 5)
        engine.beginHeaderFooterEditing(.header, pageIndex: pages - 1)
        let hf = try XCTUnwrap(engine.headerFooterEditorView)
        XCTAssertTrue(engine.pageRect(pages - 1).contains(NSPoint(x: hf.frame.midX, y: hf.frame.midY)))
        // Edit ▸ Undo in the header editor: its undo manager is the document's.
        let um = try XCTUnwrap(hf.undoManager)
        XCTAssertTrue(um === document.undoManager, "the header editor has its own undo stack")
        XCTAssertTrue(um.canUndo)
        um.undo()   // the paste
        waitForLayout()
        XCTAssertEqual(storage.length, 0)
        XCTAssertEqual(engine.pageCount, 1)
        try checkLayout(context: "after undoing the paste while editing a header")
        if engine.isEditingHeaderFooter, let editor = engine.headerFooterEditorView {
            let last = engine.pageRect(engine.pageCount - 1)
            XCTAssertTrue(last.contains(NSPoint(x: editor.frame.midX, y: editor.frame.midY)),
                          "the header editor floats at \(editor.frame), outside every page (last page: \(last))")
            XCTAssertLessThanOrEqual(editor.frame.maxY, engine.canvas.bounds.height, "the header editor is outside the canvas")
            XCTAssertLessThan(engine.currentPageIndex(), engine.pageCount)
        }
    }

    // MARK: Edits while layout is still running

    /// Paste, then immediately select all and delete, without letting background layout finish.
    func testDeleteAllWhileLayoutIsRunning() throws {
        let tv = try XCTUnwrap(engine.textViews.first)
        controller.window?.makeFirstResponder(tv)
        let text = PasteAndTypeTests.sampleText(words: 20_000)
        try paste(text, into: tv)
        pump(0.01)
        let v = focus(at: NSRange(location: 0, length: storage.length))
        v.deleteBackward(nil)
        waitForLayout()
        XCTAssertEqual(engine.pageCount, 1)
        try checkLayout(context: "after deleting everything during layout")
        try paste(text, into: engine.activeTextView!)
        pump(0.01)
        type("t", into: focus(at: NSRange(location: storage.length, length: 0)))   // jumps to the end: forces layout
        waitForLayout()
        try checkLayout(context: "after typing at the end during layout")
    }

    /// Switching to Draft and back while background layout is still running.
    func testModeSwitchWhileLayoutIsRunning() throws {
        let tv = try XCTUnwrap(engine.textViews.first)
        controller.window?.makeFirstResponder(tv)
        try paste(PasteAndTypeTests.sampleText(words: 20_000), into: tv)
        pump(0.01)
        controller.setMode(.draft)
        pump(0.01)
        controller.setMode(.page)
        pump(0.01)
        document.setGeometry(PageGeometry(paper: .a4, orientation: .landscape, margins: document.geometry.margins))
        waitForLayout(timeout: 60)
        try checkLayout(context: "after mode and page-setup switches during layout")
    }

    /// Page setup changed while in Draft, then back to Page.
    func testGeometryChangeInDraftThenPage() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 4_000))
        controller.setMode(.draft)
        waitForLayout()
        document.setGeometry(PageGeometry(paper: .a5, orientation: .portrait, margins: document.geometry.margins))
        waitForLayout()
        XCTAssertEqual(engine.mode, .draft)
        XCTAssertEqual(engine.textViews.count, 1)
        let tv = try XCTUnwrap(engine.textViews.first)
        XCTAssertEqual(tv.textContainer!.size.width, engine.contentSize.width, accuracy: 1)
        controller.setMode(.page)
        waitForLayout()
        try checkLayout(context: "A5 set in Draft, then Page")
    }

    // MARK: Printing / PDF

    /// The off-screen engine used for printing and PDF export paginates like the window.
    func testPrintEngineMatchesWindow() throws {
        var text = PasteAndTypeTests.sampleText(words: 6_000)
        let ns = text as NSString
        // Two page breaks and a bare one.
        let a = ns.paragraphRange(for: NSRange(location: ns.length / 3, length: 0)).location
        let b = ns.paragraphRange(for: NSRange(location: 2 * ns.length / 3, length: 0)).location
        text = ns.replacingCharacters(in: NSRange(location: b, length: 0), with: "\u{000C}")
        text = (text as NSString).replacingCharacters(in: NSRange(location: a, length: 0), with: "\u{000C}\n")
        try pastePlain(text)
        try checkLayout(context: "window", pageBreaks: 2)
        let printEngine = try document.makePrintEngine()
        defer { printEngine.detach() }
        let lm = printEngine.layoutManager
        XCTAssertEqual(lm.firstUnlaidCharacterIndex(), printEngine.textStorage.length, "print layout incomplete")
        var placed = 0
        for c in lm.textContainers { placed = max(placed, NSMaxRange(lm.glyphRange(for: c))) }
        XCTAssertEqual(placed, lm.numberOfGlyphs, "printed pages miss text")
        XCTAssertEqual(printEngine.pageCount, engine.pageCount, "printed page count differs from the window's")
        XCTAssertEqual(printEngine.textViews.count, lm.textContainers.count)
        for (i, tv) in printEngine.textViews.enumerated() {
            XCTAssertTrue(tv.textContainer === lm.textContainers[i], "printed page \(i + 1) shows another page's text")
            XCTAssertEqual(tv.frame.minY, printEngine.textRect(forPage: i).minY, accuracy: 1)
        }
        var range = NSRange()
        XCTAssertTrue(printEngine.canvas.knowsPageRange(&range))
        XCTAssertEqual(range.length, engine.pageCount)
    }

    /// Printing a plain long document (no page breaks).
    func testPrintEnginePlainText() throws {
        try pastePlain(PasteAndTypeTests.sampleText(words: 4_000))
        try checkLayout(context: "window")
        let printEngine = try document.makePrintEngine()
        defer { printEngine.detach() }
        let lm = printEngine.layoutManager
        var placed = 0
        for c in lm.textContainers { placed = max(placed, NSMaxRange(lm.glyphRange(for: c))) }
        XCTAssertEqual(placed, lm.numberOfGlyphs, "printed pages miss text")
        XCTAssertEqual(printEngine.pageCount, engine.pageCount, "printed page count differs from the window's")
    }

    // MARK: Two windows on one document

    /// A second window shares the text storage: both paginate the same text.
    func testTwoWindowsOnOneDocument() throws {
        let second = DocumentWindowController(document: document)
        second.engine.headerFooterContent = document.headerFooterContent
        document.addWindowController(second)
        second.window?.orderFront(nil)
        defer { second.window?.orderOut(nil); second.close() }
        pump(0.2)
        try pastePlain(PasteAndTypeTests.sampleText(words: 4_000))
        waitForLayout(engine: second.engine)
        try checkLayout(context: "first window")
        XCTAssertEqual(second.engine.pageCount, engine.pageCount, "the windows disagree about the page count")
        XCTAssertEqual(second.engine.layoutManager.firstUnlaidCharacterIndex(), storage.length)
        XCTAssertEqual(second.engine.textViews.count, second.engine.layoutManager.textContainers.count)
        // Delete in the second window.
        let v = try XCTUnwrap(second.engine.textViews.first)
        second.window?.makeFirstResponder(v)
        v.setSelectedRange(NSRange(location: 0, length: storage.length / 2))
        v.deleteBackward(nil)
        waitForLayout()
        waitForLayout(engine: second.engine)
        try checkLayout(context: "first window after deleting in the second")
        XCTAssertEqual(second.engine.pageCount, engine.pageCount)
        second.engine.detach()
    }

    // MARK: Helpers

    private var engine: PagedTextEngine { controller.engine }
    private var storage: NSTextStorage { document.textStorage }

    @discardableResult
    private func focus(at range: NSRange) -> EditorTextView {
        let first = engine.textViews.first!
        first.setSelectedRange(range)
        // The page holding the caret, as a click would make first responder.
        var view = first
        if engine.mode == .page, storage.length > 0 {
            let i = engine.currentPageIndex()
            if i < engine.textViews.count { view = engine.textViews[i] }
        }
        controller.window?.makeFirstResponder(view)
        return view
    }

    private func pastePlain(_ text: String, waitBetween: Bool = true) throws {
        let view = engine.activeTextView ?? engine.textViews.first!
        if engine.textViews.first?.selectedRange().location == 0 && storage.length == 0 {
            controller.window?.makeFirstResponder(view)
        }
        try paste(text, into: view)
        waitForLayout()
    }

    private func paste(_ text: String, into view: EditorTextView) throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("app.ktav.tests.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString(text, forType: .string)
        XCTAssertTrue(view.readSelection(from: pb), "paste failed")
    }

    private func pageBreakRanges() -> [NSRange] {
        let ns = storage.string as NSString
        var out: [NSRange] = []
        var r = ns.range(of: "\u{000C}\n")
        while r.location != NSNotFound {
            out.append(r)
            let next = NSMaxRange(r)
            r = ns.range(of: "\u{000C}\n", options: [], range: NSRange(location: next, length: ns.length - next))
        }
        return out
    }

    private func pageIndex(ofCharacter index: Int) throws -> Int {
        let lm = engine.layoutManager
        let glyph = lm.glyphIndexForCharacter(at: index)
        let c = try XCTUnwrap(lm.textContainer(forGlyphAt: glyph, effectiveRange: nil), "character \(index) is on no page")
        return try XCTUnwrap(lm.textContainers.firstIndex { $0 === c })
    }

    /// Every glyph sits in a page, each page's view shows its own container at its place, no
    /// empty pages trail the text, and (with `estimate`) the number of pages matches the text's
    /// height (plus `pageBreaks`).
    private func checkLayout(context: String, pageBreaks: Int = 0, estimate: Bool = true,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let lm = engine.layoutManager
        let glyphs = lm.numberOfGlyphs
        XCTAssertEqual(lm.firstUnlaidCharacterIndex(), storage.length, "layout incomplete \(context)", file: file, line: line)
        var placed = 0
        var usedHeight: CGFloat = 0
        var lastNonEmpty = -1
        for (i, c) in lm.textContainers.enumerated() {
            let r = lm.glyphRange(for: c)
            if r.length > 0 {
                XCTAssertGreaterThanOrEqual(r.location, placed, "page \(i + 1) overlaps the page before \(context)", file: file, line: line)
                XCTAssertEqual(r.location, placed, "glyphs \(placed)..<\(r.location) are on no page \(context)", file: file, line: line)
                lastNonEmpty = i
            }
            placed = max(placed, NSMaxRange(r))
            let used = lm.usedRect(for: c)
            usedHeight += used.height
            // Text below the page's bottom is cut off (not shown, not printed).
            XCTAssertLessThanOrEqual(used.maxY, c.size.height + 1,
                                     "page \(i + 1)'s text runs \(Int(used.maxY - c.size.height)) pt off the bottom of the page \(context)",
                                     file: file, line: line)
        }
        XCTAssertEqual(engine.textViews.count, lm.textContainers.count, "views and containers differ \(context)", file: file, line: line)
        for (i, tv) in engine.textViews.enumerated() where i < lm.textContainers.count {
            XCTAssertTrue(tv.textContainer === lm.textContainers[i], "page \(i + 1) shows another page's text \(context)", file: file, line: line)
            let r = engine.textRect(forPage: i)
            XCTAssertEqual(tv.frame.minY, r.minY, accuracy: 1, "page \(i + 1) is misplaced \(context)", file: file, line: line)
            XCTAssertEqual(tv.frame.minX, r.minX, accuracy: 1, "page \(i + 1) is misplaced horizontally \(context)", file: file, line: line)
            // (The first page's view may be a point or two wider: AppKit rounds it; harmless.)
            XCTAssertEqual(tv.frame.width, r.width, accuracy: 3, "page \(i + 1) has the wrong width \(context)", file: file, line: line)
            XCTAssertEqual(tv.textContainer!.size.width, engine.contentSize.width, accuracy: 1,
                           "page \(i + 1)'s container has the wrong width \(context)", file: file, line: line)
            XCTAssertTrue(tv.superview === engine.canvas, "page \(i + 1) isn't on the canvas \(context)", file: file, line: line)
        }
        XCTAssertEqual(engine.canvas.subviews.filter { $0 is EditorTextView && $0 !== engine.headerFooterEditorView }.count, engine.textViews.count,
                       "stray text views on the canvas \(context)", file: file, line: line)
        XCTAssertEqual(placed, glyphs, "only \(placed) of \(glyphs) glyphs are on a page \(context)", file: file, line: line)
        // No more than one empty page after the text (the extra line after a final paragraph break).
        XCTAssertLessThanOrEqual(engine.pageCount - 1 - max(0, lastNonEmpty), 1,
                                 "\(engine.pageCount - 1 - lastNonEmpty) empty pages trail the text \(context)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(engine.canvas.frame.height, engine.pageRect(engine.pageCount - 1).maxY,
                                    "canvas is shorter than the pages \(context)", file: file, line: line)

        guard estimate else { return }
        // An independent estimate: the text laid out in one endless column.
        let column = NSLayoutManager()
        column.usesFontLeading = true
        let copy = NSTextStorage(attributedString: storage)
        copy.addLayoutManager(column)
        let container = NSTextContainer(size: NSSize(width: engine.contentSize.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        column.addTextContainer(container)
        column.ensureLayout(for: container)
        let height = column.usedRect(for: container).height
        let expected = Int(ceil(height / engine.contentSize.height)) + pageBreaks
        XCTAssertEqual(engine.pageCount, expected, accuracy: max(1, expected / 10) + pageBreaks,
                       "\(engine.pageCount) pages for text \(Int(height)) pt tall (\(expected) expected) \(context)",
                       file: file, line: line)
        // (Page breaks take a line in the column but none on the pages.)
        if pageBreaks == 0 {
            XCTAssertGreaterThanOrEqual(usedHeight, height * 0.9, "pages show less text than there is \(context)",
                                        file: file, line: line)
        }
    }

    private func type(_ s: String, into view: NSTextView) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                     characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 7)!
        view.keyDown(with: event)
    }

    /// Runs the main run loop until background layout (and the page bookkeeping it schedules) settles.
    private func waitForLayout(timeout: TimeInterval = 20, engine other: PagedTextEngine? = nil) {
        let engine = other ?? self.engine
        let deadline = Date().addingTimeInterval(timeout)
        var stableRounds = 0
        var lastPages = -1
        while Date() < deadline {
            pump(0.05)
            let done = engine.layoutManager.firstUnlaidCharacterIndex() >= storage.length
            if done && engine.pageCount == lastPages { stableRounds += 1 } else { stableRounds = 0 }
            lastPages = engine.pageCount
            if stableRounds >= 6 { return }
        }
    }

    private func pump(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}
