import AppKit
import KtavCore
import XCTest
@testable import Ktav

/// Editing commands and keyboard navigation in a long, multi-page document in the real editor
/// (document, window, page engine, one text view per page sharing one layout manager).
@MainActor
final class EditingCommandsTests: XCTestCase {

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

    // MARK: - Navigation across page boundaries

    /// Down arrow on the last line of page 1 goes to the first line of page 2, which is scrolled
    /// into view; the status bar says "Page 2 of N".
    func testMoveDownFromLastLineOfPage1GoesToPage2() throws {
        try loadLongDocument()
        let start = try lastLineStart(ofPage: 0)
        try placeCaret(at: start)
        try key(.down)
        waitForLayout()
        let loc = selection.location
        XCTAssertEqual(page(ofCharacter: loc), 1, "caret should be on page 2 after ↓ from page 1's last line (at \(loc))")
        XCTAssertEqual(engine.currentPageIndex(), 1)
        XCTAssertEqual(loc, try firstLineRange(ofPage: 1).location, accuracy: 3, "caret should be on page 2's first line")
        assertCaretVisible("after ↓ into page 2")
        try assertStatusBar("after ↓ into page 2")

        // And back up.
        try key(.up)
        waitForLayout()
        XCTAssertEqual(page(ofCharacter: selection.location), 0, "↑ from page 2's first line should return to page 1")
        XCTAssertEqual(selection.location, start, accuracy: 3)
        assertCaretVisible("after ↑ back to page 1")
        try assertStatusBar("after ↑ back to page 1")
    }

    /// Typing after arrowing into page 2 inserts at the caret (on page 2) and the edit is visible.
    func testTypingAfterArrowingIntoPage2() throws {
        try loadLongDocument()
        try placeCaret(at: try lastLineStart(ofPage: 0))
        try key(.down)
        let loc = selection.location
        let snapshot: String = storage.string   // a copy (`storage.string as NSString` is the live string)
        let before = snapshot as NSString
        type("Z")
        waitForLayout()
        let after = storage.string as NSString
        XCTAssertEqual(after.length, before.length + 1)
        XCTAssertEqual(after.substring(with: NSRange(location: loc, length: 1)), "Z", "typed character went elsewhere")
        XCTAssertEqual(page(ofCharacter: loc), 1)
        try checkLayout(context: "after typing on page 2")
    }

    func testMoveToEndAndBeginningOfDocument() throws {
        try loadLongDocument()
        try placeCaret(at: 10)
        try key(.end, modifiers: .command)   // ⌘↓ is moveToEndOfDocument:; use the selector to be layout-independent
        waitForLayout()
        XCTAssertEqual(selection.location, storage.length, "⌘↓ must go to the end of the document")
        XCTAssertEqual(engine.currentPageIndex(), engine.pageCount - 1)
        assertCaretVisible("at end of document")
        try assertStatusBar("at end of document")

        try key(.home, modifiers: .command)
        waitForLayout()
        XCTAssertEqual(selection.location, 0)
        XCTAssertEqual(engine.currentPageIndex(), 0)
        assertCaretVisible("at start of document")
        try assertStatusBar("at start of document")
    }

