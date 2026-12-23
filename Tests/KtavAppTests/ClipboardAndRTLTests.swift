import AppKit
import XCTest
import KtavCore
@testable import Ktav

/// Copy, cut, paste (inside Ktav and from other apps) and Hebrew / mixed-direction editing in the
/// real editor (document, window, page engine and text views).
@MainActor
final class ClipboardAndRTLTests: XCTestCase {

    private var document: KtavDocument!
    private var controller: DocumentWindowController!
    /// The user's general pasteboard, put back after each test.
    private var savedGeneral: [NSPasteboardItem] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        savedGeneral = Self.snapshot(NSPasteboard.general)
        document = KtavDocument()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? DocumentWindowController
        XCTAssertNotNil(controller)
        controller.window?.orderFront(nil)
        pump(0.2)
        controller.window?.makeFirstResponder(editor)
    }

    override func tearDown() async throws {
        document?.updateChangeCount(.changeCleared)
        controller?.window?.orderOut(nil)
        document?.close()
        document = nil
        controller = nil
        let pb = NSPasteboard.general
        pb.clearContents()
        if !savedGeneral.isEmpty { pb.writeObjects(savedGeneral) }
        pump(0.1)
    }

    // MARK: - Copy / cut / paste inside Ktav

    func testCopyPasteInsideKtavKeepsBoldAndText() throws {
        let tv = editor
        tv.insertText("Hello world\nSecond line", replacementRange: tv.selectedRange())
        // Bold "world".
        storage.addAttribute(.font, value: NSFontManager.shared.convert(TextDefaults.bodyFont(), toHaveTrait: .boldFontMask),
                             range: NSRange(location: 6, length: 5))
        pump(0.05)
        tv.setSelectedRange(NSRange(location: 6, length: 5))
        tv.copy(nil)
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.paste(nil)
        pump(0.05)
        XCTAssertEqual(storage.string, "Hello world\nSecond lineworld")
        let font = try XCTUnwrap(storage.attribute(.font, at: storage.length - 1, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold), "pasted text lost its bold")
        // Undo removes exactly the paste.
        tv.undoManager?.undo()
        XCTAssertEqual(storage.string, "Hello world\nSecond line")
        tv.undoManager?.redo()
        XCTAssertEqual(storage.string, "Hello world\nSecond lineworld")
    }

    func testCutPasteUndoRedo() throws {
        let tv = editor
        tv.insertText("one two three", replacementRange: tv.selectedRange())
        tv.breakUndoCoalescing()
        pump(0.05)
        tv.setSelectedRange(NSRange(location: 4, length: 4))   // "two "
        tv.cut(nil)
        pump(0.05)
        XCTAssertEqual(storage.string, "one three")
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.insertText(" ", replacementRange: tv.selectedRange())
        tv.breakUndoCoalescing()
        pump(0.05)
        tv.paste(nil)
        pump(0.05)
        XCTAssertEqual(storage.string, "one three two ")
        tv.undoManager?.undo()   // paste
        XCTAssertEqual(storage.string, "one three ")
        tv.undoManager?.undo()   // space
        tv.undoManager?.undo()   // cut
        XCTAssertEqual(storage.string, "one two three")
        tv.undoManager?.redo()
        XCTAssertEqual(storage.string, "one three")
    }

    /// Whole paragraphs copied in Ktav and pasted into the middle of a paragraph: the first part
    /// joins the paragraph at the insertion point, the last part the one after it.
    func testPasteParagraphsIntoMiddleOfParagraphJoinsFormatting() throws {
        let tv = editor
        tv.insertText("Centered paragraph\nRight one\n", replacementRange: tv.selectedRange())
        setAlignment(.center, paragraphAt: 0)
        setAlignment(.right, paragraphAt: 20)
        // Copy "aph\nRig" (spans the break).
        tv.setSelectedRange(NSRange(location: 15, length: 7))
        tv.copy(nil)
        // A third, left-aligned paragraph; paste into its middle.
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.insertText("ABCDEF", replacementRange: tv.selectedRange())
        let third = storage.length - 6
        setAlignment(.left, paragraphAt: third)
        tv.setSelectedRange(NSRange(location: third + 3, length: 0))
        tv.paste(nil)
        XCTAssertEqual(storage.string, "Centered paragraph\nRight one\nABCaph\nRigDEF")
        // Every character of a paragraph has the same paragraph-level attributes.
        try assertParagraphsUniform()
        // "Rig" + "DEF" is one paragraph, with the destination's (left) formatting.
        let last = tv.paragraphRange(at: storage.length - 1)
        XCTAssertEqual(tv.paragraphStyle(of: last).alignment, .left)
    }

    /// Text copied from inside one table cell is plain text when pasted outside the table.
    func testCopyFromTableCellPasteOutsideLosesTable() throws {
        let tv = editor
        tv.insertText("Before\n", replacementRange: tv.selectedRange())
        tv.insertTable(rows: 2, columns: 2)
        tv.insertText("cell text", replacementRange: tv.selectedRange())
        let cellStart = tv.selectedRange().location - 9
        XCTAssertNotNil(tv.currentTableCellBlock)
        tv.setSelectedRange(NSRange(location: cellStart, length: 4))   // "cell"
        tv.copy(nil)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.paste(nil)
        XCTAssertTrue(storage.string.hasPrefix("cellBefore\n"))
        let ps = tv.paragraphStyle(of: tv.paragraphRange(at: 0))
        XCTAssertTrue(ps.textBlocks.isEmpty, "text pasted outside the table is in a table cell")
        // Whole cell paragraph (with its break) pasted outside also loses the table.
        tv.setSelectedRange(NSRange(location: cellStart + 4, length: 10))   // "cell text\n"
        tv.copy(nil)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.paste(nil)
        XCTAssertTrue(storage.string.hasPrefix("cell text\ncellBefore\n"))
        XCTAssertTrue(tv.paragraphStyle(of: tv.paragraphRange(at: 0)).textBlocks.isEmpty)
        XCTAssertTrue(tv.paragraphStyle(of: tv.paragraphRange(at: 10)).textBlocks.isEmpty)
        try assertParagraphsUniform()
    }

    /// Paragraphs copied in Ktav and pasted into a table cell stay in that cell.
    func testPasteKtavParagraphsIntoTableCell() throws {
        let tv = editor
        tv.insertText("Alpha\nBeta\n", replacementRange: tv.selectedRange())
        tv.setSelectedRange(NSRange(location: 0, length: 11))
        tv.copy(nil)
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.insertTable(rows: 1, columns: 2)
        let cell = try XCTUnwrap(tv.currentTableCellBlock)
        let tableStart = storage.range(of: cell.table, at: tv.selectedRange().location).location
        tv.paste(nil)
        try assertCellsUnbroken(cell: cell, from: tableStart, expectingText: "Alpha\nBeta\n\n")
    }

    // MARK: - Paste from other apps

    /// Rich text from another app (RTF, several paragraphs) pasted into a table cell stays in that
    /// cell: the table must not be split.
    func testPasteRTFParagraphsIntoTableCell() throws {
        let tv = editor
        tv.insertTable(rows: 1, columns: 2)
        let cell = try XCTUnwrap(tv.currentTableCellBlock)
        let tableStart = storage.range(of: cell.table, at: tv.selectedRange().location).location
        try paste { pb in
            let rich = NSAttributedString(string: "Alpha\nBeta\n", attributes: [.font: NSFont(name: "Helvetica", size: 12)!])
            pb.setData(try XCTUnwrap(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:])), forType: .rtf)
            pb.setString(rich.string, forType: .string)
        }
        try assertCellsUnbroken(cell: cell, from: tableStart, expectingText: "Alpha\nBeta\n\n")
    }

    /// A word of rich text pasted at the start of a paragraph doesn't change the paragraph's
    /// formatting (its alignment, direction) — the pasted run joins the paragraph.
    func testPasteRTFWordAtParagraphStartKeepsParagraphFormatting() throws {
        let tv = editor
        tv.insertText("שלום עולם\n", replacementRange: tv.selectedRange())
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.setParagraphDirection(.rightToLeft)
        setAlignment(.center, paragraphAt: 0)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        try paste { pb in
            let rich = NSAttributedString(string: "Word ", attributes: [.font: NSFont(name: "Helvetica", size: 12)!])
            pb.setData(try XCTUnwrap(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:])), forType: .rtf)
            pb.setString(rich.string, forType: .string)
        }
        XCTAssertEqual(storage.string, "Word שלום עולם\n")
        let ps = tv.paragraphStyle(of: tv.paragraphRange(at: 0))
        XCTAssertEqual(ps.alignment, .center, "pasting a word changed the paragraph's alignment")
        XCTAssertEqual(ps.baseWritingDirection, .rightToLeft, "pasting a word changed the paragraph's direction")
        try assertParagraphsUniform()
    }

    /// A word of rich text pasted into a table cell (no paragraph break) leaves the cell in the table.
    func testPasteRTFWordIntoEmptyTableCell() throws {
        let tv = editor
        tv.insertTable(rows: 1, columns: 2)
        let cell = try XCTUnwrap(tv.currentTableCellBlock)
        let tableStart = storage.range(of: cell.table, at: tv.selectedRange().location).location
        try paste { pb in
            let rich = NSAttributedString(string: "Word", attributes: [.font: NSFont(name: "Helvetica", size: 12)!])
            pb.setData(try XCTUnwrap(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:])), forType: .rtf)
            pb.setString(rich.string, forType: .string)
        }
        try assertCellsUnbroken(cell: cell, from: tableStart, expectingText: "Word\n")
    }

    func testPasteHebrewPlainTextIntoEmptyDocumentIsRightToLeft() throws {
        let tv = editor
        try paste { pb in pb.setString("שלום עולם, זה מבחן.\nפסקה שנייה with English.", forType: .string) }
        XCTAssertEqual(storage.string, "שלום עולם, זה מבחן.\nפסקה שנייה with English.")
        XCTAssertEqual(tv.resolvedDirection(ofParagraphAt: 0), .rightToLeft)
        XCTAssertEqual(tv.resolvedDirection(ofParagraphAt: storage.length - 1), .rightToLeft)
        try assertParagraphsUniform()
    }

    /// HTML from a browser with dir="rtl": paragraphs are right-to-left.
    func testPasteRTLHTMLKeepsDirection() throws {
        let tv = editor
        try paste { pb in
            let html = """
            <html><head><meta charset="utf-8"></head><body dir="rtl"><p dir="rtl">שלום עולם</p><p dir="rtl">Hello בעברית</p></body></html>
            """
            pb.setString(html, forType: .html)
            pb.setString("שלום עולם\nHello בעברית", forType: .string)
        }
        XCTAssertTrue(storage.string.contains("שלום עולם"))
        let helloAt = (storage.string as NSString).range(of: "Hello").location
        XCTAssertNotEqual(helloAt, NSNotFound)
        XCTAssertEqual(tv.resolvedDirection(ofParagraphAt: helloAt), .rightToLeft,
                       "an RTL paragraph starting with English lost its direction")
    }

    func testPasteHTMLWithListTableLinkAndImage() throws {
        let tv = editor
        // A 1×1 red PNG.
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="
        try paste { pb in
            let html = """
            <html><body><p>Intro <a href="https://example.com">link</a></p>
            <ul><li>one</li><li>two</li></ul>
            <table border="1"><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>
            <p><img src="data:image/png;base64,\(png)" width="10" height="10"></p><p>End</p></body></html>
            """
            pb.setString(html, forType: .html)
            pb.setString("Intro link\none\ntwo\na b\nc d\nEnd", forType: .string)
        }
        waitForLayout()
        let s = storage.string
        for w in ["Intro", "link", "one", "two", "a", "d", "End"] { XCTAssertTrue(s.contains(w), "missing \(w)") }
        let linkAt = (s as NSString).range(of: "link").location
        XCTAssertNotNil(storage.attribute(.link, at: linkAt, effectiveRange: nil), "link lost")
        try checkLayout(context: "after HTML paste")
        // The document can still be saved (model built) without trouble.
        let model = DocModelBuilder.build(from: storage, geometry: document.geometry, styles: document.styles, headerFooter: nil,
                                          defaultFontFamily: "Arial", defaultFontSize: 12)
        XCTAssertFalse(model.blocks.isEmpty)
        _ = tv
    }

    // MARK: - Control characters

    func testPastePlainTextWithCRLFMakesOneBreakPerLine() throws {
        let tv = editor
        try paste { pb in pb.setString("one\r\ntwo\r\nthree", forType: .string) }
        waitForLayout()
        let s = storage.string as NSString
        var paragraphs = 0
        var p = 0
        while p < s.length {
            paragraphs += 1
            p = NSMaxRange(s.paragraphRange(for: NSRange(location: p, length: 0)))
        }
        XCTAssertEqual(paragraphs, 3)
        // Saved, it is three paragraphs (not five, with empty ones between).
        let model = DocModelBuilder.build(from: storage, geometry: document.geometry, styles: document.styles, headerFooter: nil,
                                          defaultFontFamily: "Arial", defaultFontSize: 12)
        let texts = model.blocks.compactMap { b -> String? in if case .paragraph(let p) = b { return p.plainText } else { return nil } }
        XCTAssertEqual(texts.filter { !$0.isEmpty }, ["one", "two", "three"])
        XCTAssertLessThanOrEqual(texts.count, 4, "CRLF became extra paragraphs: \(texts)")
        // Type at the end of the first line.
        tv.setSelectedRange(NSRange(location: 3, length: 0))
        type("x", into: tv)
        XCTAssertTrue(storage.string.hasPrefix("onex"))
        try checkLayout(context: "after CRLF paste")
    }

    func testPasteTextWithFormFeedAndNULLaysOut() throws {
        let tv = editor
        try paste { pb in pb.setString("before\u{000C}after\u{0000}end\u{2028}line\u{0085}x\u{000B}y", forType: .string) }
        waitForLayout()
        XCTAssertTrue(storage.string.contains("before"))
        try checkLayout(context: "after control-character paste")
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        type("z", into: tv)
        waitForLayout()
        try checkLayout(context: "after typing")
        let model = DocModelBuilder.build(from: storage, geometry: document.geometry, styles: document.styles, headerFooter: nil,
                                          defaultFontFamily: "Arial", defaultFontSize: 12)
        XCTAssertFalse(model.blocks.isEmpty)
    }

    func testPasteVeryLongLineWithoutSpaces() throws {
        let tv = editor
        let long = String(repeating: "abcdefghij", count: 2_000) + String(repeating: "אבגדהוזחטי", count: 2_000)
        try paste { pb in pb.setString(long, forType: .string) }
        waitForLayout()
        XCTAssertEqual(storage.length, long.utf16.count)
        try checkLayout(context: "after long line paste")
        XCTAssertGreaterThan(engine.pageCount, 1)
        tv.setSelectedRange(NSRange(location: storage.length / 2, length: 0))
        type("x", into: tv)
        waitForLayout()
        try checkLayout(context: "after typing in the long line")
    }

    func testPasteEmojiAndCombiningMarks() throws {
        let tv = editor
        let text = "👨‍👩‍👧 שָׁלוֹם e\u{0301} 🇮🇱"
        try paste { pb in pb.setString(text, forType: .string) }
        XCTAssertEqual(storage.string, text)
        // Backspace removes whole characters (grapheme clusters).
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.deleteBackward(nil)
        XCTAssertEqual(storage.string, "👨‍👩‍👧 שָׁלוֹם e\u{0301} ")
        waitForLayout()
        try checkLayout(context: "after emoji paste")
    }

    // MARK: - Paste and Match Style

    func testPasteAndMatchStyleUsesDestinationFormatting() throws {
        let tv = editor
        tv.insertText("Body text", replacementRange: tv.selectedRange())
        // Copy a bold, red word from Ktav, then paste it without its formatting.
        tv.insertText("\nBOLD", replacementRange: NSRange(location: storage.length, length: 0))
        let boldRange = NSRange(location: storage.length - 4, length: 4)
        storage.addAttributes([.font: NSFont.boldSystemFont(ofSize: 30), .foregroundColor: NSColor.red], range: boldRange)
        tv.setSelectedRange(boldRange)
        tv.copy(nil)
        tv.setSelectedRange(NSRange(location: 4, length: 0))
        tv.pasteAsPlainText(nil)
        XCTAssertTrue(storage.string.hasPrefix("BodyBOLD text"))
        let font = try XCTUnwrap(storage.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)
        XCTAssertFalse(font.fontDescriptor.symbolicTraits.contains(.bold), "Paste and Match Style kept bold")
        XCTAssertNotEqual(font.pointSize, 30)
    }

    // MARK: - Typing Hebrew

    func testTypingHebrewInEmptyDocumentIsRightToLeftAndUniform() throws {
        let tv = editor
        for ch in "שלום" { type(String(ch), into: tv) }
        type(" ", into: tv)
        for ch in "abc" { type(String(ch), into: tv) }
        XCTAssertEqual(storage.string, "שלום abc")
        XCTAssertEqual(tv.resolvedParagraphDirection, .rightToLeft)
        tv.insertNewline(nil)
        for ch in "עוד" { type(String(ch), into: tv) }
        XCTAssertEqual(tv.resolvedParagraphDirection, .rightToLeft)
        try assertParagraphsUniform()
    }

    /// Paste replacing a selection spanning pages.
    func testPasteOverSelectionSpanningPages() throws {
        let tv = editor
        try paste { pb in pb.setString(PasteAndTypeTests.sampleText(words: 2_000), forType: .string) }
        waitForLayout()
        let pages = engine.pageCount
        XCTAssertGreaterThan(pages, 2)
        let start = storage.length / 4
        tv.setSelectedRange(NSRange(location: start, length: storage.length / 2))
        try paste { pb in pb.setString("REPLACED שלום\nnew", forType: .string) }
        waitForLayout()
        XCTAssertTrue(storage.string.contains("REPLACED שלום\nnew"))
        try checkLayout(context: "after replacing pages")
        XCTAssertLessThan(engine.pageCount, pages)
        tv.undoManager?.undo()
        waitForLayout()
        XCTAssertFalse(storage.string.contains("REPLACED"))
        try checkLayout(context: "after undo")
    }

    // MARK: - More copy / paste

    /// A list item copied with the text after it, pasted into the middle of a normal paragraph:
    /// each resulting paragraph has one set of paragraph attributes (list, style…) over all its
    /// characters, so deleting the start of the paragraph doesn't turn it into a list item.
    func testPasteListItemIntoMiddleOfParagraphKeepsParagraphUniform() throws {
        let tv = editor
        tv.insertText("item\nnext\n", replacementRange: tv.selectedRange())
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.toggleBulletList(nil)
        XCTAssertNotNil(storage.attribute(.ktavList, at: 0, effectiveRange: nil))
        tv.setSelectedRange(NSRange(location: 0, length: 9))   // "item\nnext"
        tv.copy(nil)
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.insertText("ABCDEF", replacementRange: tv.selectedRange())
        let start = storage.length - 6
        XCTAssertNil(storage.attribute(.ktavList, at: start, effectiveRange: nil))
        tv.setSelectedRange(NSRange(location: start + 3, length: 0))
        tv.paste(nil)
        XCTAssertEqual((storage.string as NSString).substring(from: start), "ABCitem\nnextDEF")
        try assertParagraphsUniform()
        // Delete "ABC": the paragraph is what it was (no list appears).
        let wasList = storage.attribute(.ktavList, at: start, effectiveRange: nil) != nil
        tv.setSelectedRange(NSRange(location: start, length: 3))
        tv.deleteBackward(nil)
        XCTAssertEqual(storage.attribute(.ktavList, at: start, effectiveRange: nil) != nil, wasList,
                       "deleting the start of a paragraph changed its list membership")
    }

    /// A discontiguous selection copied in Ktav pastes the same text other apps get.
    func testCopyMultipleSelectionsPastesSameTextAsPlainString() throws {
        let tv = editor
        tv.insertText("alpha beta gamma", replacementRange: tv.selectedRange())
        tv.setSelectedRanges([NSValue(range: NSRange(location: 0, length: 5)), NSValue(range: NSRange(location: 11, length: 5))],
                             affinity: .downstream, stillSelecting: false)
        tv.copy(nil)
        let plain = try XCTUnwrap(NSPasteboard.general.string(forType: .string))
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.insertText("|", replacementRange: tv.selectedRange())
        tv.paste(nil)
        let pasted = (storage.string as NSString).substring(from: 17)
        XCTAssertEqual(pasted, plain, "Ktav paste differs from what other apps get")
    }

    /// A whole table copied in Ktav and pasted twice gives two independent tables.
    func testCopyTablePasteTwiceGivesIndependentTables() throws {
        let tv = editor
        tv.insertTable(rows: 2, columns: 2)
        let table = try XCTUnwrap(tv.currentTableCellBlock).table
        let range = storage.range(of: table, at: tv.selectedRange().location)
        tv.setSelectedRange(range)
        tv.copy(nil)
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.paste(nil)
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.insertText("between\n", replacementRange: tv.selectedRange())
        tv.paste(nil)
        var tables: [NSTextTable] = []
        storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: storage.length), options: []) { v, _, _ in
            for b in (v as? NSParagraphStyle)?.textBlocks ?? [] {
                if let t = (b as? NSTextTableBlock)?.table, !tables.contains(where: { $0 === t }) { tables.append(t) }
            }
        }
        XCTAssertEqual(tables.count, 3)
        for t in tables {
            let at = storage.range(of: t, at: { () -> Int in
                var loc = 0
                storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: storage.length), options: []) { v, r, stop in
                    if ((v as? NSParagraphStyle)?.textBlocks ?? []).contains(where: { ($0 as? NSTextTableBlock)?.table === t }) {
                        loc = r.location; stop.pointee = true
                    }
                }
                return loc
            }())
            XCTAssertEqual(tv.tableInfo(at: at.location)?.cells.count, 4)
        }
        waitForLayout()
        try checkLayout(context: "after pasting tables")
    }

    /// Hebrew RTF (as TextEdit or Pages put it on the pasteboard): right-to-left and right-aligned.
    func testPasteHebrewRTFKeepsDirectionAndAlignment() throws {
        let tv = editor
        try paste { pb in
            let ps = NSMutableParagraphStyle()
            ps.baseWritingDirection = .rightToLeft
            ps.alignment = .right
            let rich = NSAttributedString(string: "Hello שלום\nעולם\n", attributes: [.font: NSFont(name: "Arial", size: 14)!, .paragraphStyle: ps])
            pb.setData(try XCTUnwrap(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:])), forType: .rtf)
            pb.setString(rich.string, forType: .string)
        }
        XCTAssertTrue(storage.string.hasPrefix("Hello שלום\nעולם\n"))
        XCTAssertEqual(tv.resolvedDirection(ofParagraphAt: 0), .rightToLeft)
        try assertParagraphsUniform()
    }

    /// Rich text with a paragraph break pasted into the middle of a list item (from another app):
    /// the text after the break joins the rest of the item, which stays in the list, as in Word.
    func testPasteRTFWithBreakIntoListItemKeepsTailInList() throws {
        let tv = editor
        tv.insertText("first item\n", replacementRange: tv.selectedRange())
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.toggleBulletList(nil)
        let list = try XCTUnwrap(storage.attribute(.ktavList, at: 0, effectiveRange: nil) as? KtavListAttribute)
        tv.setSelectedRange(NSRange(location: 6, length: 0))   // before "item"
        try paste { pb in
            let rich = NSAttributedString(string: "X\nY", attributes: [.font: NSFont(name: "Helvetica", size: 12)!])
            pb.setData(try XCTUnwrap(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:])), forType: .rtf)
            pb.setString(rich.string, forType: .string)
        }
        XCTAssertEqual(storage.string, "first X\nYitem\n")
        let tail = storage.attribute(.ktavList, at: 8, effectiveRange: nil) as? KtavListAttribute
        XCTAssertEqual(tail, list, "the rest of the list item left the list")
        try assertParagraphsUniform()
    }

    // MARK: - Helpers

    private var engine: PagedTextEngine { controller.engine }
    private var storage: NSTextStorage { document.textStorage }
    private var editor: EditorTextView { engine.textViews.first! }

    private static func snapshot(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy
        }
    }

    /// Pastes what `fill` puts on a private pasteboard (as if copied in another app).
    private func paste(_ fill: (NSPasteboard) throws -> Void) throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("app.ktav.tests.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        try fill(pb)
        let tv = engine.activeTextView ?? editor
        XCTAssertTrue(tv.readSelection(from: pb), "paste failed")
    }

    private func setAlignment(_ a: NSTextAlignment, paragraphAt location: Int) {
        let tv = editor
        tv.changeParagraphs([tv.paragraphRange(at: location)], actionName: nil) { attrs, _ in
            let ps = EditorTextView.mutableStyle(attrs[.paragraphStyle] as? NSParagraphStyle)
            ps.alignment = a
            attrs[.paragraphStyle] = ps.copy()
        }
    }

    /// The paragraph-level attributes are the same over each paragraph.
    private func assertParagraphsUniform(file: StaticString = #filePath, line: UInt = #line) throws {
        let s = storage.string as NSString
        var p = 0
        while p < s.length {
            let para = s.paragraphRange(for: NSRange(location: p, length: 0))
            let first = storage.attributes(at: para.location, effectiveRange: nil)
            for k in EditorTextView.paragraphKeys {
                var r = NSRange()
                let v = storage.attribute(k, at: para.location, longestEffectiveRange: &r, in: para)
                XCTAssertTrue(NSMaxRange(r) >= NSMaxRange(para),
                              "paragraph \(s.substring(with: para).debugDescription): \(k.rawValue) changes inside it",
                              file: file, line: line)
                _ = v
                _ = first
            }
            p = NSMaxRange(para)
        }
    }

    /// Text from `from` up to the end of `cell`'s table is `expectingText` in that cell's table,
    /// and every paragraph of that text is still in a cell of the table.
    private func assertCellsUnbroken(cell: NSTextTableBlock, from: Int, expectingText: String,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        let s = storage.string as NSString
        let tableRange = storage.range(of: cell.table, at: from)
        XCTAssertEqual(tableRange.location, from, "table moved", file: file, line: line)
        var p = from
        var inCell = ""
        while p < s.length {
            let para = s.paragraphRange(for: NSRange(location: p, length: 0))
            let ps = storage.attribute(.paragraphStyle, at: para.location, effectiveRange: nil) as? NSParagraphStyle
            let blocks = ps?.textBlocks.compactMap { $0 as? NSTextTableBlock } ?? []
            guard let b = blocks.first(where: { $0.table === cell.table }) else { break }
            if b === cell { inCell += s.substring(with: para) }
            p = NSMaxRange(para)
        }
        XCTAssertEqual(inCell, expectingText, "the cell doesn't hold the pasted paragraphs (table split?): \(s.debugDescription)",
                       file: file, line: line)
        let info = try XCTUnwrap(editor.tableInfo(at: from), file: file, line: line)
        XCTAssertEqual(info.cells.count, 2, "cells: \(info.cells.count)", file: file, line: line)
    }

    /// Every glyph sits in a page, and the page views show their containers.
    private func checkLayout(context: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let lm = engine.layoutManager
        XCTAssertEqual(lm.firstUnlaidCharacterIndex(), storage.length, "layout incomplete \(context)", file: file, line: line)
        var placed = 0
        for c in lm.textContainers { placed = max(placed, NSMaxRange(lm.glyphRange(for: c))) }
        XCTAssertEqual(engine.textViews.count, lm.textContainers.count, "views and containers differ \(context)", file: file, line: line)
        XCTAssertEqual(placed, lm.numberOfGlyphs, "only \(placed) of \(lm.numberOfGlyphs) glyphs are on a page \(context)",
                       file: file, line: line)
    }

    private func type(_ s: String, into view: NSTextView) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                     characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 7)!
        view.keyDown(with: event)
    }

    private func waitForLayout(timeout: TimeInterval = 20) {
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