    /// Page Down repeatedly from the top reaches the last page, and each press moves forward.
    func testPageDownWalksThroughPages() throws {
        try loadLongDocument()
        try placeCaret(at: 0)
        var lastLocation = 0
        var pagesSeen = Set<Int>()
        for i in 0..<(engine.pageCount * 3) {
            try sendToFirstResponder(#selector(NSResponder.pageDown(_:)))
            waitForLayout(timeout: 2)
            let loc = selection.location
            XCTAssertGreaterThanOrEqual(loc, lastLocation, "Page Down #\(i + 1) moved backwards")
            pagesSeen.insert(engine.currentPageIndex())
            assertCaretVisible("after Page Down #\(i + 1)")
            if loc == lastLocation && loc == storage.length { break }
            lastLocation = loc
        }
        XCTAssertEqual(engine.currentPageIndex(), engine.pageCount - 1, "Page Down never reached the last page")
        XCTAssertGreaterThanOrEqual(pagesSeen.count, engine.pageCount - 1, "Page Down skipped pages: \(pagesSeen.sorted())")
    }

    // MARK: - Selections spanning pages

    func testShiftDownAcrossPagesThenBoldAndUndo() throws {
        try loadLongDocument()
        let start = try lastLineStart(ofPage: 0) - 200
        try placeCaret(at: start)
        for _ in 0..<12 { try key(.down, modifiers: .shift) }
        let sel = selection
        XCTAssertEqual(sel.location, start)
        XCTAssertEqual(page(ofCharacter: NSMaxRange(sel) - 1), 1, "⇧↓ ×12 from near page 1's end should reach page 2")
        let original = NSAttributedString(attributedString: storage)

        try sendToFirstResponder(#selector(EditorTextView.toggleBold(_:)))
        waitForLayout()
        storage.enumerateAttribute(.font, in: sel, options: []) { v, r, _ in
            let f = v as? NSFont
            XCTAssertTrue(f.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } ?? false,
                          "not bold at \(r) after Bold on a cross-page selection")
        }
        let outside = storage.attribute(.font, at: NSMaxRange(sel) + 2, effectiveRange: nil) as? NSFont
        XCTAssertFalse(NSFontManager.shared.traits(of: outside!).contains(.boldFontMask), "Bold leaked past the selection")
        try checkLayout(context: "after bold across pages")

        undo()
        XCTAssertTrue(storage.isEqual(to: original), "Undo of bold didn't restore the text exactly")
        redo()
        let f = storage.attribute(.font, at: sel.location, effectiveRange: nil) as? NSFont
        XCTAssertTrue(NSFontManager.shared.traits(of: f!).contains(.boldFontMask), "Redo of bold")
    }

    func testDeleteCrossPageSelectionAndUndo() throws {
        try loadLongDocument()
        let pagesBefore = engine.pageCount
        let start = try lastLineStart(ofPage: 0) - 100
        try placeCaret(at: start)
        for _ in 0..<20 { try key(.down, modifiers: .shift) }
        let sel = selection
        XCTAssertGreaterThan(sel.length, 500)
        let original = storage.string
        let removed = (original as NSString).substring(with: sel)
        let wordsBefore = wordCount(original)
        try sendToFirstResponder(#selector(NSText.delete(_:)))
        waitForLayout()
        XCTAssertEqual(storage.length, (original as NSString).length - sel.length)
        XCTAssertEqual(selection, NSRange(location: start, length: 0))
        try checkLayout(context: "after deleting a cross-page selection")
        try assertStatusBar("after deleting a cross-page selection", expectedWords: wordCount(storage.string))
        XCTAssertLessThan(wordCount(storage.string), wordsBefore - wordCount(removed) + 2)

        undo()
        waitForLayout()
        XCTAssertEqual(storage.string, original, "Undo of a cross-page deletion")
        XCTAssertEqual(engine.pageCount, pagesBefore)
        try checkLayout(context: "after undoing the deletion")
        try assertStatusBar("after undoing the deletion", expectedWords: wordsBefore)
    }

    // MARK: - Whole-document formatting

    func testSelectAllBoldAndBiggerFontThenUndo() throws {
        try loadLongDocument()
        let original = NSAttributedString(attributedString: storage)
        let pagesBefore = engine.pageCount
        try sendToFirstResponder(#selector(NSText.selectAll(_:)))
        XCTAssertEqual(selection, NSRange(location: 0, length: storage.length))

        try sendToFirstResponder(#selector(EditorTextView.toggleBold(_:)))
        waitForLayout()
        try checkLayout(context: "after bold on everything")
        var allBold = true
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length), options: []) { v, _, stop in
            if !((v as? NSFont).map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } ?? false) {
                allBold = false
                stop.pointee = true
            }
        }
        XCTAssertTrue(allBold)

        for _ in 0..<4 { try sendToFirstResponder(#selector(EditorTextView.increaseFontSize(_:))) }
        waitForLayout()
        try checkLayout(context: "after growing the font 4 steps")
        XCTAssertGreaterThan(engine.pageCount, pagesBefore + 1, "a bigger font needs more pages")
        try assertStatusBar("after growing the font", expectedWords: wordCount(storage.string))

        // Caret at the end: the last page is current.
        try placeCaret(at: storage.length)
        waitForLayout()
        XCTAssertEqual(engine.currentPageIndex(), engine.pageCount - 1)
        try assertStatusBar("caret at end after growing the font")

        for _ in 0..<5 { undo() }
        waitForLayout()
        XCTAssertTrue(storage.isEqual(to: original), "Undo didn't restore the document")
        XCTAssertEqual(engine.pageCount, pagesBefore, "page count after undoing formatting")
        try checkLayout(context: "after undoing whole-document formatting")
        try assertStatusBar("after undoing whole-document formatting")
    }

    // MARK: - Styles, lists and indents across pages

    func testHeadingStyleOnManyParagraphsAcrossPagesAndUndo() throws {
        try loadLongDocument()
        let original = NSAttributedString(attributedString: storage)
        let s = storage.mutableString
        // Paragraphs from mid page 1 to mid page 3.
        let a = try lastLineStart(ofPage: 0) - 800
        let b = try lastLineStart(ofPage: 2) - 200
        try selectRange(NSRange(location: a, length: b - a))
        let paragraphs = try XCTUnwrap(engine.activeTextView).selectedParagraphRanges()
        XCTAssertGreaterThan(paragraphs.count, 5)
        let h1 = NSMenuItem()
        h1.representedObject = "Heading1"
        try sendToFirstResponder(#selector(EditorTextView.applyStyleFromSender(_:)), sender: h1)
        waitForLayout()
        XCTAssertEqual(s.length, original.length, "a style must not change the text")
        for p in try XCTUnwrap(engine.activeTextView).selectedParagraphRanges() {
            XCTAssertEqual(storage.attribute(.ktavStyle, at: p.location, effectiveRange: nil) as? String, "Heading1",
                           "paragraph at \(p.location) didn't get Heading 1")
        }
        try checkLayout(context: "after Heading 1 on many paragraphs")
        try assertStatusBar("after Heading 1")
        undo()
        waitForLayout()
        XCTAssertTrue(storage.isEqual(to: original), "Undo of a heading style")
        try checkLayout(context: "after undoing the heading style")
    }

    func testNumberedListAcrossPagesRenumbersAfterDeletingAnItem() throws {
        try loadLongDocument()
        let original = NSAttributedString(attributedString: storage)
        try sendToFirstResponder(#selector(NSText.selectAll(_:)))
        try sendToFirstResponder(#selector(EditorTextView.toggleNumberedList(_:)))
        waitForLayout()
        try checkLayout(context: "after numbering every paragraph")
        let lm = try XCTUnwrap(engine.layoutManager as? KtavLayoutManager)
        var starts = paragraphStarts()
        XCTAssertGreaterThan(starts.count, 30)
        XCTAssertEqual(starts.map { lm.marker(forParagraphAt: $0) }, (1...starts.count).map { "\($0)." as String? },
                       "numbering after applying a list")
        XCTAssertEqual(storage.string, original.string)
        // Word count in the status bar ignores markers (they aren't text).
        try assertStatusBar("after numbering", expectedWords: wordCount(storage.string))

        // Delete the 5th paragraph (on page 1) entirely — select it and press Delete.
        let p5 = storage.mutableString.paragraphRange(for: NSRange(location: starts[4], length: 0))
        try selectRange(p5)
        try sendToFirstResponder(#selector(NSText.delete(_:)))
        waitForLayout()
        starts = paragraphStarts()
        XCTAssertEqual(starts.map { lm.marker(forParagraphAt: $0) }, (1...starts.count).map { "\($0)." as String? },
                       "numbering after deleting an item")

        // Delete an item on page 2 with Backspace from its start: it leaves the list (Word); the
        // items after it renumber from where the list continues.
        let onPage2 = try XCTUnwrap(starts.first { page(ofCharacter: $0) == 1 && $0 > 0 })
        try placeCaret(at: onPage2)
        try sendToFirstResponder(#selector(NSResponder.deleteBackward(_:)))
        waitForLayout()
        XCTAssertNil(storage.attribute(.ktavList, at: onPage2, effectiveRange: nil), "Backspace at item start leaves the list")
        let items = paragraphStarts().filter { storage.attribute(.ktavList, at: $0, effectiveRange: nil) != nil }
        XCTAssertEqual(items.map { lm.marker(forParagraphAt: $0) }, (1...items.count).map { "\($0)." as String? },
                       "numbering after removing an item from the list")

        for _ in 0..<3 { undo() }
        waitForLayout()
        XCTAssertTrue(storage.isEqual(to: original), "Undo back to the plain document")
        let none = paragraphStarts().compactMap { lm.marker(forParagraphAt: $0) }
        XCTAssertTrue(none.isEmpty, "markers left after undoing the list: \(none.prefix(5))")
        try checkLayout(context: "after undoing the list")
    }

    func testIncreaseDecreaseIndentAcrossPages() throws {
        try loadLongDocument()
        let original = NSAttributedString(attributedString: storage)
        let pagesBefore = engine.pageCount
        try sendToFirstResponder(#selector(NSText.selectAll(_:)))
        for _ in 0..<6 { try sendToFirstResponder(#selector(EditorTextView.increaseIndent(_:))) }
        waitForLayout()
        for p in paragraphStarts() {
            let ps = storage.attribute(.paragraphStyle, at: p, effectiveRange: nil) as? NSParagraphStyle
            XCTAssertEqual(ps?.headIndent ?? 0, 216, accuracy: 0.5, "indent of paragraph at \(p)")
        }
        try checkLayout(context: "after indenting everything 3 inches")
        XCTAssertGreaterThan(engine.pageCount, pagesBefore, "narrower lines need more pages")
        for _ in 0..<6 { try sendToFirstResponder(#selector(EditorTextView.decreaseIndent(_:))) }
        waitForLayout()
        for p in paragraphStarts() {
            let ps = storage.attribute(.paragraphStyle, at: p, effectiveRange: nil) as? NSParagraphStyle
            XCTAssertEqual(ps?.headIndent ?? 0, 0, accuracy: 0.5)
        }
        XCTAssertEqual(engine.pageCount, pagesBefore)
        try checkLayout(context: "after outdenting")
        for _ in 0..<12 { undo() }
        waitForLayout()
        XCTAssertTrue(storage.isEqual(to: original), "12 undos restore the document")
        XCTAssertEqual(engine.pageCount, pagesBefore)
    }

    // MARK: - Paragraph breaks at page boundaries

    /// Return at the very end of page 1's last line, then Backspace: the document is the same again.
    func testReturnAtEndOfPageThenBackspace() throws {
        try loadLongDocument()
        let original = storage.string
        let pagesBefore = engine.pageCount
        let lastGlyphRange = engine.layoutManager.glyphRange(for: engine.layoutManager.textContainers[0])
        var end = engine.layoutManager.characterIndexForGlyph(at: NSMaxRange(lastGlyphRange) - 1)
        // Put the caret before a trailing space / break so we're at the visible end of the line.
        while end > 0, (storage.string as NSString).character(at: end) == 0x20 || (storage.string as NSString).character(at: end) == 0x0A { end -= 1 }
        end += 1
        try placeCaret(at: end)
        try sendToFirstResponder(#selector(NSResponder.insertNewline(_:)))
        waitForLayout()
        XCTAssertEqual(storage.length, (original as NSString).length + 1)
        XCTAssertEqual(selection.location, end + 1)
        XCTAssertEqual(engine.currentPageIndex(), page(ofCharacter: min(end + 1, storage.length - 1)))
        try checkLayout(context: "after Return at the end of page 1")
        assertCaretVisible("after Return at the end of page 1")
        try assertStatusBar("after Return at the end of page 1")

        try sendToFirstResponder(#selector(NSResponder.deleteBackward(_:)))
        waitForLayout()
        XCTAssertEqual(storage.string, original, "Backspace undoes the Return")
        XCTAssertEqual(engine.pageCount, pagesBefore)
        try checkLayout(context: "after Backspace")
    }

    /// Backspace at the first character of page 2 (when it starts a paragraph) joins it with the
    /// paragraph on page 1; Undo splits them again.
    func testBackspaceAtStartOfPage2JoinsParagraphs() throws {
        try loadLongDocument()
        // Make page 2 start with a paragraph: insert a page break at a paragraph end on page 1.
        let firstOf2 = try firstLineRange(ofPage: 1).location
        let s = storage.mutableString
        let paraStart = s.paragraphRange(for: NSRange(location: firstOf2, length: 0)).location
        try placeCaret(at: paraStart)
        try sendToFirstResponder(#selector(EditorTextView.insertPageBreak(_:)))
        waitForLayout()
        let p2 = paraStart + 2
        let pageOfP2 = page(ofCharacter: p2)
        XCTAssertEqual(pageOfP2, page(ofCharacter: paraStart > 0 ? paraStart - 1 : 0) + 1, "text after a page break starts a new page")
        let original = storage.string
        try placeCaret(at: p2)
        waitForLayout()
        try assertStatusBar("caret at start of the page after the break")
        // Backspace twice: first the page-break paragraph mark, then the U+000C.
        try sendToFirstResponder(#selector(NSResponder.deleteBackward(_:)))
        try sendToFirstResponder(#selector(NSResponder.deleteBackward(_:)))
        waitForLayout()
        XCTAssertEqual(storage.length, (original as NSString).length - 2)
        XCTAssertFalse(storage.string.contains("\u{000C}"), "page break should be gone")
        try checkLayout(context: "after removing the page break with Backspace")
        try assertStatusBar("after removing the page break with Backspace")
        // One more Backspace joins the paragraph with the previous one (across pages before).
        let before = storage.string
        try sendToFirstResponder(#selector(NSResponder.deleteBackward(_:)))
        waitForLayout()
        XCTAssertEqual(storage.length, (before as NSString).length - 1)
        try checkLayout(context: "after joining paragraphs")
        // Consecutive Backspaces form one undo group (AppKit's typing coalescing): Undo restores
        // either the joined paragraph only or the page break too.
        let pageBreakText = original
        undo()
        waitForLayout()
        XCTAssertTrue(storage.string == before || storage.string == pageBreakText,
                      "Undo after Backspaces: " + describeDifference(storage.string, pageBreakText))
        try checkLayout(context: "after undoing the Backspaces")
    }

    /// ↓ from the start of the document (column 0) visits every line in order; ↑ from the end
    /// visits them all again backwards. Page boundaries must neither skip a line nor stop the caret.
    func testArrowKeysVisitEveryLineAtColumnZero() throws {
        try loadLongDocument()
        try walkLines(context: "English LTR")
    }

    /// The same walk a few characters into each line (the caret isn't at the container's edge).
    func testArrowKeysVisitEveryLineMidLine() throws {
        try loadLongDocument()
        let lines = lineStarts()
        try placeCaret(at: 2)
        var problems: [String] = []
        for i in 1..<lines.count {
            try key(.down)
            let loc = selection.location
            let next = i + 1 < lines.count ? lines[i + 1] : storage.length + 1
            if !(loc >= lines[i] && loc < next) {
                problems.append("↓ #\(i): expected line \(i) [\(lines[i]), \(next)) got \(loc)")
                try placeCaret(at: lines[i] + 2)
            }
        }
        XCTAssertTrue(problems.isEmpty, "\(problems.count) wrong ↓ moves:\n" + problems.prefix(8).joined(separator: "\n"))
    }

    func testSelectAllDeleteThenUndo() throws {
        try loadLongDocument()
        let original = NSAttributedString(attributedString: storage)
        let pages = engine.pageCount
        try sendToFirstResponder(#selector(NSText.selectAll(_:)))
        try sendToFirstResponder(#selector(NSText.delete(_:)))
        waitForLayout()
        XCTAssertEqual(storage.length, 0)
        XCTAssertEqual(engine.pageCount, 1, "an empty document has one page")
        XCTAssertTrue(controller.window?.firstResponder === engine.textViews[0], "focus must be on the remaining page")
        try assertStatusBar("after deleting everything", expectedWords: 0)
        type("A")
        waitForLayout()
        XCTAssertEqual(storage.string, "A")
        undo()
        undo()
        waitForLayout()
        XCTAssertTrue(storage.isEqual(to: original), "Undo of Select All + Delete")
        XCTAssertEqual(engine.pageCount, pages)
        try checkLayout(context: "after undoing delete-all")
        try assertStatusBar("after undoing delete-all")
    }

    /// Forward Delete at the end of the last paragraph that ends on page 1 joins the next one.
    func testForwardDeleteJoinsParagraphAcrossPageBoundary() throws {
        try loadLongDocument()
        let s = storage.mutableString
        let lastOnPage1 = try lastLineStart(ofPage: 0)
        let para = s.paragraphRange(for: NSRange(location: lastOnPage1, length: 0))
        let end = NSMaxRange(para) - 1   // before its "\n"
        XCTAssertEqual(s.character(at: end), 0x0A)
        let original = storage.string
        try placeCaret(at: end)
        try sendToFirstResponder(#selector(NSResponder.deleteForward(_:)))
        waitForLayout()
        XCTAssertEqual(storage.length, (original as NSString).length - 1)
        XCTAssertNotEqual(storage.mutableString.character(at: end), 0x0A)
        XCTAssertEqual(selection.location, end)
        try checkLayout(context: "after joining with forward Delete")
        try assertStatusBar("after joining with forward Delete")
        undo()
        waitForLayout()
        XCTAssertEqual(storage.string, original)
    }

    /// Switching to Draft and back keeps the caret's page current and visible.
    func testDraftAndBackKeepsCaretPage() throws {
        try loadLongDocument()
        let target = try firstLineRange(ofPage: 3).location + 10
        try placeCaret(at: target)
        waitForLayout()
        controller.setMode(.draft)
        waitForLayout()
        try assertStatusBar("in Draft")
        controller.setMode(.page)
        waitForLayout()
        XCTAssertEqual(selection.location, target)
        XCTAssertEqual(engine.currentPageIndex(), 3)
        try checkLayout(context: "after Draft → Print Layout")
        assertCaretVisible("after Draft → Print Layout")
        try assertStatusBar("after Draft → Print Layout")
    }

    /// Find bar ▸ Replace All on a long document: every match is replaced, Undo restores it.
    func testReplaceAllInFindBar() throws {
        try loadLongDocument()
        let original = storage.string
        let matches = original.components(separatedBy: "fox").count - 1
        XCTAssertGreaterThan(matches, 50)
        try placeCaret(at: 0)
        let tv = try XCTUnwrap(controller.window?.firstResponder as? EditorTextView)
        let show = NSMenuItem()
        show.tag = NSTextFinder.Action.showReplaceInterface.rawValue
        tv.performTextFinderAction(show)
        pump(0.3)
        let bar = try XCTUnwrap(controller.scrollView.findBarView, "no find bar")
        let fields = textFields(in: bar)
        XCTAssertGreaterThanOrEqual(fields.count, 2, "find and replace fields")
        guard fields.count >= 2 else { return }
        fields[0].stringValue = "fox"
        fields[0].sendAction(fields[0].action, to: fields[0].target)
        fields[1].stringValue = "wolverine"
        fields[1].sendAction(fields[1].action, to: fields[1].target)
        pump(0.3)
        let all = NSMenuItem()
        all.tag = NSTextFinder.Action.replaceAll.rawValue
        tv.performTextFinderAction(all)
        waitForLayout()
        let expected = original.replacingOccurrences(of: "fox", with: "wolverine")
        guard storage.string != original else {
            throw XCTSkip("could not drive the find bar's Replace All from the test")
        }
        XCTAssertEqual(storage.string, expected, describeDifference(storage.string, expected))
        try checkLayout(context: "after Replace All")
        try assertStatusBar("after Replace All", expectedWords: wordCount(expected))
        undo()
        waitForLayout()
        XCTAssertEqual(storage.string, original, "Undo of Replace All")
        try checkLayout(context: "after undoing Replace All")
    }

    // MARK: - Right-to-left paragraphs at page boundaries

    /// Hebrew text in right-to-left paragraphs: ↓ / ↑ from the start of a line (its right edge)
    /// visit every line, across page boundaries too.
    func testArrowKeysVisitEveryLineHebrewRTL() throws {
        try loadLongDocument(direction: .rightToLeft, text: Self.hebrewText())
        // AppKit (a plain NSTextView too) puts the caret one character into the next line here:
        // only the line is checked.
        try walkLines(context: "Hebrew RTL", exact: false)
    }

    /// English text in right-to-left paragraphs (the default when the default direction setting is
    /// right-to-left): ↓ on the last line of a page always moves the caret to the next page, ↑ on
    /// a page's first line to the previous page's last line.
    func testArrowKeysCrossPagesInRTLParagraphsWithEnglishText() throws {
        try loadLongDocument(direction: .rightToLeft)
        var problems: [String] = []
        for b in 0..<(engine.pageCount - 1) {
            let lastLine = try lastLineStart(ofPage: b)
            try placeCaret(at: lastLine)
            try key(.down)
            if page(ofCharacter: selection.location) != b + 1 {
                problems.append("↓ from page \(b + 1)'s last line (\(lastLine)) left the caret at \(selection.location) on page \(page(ofCharacter: selection.location) + 1)")
            }
            let first = try firstLineRange(ofPage: b + 1)
            try placeCaret(at: first.location)
            try key(.up)
            let lastRange = lineRange(containing: lastLine)
            if !NSLocationInRange(selection.location, lastRange) && selection.location != NSMaxRange(lastRange) {
                problems.append("↑ from page \(b + 2)'s first line (\(first.location)) went to \(selection.location), not page \(b + 1)'s last line \(lastRange)")
            }
        }
        XCTAssertTrue(problems.isEmpty, problems.joined(separator: "\n"))
    }

    // MARK: - View mode switches (crash)

    /// Print Layout → Draft → Print Layout, then closing the window must not crash. Runs the
    /// scenario in a child xctest process (a crash there would otherwise kill this whole run).
    func testSwitchingViewModeThenClosingDoesNotCrash() throws {
        try runCrashScenarioInChildProcess("viewMode")
    }

    /// The same with a Page Setup change (a new page geometry rebuilds the page views too).
    func testChangingPageSetupThenClosingDoesNotCrash() throws {
        try runCrashScenarioInChildProcess("pageSetup")
    }

    /// The scenarios run by the child process (skipped in a normal run).
    func testCrashScenarioChild() throws {
        guard let scenario = ProcessInfo.processInfo.environment["KTAV_CRASH_SCENARIO"] else {
            throw XCTSkip("run only as a child process by the crash tests")
        }
        try loadLongDocument()
        switch scenario {
        case "viewMode":
            controller.setMode(.draft)
            waitForLayout()
            pump(1.0)
            controller.setMode(.page)
            waitForLayout()
            pump(1.0)
        default:
            var g = engine.geometry
            g.margins.left += 36
            engine.geometry = g
            waitForLayout()
            pump(1.0)
        }
        // tearDown closes the document (the crash happened in PagedTextEngine.detach()).
    }

    private func runCrashScenarioInChildProcess(_ scenario: String) throws {
        let xctest = ProcessInfo.processInfo.arguments[0]
        let bundle = Bundle(for: Self.self).bundlePath
        guard FileManager.default.isExecutableFile(atPath: xctest), xctest.hasSuffix("xctest") else {
            throw XCTSkip("not running under xctest (\(xctest))")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: xctest)
        p.arguments = ["-XCTest", "KtavAppTests.EditingCommandsTests/testCrashScenarioChild", bundle]
        var env = ProcessInfo.processInfo.environment
        env["KTAV_CRASH_SCENARIO"] = scenario
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let log = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(p.terminationReason == .uncaughtSignal,
                       "the window close crashed (signal \(p.terminationStatus)) after the \(scenario) change")
        XCTAssertTrue(log.contains("testCrashScenarioChild]' passed"),
                      "child run didn't pass: \(log.suffix(600))")
    }

    /// Return pressed repeatedly at the end of the document opens a new page; the caret's page
    /// is current, visible and shown in the status bar. Backspace removes the page again.
    func testReturnsAtEndAddPageThenBackspacesRemoveIt() throws {
        try loadLongDocument()
        let original = storage.string
        let pages = engine.pageCount
        try placeCaret(at: storage.length)
        var returns = 0
        while engine.pageCount == pages, returns < 80 {
            try sendToFirstResponder(#selector(NSResponder.insertNewline(_:)))
            returns += 1
            waitForLayout(timeout: 2)
        }
        XCTAssertEqual(engine.pageCount, pages + 1, "Returns at the end never opened a page")
        XCTAssertEqual(selection.location, storage.length)
        XCTAssertEqual(engine.currentPageIndex(), engine.pageCount - 1, "the caret is on the new page")
        assertCaretVisible("after the Return that opened a page")
        try assertStatusBar("after the Return that opened a page")
        try checkLayout(context: "after Returns at the end")
        for _ in 0..<returns { try sendToFirstResponder(#selector(NSResponder.deleteBackward(_:))) }
        waitForLayout()
        XCTAssertEqual(storage.string, original)
        XCTAssertEqual(engine.pageCount, pages, "Backspaces must remove the new page")
        XCTAssertEqual(engine.currentPageIndex(), pages - 1)
        try assertStatusBar("after the Backspaces")
        try checkLayout(context: "after the Backspaces")
    }

    /// Return in the middle of a numbered item on page 3 splits it: the items after it renumber;
    /// Undo restores the numbering.
    func testReturnInsideListItemOnPage3Renumbers() throws {
        try loadLongDocument()
        try sendToFirstResponder(#selector(NSText.selectAll(_:)))
        try sendToFirstResponder(#selector(EditorTextView.toggleNumberedList(_:)))
        waitForLayout()
        document.undoManager?.removeAllActions()
        let lm = try XCTUnwrap(engine.layoutManager as? KtavLayoutManager)
        let count = paragraphStarts().count
        let mid = try firstLineRange(ofPage: 2).location + 20
        try placeCaret(at: mid)
        try sendToFirstResponder(#selector(NSResponder.insertNewline(_:)))
        waitForLayout()
        let starts = paragraphStarts()
        XCTAssertEqual(starts.count, count + 1)
        XCTAssertEqual(starts.map { lm.marker(forParagraphAt: $0) }, (1...starts.count).map { "\($0)." as String? },
                       "numbering after splitting an item on page 3")
        try checkLayout(context: "after splitting a list item")
        try assertStatusBar("after splitting a list item")
        undo()
        waitForLayout()
        let back = paragraphStarts()
        XCTAssertEqual(back.count, count)
        XCTAssertEqual(back.map { lm.marker(forParagraphAt: $0) }, (1...count).map { "\($0)." as String? },
                       "numbering after undoing the split")
    }

    // MARK: - Fast typing

    func testTyping500CharactersAtStartOfLongDocument() throws {
        try loadLongDocument()
        let original = storage.string
        let pagesBefore = engine.pageCount
        try placeCaret(at: 0)
        let text = String(repeating: "abcd ", count: 100)
        let t0 = Date()
        for ch in text { type(String(ch)) }
        let typing = Date().timeIntervalSince(t0)
        waitForLayout()
        XCTAssertEqual(storage.string, text + original, "typed text")
        XCTAssertEqual(selection.location, 500)
        XCTAssertLessThan(typing, 10, "500 keystrokes took \(typing) s")
        try checkLayout(context: "after typing 500 characters at the start")
        XCTAssertEqual(engine.pageCount, pagesBefore, accuracy: 1)
        try assertStatusBar("after typing 500 characters", expectedWords: wordCount(storage.string))
        // One undo removes the typing (it may be coalesced into a few groups).
        var n = 0
        while storage.string != original, n < 600, document.undoManager?.canUndo == true { undo(); n += 1 }
        XCTAssertEqual(storage.string, original, "undo of the typing")
        waitForLayout()
        try checkLayout(context: "after undoing the typing")
    }

    // MARK: - Status bar after paste

    func testStatusBarAfterPasteAndAfterMovingThroughPages() throws {
        try loadLongDocument()
        try assertStatusBar("after paste", expectedWords: wordCount(storage.string))
        for p in 0..<engine.pageCount {
            try placeCaret(at: try firstLineRange(ofPage: p).location + 1)
            waitForLayout(timeout: 2)
            XCTAssertEqual(engine.currentPageIndex(), p)
            try assertStatusBar("caret on page \(p + 1)")
        }
    }

    // MARK: - Helpers: document

    private var engine: PagedTextEngine { controller.engine }
    private var storage: NSTextStorage { document.textStorage }
    private var selection: NSRange { engine.textViews[0].selectedRange() }

    /// Pastes ~3,200 words of English. The paragraphs are made explicitly left-to-right (the
    /// user's default direction setting may be right-to-left, which puts the caret of English
    /// text at the other edge), unless `direction` says otherwise.
    private func loadLongDocument(words: Int = 3_200, direction: NSWritingDirection = .leftToRight,
                                  text custom: String? = nil) throws {
        let text = custom ?? PasteAndTypeTests.sampleText(words: words)
        let tv = try XCTUnwrap(engine.textViews.first)
        controller.window?.makeFirstResponder(tv)
        let pb = NSPasteboard(name: NSPasteboard.Name("app.ktav.tests.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString(text, forType: .string)
        XCTAssertTrue(tv.readSelection(from: pb), "paste failed")
        waitForLayout()
        XCTAssertGreaterThanOrEqual(engine.pageCount, 5, "need a multi-page document")
        if direction != .natural {
            tv.setSelectedRange(NSRange(location: 0, length: storage.length))
            tv.setParagraphDirection(direction)
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            waitForLayout()
        }
        try checkLayout(context: "after paste")
        // A fresh undo stack: the tests' undos stop at the paste.
        document.undoManager?.removeAllActions()
    }

    /// ↓ from the start of the text visits every line start; ↑ from the last visits them back.
    private func walkLines(context: String, exact: Bool = true, file: StaticString = #filePath, line: UInt = #line) throws {
        let lines = lineStarts()
        func ok(_ loc: Int, _ i: Int) -> Bool {
            if exact { return loc == lines[i] }
            let next = i + 1 < lines.count ? lines[i + 1] : storage.length + 1
            return loc >= lines[i] && loc < next
        }
        try placeCaret(at: 0)
        var problems: [String] = []
        for i in 1..<lines.count {
            try key(.down)
            let loc = selection.location
            if !ok(loc, i) {
                problems.append("↓ #\(i): expected \(lines[i]) (page \(page(ofCharacter: lines[i]) + 1)) got \(loc) (line \(lines.lastIndex { $0 <= loc } ?? -1))")
                try placeCaret(at: lines[i])
            }
        }
        for i in stride(from: lines.count - 2, through: 0, by: -1) {
            try key(.up)
            let loc = selection.location
            if !ok(loc, i) {
                problems.append("↑ to line \(i): expected \(lines[i]) (page \(page(ofCharacter: lines[i]) + 1)) got \(loc) (line \(lines.lastIndex { $0 <= loc } ?? -1))")
                try placeCaret(at: lines[i])
            }
        }
        XCTAssertTrue(problems.isEmpty, "\(problems.count) wrong moves \(context):\n" + problems.prefix(10).joined(separator: "\n"),
                      file: file, line: line)
    }

    private func lineRange(containing location: Int) -> NSRange {
        let lm = engine.layoutManager
        var lr = NSRange()
        _ = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: location), effectiveRange: &lr)
        return lm.characterRange(forGlyphRange: lr, actualGlyphRange: nil)
    }

    /// ~3,000 Hebrew words in paragraphs of 40–120 words.
    static func hebrewText() -> String {
        let english = PasteAndTypeTests.sampleText(words: 3_000)
        let map = ["the": "ה", "quick": "מהיר", "brown": "חום", "fox": "שועל", "jumps": "קופץ", "over": "מעל",
                   "lazy": "עצלן", "dog": "כלב", "while": "בזמן", "writers": "כותבים", "document": "מסמך",
                   "paragraph": "פסקה", "editor": "עורך", "pages": "דפים", "layout": "פריסה", "simple": "פשוט",
                   "text": "טקסט", "keeps": "שומר", "growing": "גדל", "and": "וגם", "again": "שוב", "with": "עם",
                   "every": "כל", "sentence": "משפט", "we": "אנחנו", "add": "מוסיפים", "more": "עוד"]
        return english.components(separatedBy: "\n").map { p in
            p.dropLast().split(separator: " ").map { map[$0.lowercased()] ?? "מילה" }.joined(separator: " ") + "."
        }.joined(separator: "\n")
    }

    /// The first character of every line fragment, in order.
    private func lineStarts() -> [Int] {
        let lm = engine.layoutManager
        var result: [Int] = []
        var g = 0
        while g < lm.numberOfGlyphs {
            var lr = NSRange()
            _ = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: &lr)
            result.append(lm.characterIndexForGlyph(at: lr.location))
            g = NSMaxRange(lr)
        }
        return result
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        var result: [NSTextField] = []
        for v in view.subviews {
            if let f = v as? NSTextField, f.isEditable { result.append(f) }
            result += textFields(in: v)
        }
        return result
    }

    private func paragraphStarts() -> [Int] {
        let s = storage.mutableString
        var result: [Int] = []
        var p = 0
        while p < s.length {
            result.append(p)
            let r = s.paragraphRange(for: NSRange(location: p, length: 0))
            p = NSMaxRange(r)
        }
        return result
    }

    private func page(ofCharacter index: Int) -> Int {
        let lm = engine.layoutManager
        let ci = max(0, min(index, storage.length - 1))
        let g = lm.glyphIndexForCharacter(at: ci)
        guard let c = lm.textContainer(forGlyphAt: g, effectiveRange: nil) else { return -1 }
        return lm.textContainers.firstIndex { $0 === c } ?? -1
    }

    private func firstLineRange(ofPage index: Int) throws -> NSRange {
        let lm = engine.layoutManager
        let gr = lm.glyphRange(for: lm.textContainers[index])
        XCTAssertGreaterThan(gr.length, 0)
        var lineRange = NSRange()
        _ = lm.lineFragmentRect(forGlyphAt: gr.location, effectiveRange: &lineRange)
        return lm.characterRange(forGlyphRange: lineRange, actualGlyphRange: nil)
    }

    private func lastLineStart(ofPage index: Int) throws -> Int {
        let lm = engine.layoutManager
        let gr = lm.glyphRange(for: lm.textContainers[index])
        XCTAssertGreaterThan(gr.length, 0)
        var lineRange = NSRange()
        _ = lm.lineFragmentRect(forGlyphAt: NSMaxRange(gr) - 1, effectiveRange: &lineRange)
        return lm.characterIndexForGlyph(at: lineRange.location)
    }

    // MARK: - Helpers: input

    private func placeCaret(at location: Int) throws {
        try selectRange(NSRange(location: location, length: 0))
    }

    /// Sets the selection the way a click would: in the page view holding it, made first responder.
    private func selectRange(_ range: NSRange) throws {
        let p = max(0, page(ofCharacter: range.location))
        let tv = engine.textViews[min(p, engine.textViews.count - 1)]
        controller.window?.makeFirstResponder(tv)
        // Downstream: a caret at a wrapped line's start shows there (not at the previous line's end).
        tv.setSelectedRange(range, affinity: .downstream, stillSelecting: false)
        pump(0.02)
    }

    private enum Key { case up, down, home, end }

    /// An arrow / Home / End key press delivered to the window's first responder (as AppKit does).
    private func key(_ k: Key, modifiers: NSEvent.ModifierFlags = []) throws {
        let fr = try XCTUnwrap(controller.window?.firstResponder as? NSTextView, "no text view has focus")
        let (char, code): (Int, UInt16)
        switch k {
        case .up: (char, code) = (NSUpArrowFunctionKey, 126)
        case .down: (char, code) = (NSDownArrowFunctionKey, 125)
        case .home: (char, code) = (NSUpArrowFunctionKey, 126)     // ⌘↑
        case .end: (char, code) = (NSDownArrowFunctionKey, 125)    // ⌘↓
        }
        let s = String(Character(Unicode.Scalar(UInt32(char))!))
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers.union([.numericPad, .function]),
                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                     characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!
        fr.keyDown(with: event)
        pump(0.02)
    }

    private func type(_ s: String) {
        guard let view = controller.window?.firstResponder as? NSTextView else { return XCTFail("no focus") }
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                     characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 0)!
        view.keyDown(with: event)
    }

    /// Sends an action through the responder chain from the first responder (as a menu item would).
    private func sendToFirstResponder(_ action: Selector, sender: Any? = nil) throws {
        let ok = NSApp.sendAction(action, to: nil, from: sender)
        if !ok {
            // The window may not be key in a test run: target the first responder directly.
            let fr = try XCTUnwrap(controller.window?.firstResponder)
            XCTAssertTrue(fr.tryToPerform(action, with: sender), "\(action) not handled")
        }
        pump(0.02)
    }

    private func undo() {
        document.undoManager?.undo()
        pump(0.02)
    }

    private func redo() {
        document.undoManager?.redo()
        pump(0.02)
    }

    // MARK: - Helpers: checks

    /// The insertion point (or the selection's end) is inside the scroll view's visible area.
    private func assertCaretVisible(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let lm = engine.layoutManager
        let loc = min(selection.location, max(0, storage.length - 1))
        let g = lm.glyphIndexForCharacter(at: loc)
        guard let c = lm.textContainer(forGlyphAt: g, effectiveRange: nil),
              let i = lm.textContainers.firstIndex(where: { $0 === c }) else { return XCTFail("no container", file: file, line: line) }
        let rect = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        let tv = engine.textViews[i]
        let inCanvas = tv.convert(rect, to: engine.canvas)
        let visible = controller.scrollView.documentVisibleRect
        XCTAssertTrue(visible.intersects(inCanvas),
                      "caret line \(inCanvas) (page \(i + 1)) is not visible in \(visible) \(context)", file: file, line: line)
    }

    /// The status bar shows "Page x of y" for the caret's page and the engine's count, and the
    /// word count (waits for the background count).
    private func assertStatusBar(_ context: String, expectedWords: Int? = nil,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        pump(0.8)   // scheduleRefresh (next turn) and scheduleStats (0.4 s + background)
        let items = textItems(in: controller.statusBar)
        let pageText = items.first { $0.contains(" of ") } ?? "<none>"
        let expected = "Page \(engine.currentPageIndex() + 1) of \(engine.pageCount)"
        XCTAssertEqual(pageText, expected, "status bar page \(context)", file: file, line: line)
        // currentPageIndex must agree with where the caret actually is.
        var caretPage = storage.length == 0 ? 0
            : selection.location >= storage.length ? page(ofCharacter: storage.length - 1) : page(ofCharacter: selection.location)
        // At the end after a paragraph break, the caret is on the empty last line.
        if selection.location >= storage.length, let extra = engine.layoutManager.extraLineFragmentTextContainer,
           let i = engine.layoutManager.textContainers.firstIndex(where: { $0 === extra }) {
            caretPage = i
        }
        XCTAssertEqual(engine.currentPageIndex(), caretPage, "engine.currentPageIndex \(context)", file: file, line: line)
        let words = expectedWords ?? wordCount(storage.string)
        let wordsText = items.first { $0.hasSuffix("words") || $0.hasSuffix("word") } ?? "<none>"
        let shown = Int(wordsText.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()) ?? -1
        XCTAssertEqual(shown, words, "status bar word count \(context) ('\(wordsText)')", file: file, line: line)
    }

    private func textItems(in view: NSView) -> [String] {
        var result: [String] = []
        for v in view.subviews {
            if let t = v as? StatusTextItem { result.append(t.text) }
            result += textItems(in: v)
        }
        return result
    }

    /// Every glyph sits in a page, and the number of pages matches the text's height.
    private func checkLayout(context: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let lm = engine.layoutManager
        let glyphs = lm.numberOfGlyphs
        XCTAssertEqual(lm.firstUnlaidCharacterIndex(), storage.length, "layout incomplete \(context)", file: file, line: line)
        var placed = 0
        for c in lm.textContainers {
            let r = lm.glyphRange(for: c)
            placed = max(placed, NSMaxRange(r))
        }
        XCTAssertEqual(engine.textViews.count, lm.textContainers.count, "views and containers differ \(context)", file: file, line: line)
        for (i, tv) in engine.textViews.enumerated() where i < lm.textContainers.count {
            XCTAssertTrue(tv.textContainer === lm.textContainers[i], "page \(i + 1) shows another page's text \(context)", file: file, line: line)
            XCTAssertEqual(tv.frame.minY, engine.textRect(forPage: i).minY, accuracy: 1, "page \(i + 1) misplaced \(context)", file: file, line: line)
        }
        XCTAssertEqual(placed, glyphs, "only \(placed) of \(glyphs) glyphs are on a page \(context)", file: file, line: line)
        // The last page holds text (no trailing empty pages) unless the text ends with a break.
        if let last = lm.textContainers.last, engine.textViews.count > 1,
           !(storage.string.last.map { $0.isNewline || $0 == "\u{000C}" } ?? true) {
            XCTAssertGreaterThan(lm.glyphRange(for: last).length, 0, "empty last page \(context)", file: file, line: line)
        }
    }

    /// Where two texts differ (lengths, first differing offset and the text around it).
    private func describeDifference(_ a: String, _ b: String) -> String {
        let x = a as NSString, y = b as NSString
        var i = 0
        while i < min(x.length, y.length), x.character(at: i) == y.character(at: i) { i += 1 }
        func around(_ s: NSString) -> String {
            let r = NSRange(location: max(0, i - 20), length: min(s.length, i + 20) - max(0, i - 20))
            return s.substring(with: r).debugDescription
        }
        return "lengths \(x.length) vs \(y.length), first difference at \(i): \(around(x)) vs \(around(y))"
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

    private func wordCount(_ s: String) -> Int {
        s.split(whereSeparator: { $0.isWhitespace || $0 == "\u{000C}" }).count
    }
}
