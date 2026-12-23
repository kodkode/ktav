import AppKit
import PDFKit
import XCTest
import KtavCore
@testable import Ktav

/// Page breaks, print coverage and PDF export of the page engine by itself (ported from Ktav 1.0;
/// see also PaginationEdgeCaseTests, which drives the editor window).
@MainActor
final class PaginationTests: XCTestCase {
    private func engine(_ text: String, interactive: Bool = false) -> PagedTextEngine {
        _ = NSApplication.shared
        let storage = NSTextStorage(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])
        return PagedTextEngine(textStorage: storage, geometry: PageGeometry(paper: .a4),
                               headerFooter: HeaderFooterSettings(), bodyFontFamily: "Arial",
                               bodyFontSize: 12, interactive: interactive)
    }

    func testBreaks() {
        for (text, expected) in [("", 1), ("Hello\n", 1), ("Hello\u{c}", 2), ("Hello\u{c}\n", 2),
                                 ("Hello\u{c}\nשלום", 2), ("א\u{c}\n\u{c}\nB", 3)] {
            let e = engine(text)
            defer { e.detach() }
            XCTAssertTrue(e.paginationComplete, text.debugDescription)
            assertCoverage(e)
            XCTAssertEqual(e.pageCount, expected, text.debugDescription)
        }
    }

    func testReflowAndSelection() throws {
        let text = String(repeating: "Hello שלום 📝\n", count: 500)
        let e = engine(text, interactive: true)
        defer { e.detach() }
        e.paginateFully()
        XCTAssertGreaterThan(e.pageCount, 5)
        let range = (text as NSString).range(of: "שלום 📝", options: .backwards)
        try XCTUnwrap(e.textViews.first).setSelectedRange(range)
        for mode in [EditorViewMode.draft, .page] {
            e.setMode(mode)
            e.paginateFully()
            XCTAssertEqual(e.textViews.first?.selectedRange(), range)
            XCTAssertEqual(e.textStorage.string, text)
        }
        e.textStorage.replaceCharacters(in: NSRange(location: 0, length: e.textStorage.length), with: "Short")
        e.paginateFully()
        XCTAssertEqual(e.pageCount, 1)
    }

    private func assertCoverage(_ e: PagedTextEngine, line: UInt = #line) {
        var end = 0
        for container in e.layoutManager.textContainers {
            let range = e.layoutManager.glyphRange(for: container)
            XCTAssertEqual(range.location, end, line: line)
            end = NSMaxRange(range)
        }
        XCTAssertEqual(end, e.layoutManager.numberOfGlyphs, line: line)
        XCTAssertEqual(e.layoutManager.firstUnlaidCharacterIndex(), e.textStorage.length, line: line)
    }

    func testLongPrintLayoutAndVisiblePages() {
        let text = (1...100).map { "Page \($0) שלום 📝" }.joined(separator: "\u{c}\n")
        let e = engine(text)
        defer { e.detach() }
        XCTAssertTrue(e.paginationComplete)
        XCTAssertEqual(e.pageCount, 100)
        assertCoverage(e)
        XCTAssertEqual(e.pageIndexes(in: e.pageRect(67)), 67..<68)
        XCTAssertEqual(e.pageIndexes(in: e.pageRect(50).union(e.pageRect(51))), 50..<52)
        XCTAssertTrue(e.pageIndexes(in: NSRect(x: 0, y: -500, width: 10, height: 10)).isEmpty)
        var pages = NSRange()
        XCTAssertTrue(e.canvas.knowsPageRange(&pages))
        XCTAssertEqual(pages, NSRange(location: 1, length: 100))
        XCTAssertEqual(e.canvas.rectForPage(100), e.pageRect(99))
    }

    func testInteractiveBreakAndRemoval() throws {
        // (Insert Page Break works only in a document's body in 2.0, so there is a document.)
        _ = NSApplication.shared
        let doc = KtavDocument()
        doc.makeWindowControllers()
        let wc = try XCTUnwrap(doc.windowControllers.first as? DocumentWindowController)
        defer { doc.updateChangeCount(.changeCleared); doc.close() }
        let e = wc.engine
        doc.textStorage.setAttributedString(NSAttributedString(string: "Englishשלום", attributes: TextDefaults.typingAttributes()))
        let tv = try XCTUnwrap(e.textViews.first)
        tv.setSelectedRange(NSRange(location: 7, length: 0))
        tv.insertPageBreak(nil)
        e.layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: e.textStorage.length))
        // The layout delegate defers trimming until the current layout pass ends.
        let trimmed = expectation(description: "Layout settled")
        DispatchQueue.main.async { trimmed.fulfill() }
        wait(for: [trimmed], timeout: 2)
        XCTAssertEqual(e.pageCount, 2)
        XCTAssertEqual(e.currentPageIndex(), 1)
        assertCoverage(e)
        // 1.0 deletes the break's two characters with one key press; 2.0, as in Word, first the
        // paragraph mark, then the break (see also testInsertAndDeletePageBreaks).
        tv.setSelectedRange(NSRange(location: 9, length: 0))
        tv.deleteBackward(nil)
        tv.deleteBackward(nil)
        XCTAssertEqual(e.textStorage.string, "Englishשלום")
        XCTAssertEqual(tv.selectedRange().location, 7)
        tv.insertPageBreak(nil)
        XCTAssertEqual(e.textStorage.string, "English\u{c}\nשלום")
        tv.setSelectedRange(NSRange(location: 7, length: 0))
        tv.deleteForward(nil)
        tv.deleteForward(nil)
        XCTAssertEqual(e.textStorage.string, "Englishשלום")
        e.paginateFully()
        XCTAssertEqual(e.pageCount, 1)
    }

    /// 1.0 compared the markers in the text; in 2.0 they are drawn, so the items' numbers count.
    func testListReturnAndBackspace() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        doc.makeWindowControllers()
        let wc = try XCTUnwrap(doc.windowControllers.first as? DocumentWindowController)
        defer { doc.updateChangeCount(.changeCleared); doc.close() }
        doc.textStorage.setAttributedString(NSAttributedString(string: "שלום\nWorld", attributes: TextDefaults.typingAttributes()))
        let tv = try XCTUnwrap(wc.engine.textViews.first)
        /// Each paragraph as "marker|text"; no marker outside lists.
        func rows() -> [String] {
            let model = DocModelBuilder.build(from: doc.textStorage, geometry: PageGeometry(paper: .a4),
                                              headerFooter: HeaderFooterSettings(), defaultFontFamily: "Arial", defaultFontSize: 12)
            let paragraphs = model.blocks.compactMap { if case .paragraph(let p) = $0 { return p }; return nil } as [DocParagraph]
            let markers = ListNumbering.markers(for: paragraphs.map { p in
                p.list.flatMap { ref in model.lists.first { $0.id == ref.listId }.map { .init(list: $0, level: ref.level) } }
            })
            return zip(markers, paragraphs).map { ($0 ?? "") + "|" + $1.plainText }
        }
        tv.setSelectedRange(NSRange(location: 0, length: doc.textStorage.length))
        tv.toggleList(.decimal)
        tv.setSelectedRange(NSRange(location: 4, length: 0))
        tv.insertNewline(nil)
        XCTAssertEqual(rows(), ["1.|שלום", "2.|", "3.|World"])
        tv.deleteBackward(nil)
        // (1.0 restarted at 1. In 2.0 a paragraph outside the list doesn't interrupt its numbering,
        // as in Word: see ListNumbering.markers.)
        XCTAssertEqual(rows(), ["1.|שלום", "|", "2.|World"])
    }

    /// The caret after a page break at the very end is on the new page.
    func testCaretPageAfterTrailingBreak() throws {
        for (text, page) in [("Hello\u{c}", 1), ("Hello\u{c}\n", 1), ("A\u{c}B\u{c}\u{c}", 3), ("Hello\n", 0), ("", 0)] {
            let e = engine(text, interactive: true)
            defer { e.detach() }
            e.paginateFully()
            try XCTUnwrap(e.textViews.first).setSelectedRange(NSRange(location: e.textStorage.length, length: 0))
            XCTAssertEqual(e.currentPageIndex(), page, text.debugDescription)
        }
    }

    func testPDFContainsLastPage() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        let text = "Start\u{c}\nשלום Middle\u{c}\nEnd"
        doc.textStorage.setAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14)]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        doc.writePDF(to: url)
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(pdf.pageCount, 3)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains("Start") == true)
        XCTAssertTrue(pdf.page(at: 1)?.string?.contains("Middle") == true)
        XCTAssertTrue(pdf.page(at: 2)?.string?.contains("End") == true)
    }

    func testAutomaticOverflowAndGeometryChange() {
        let text = String(repeating: "Hello שָׁלוֹם 📝 repeated paragraph\n", count: 900) + "Final"
        let e = engine(text)
        defer { e.detach() }
        XCTAssertTrue(e.paginationComplete)
        assertCoverage(e)
        let initial = e.pageCount
        XCTAssertGreaterThan(initial, 10)
        e.geometry = PageGeometry(paper: .a5)
        XCTAssertTrue(e.paginationComplete)
        XCTAssertGreaterThan(e.pageCount, initial)
        assertCoverage(e)
        e.geometry = PageGeometry(paper: .a4)
        XCTAssertEqual(e.pageCount, initial)
        assertCoverage(e)
    }

    func testUnplaceableLineDoesNotReportComplete() {
        let e = engine("Oversized\nFinal")
        defer { e.detach() }
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 3000
        e.textStorage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: 10))
        e.paginateFully()
        XCTAssertFalse(e.paginationComplete)
    }

    /// Printing reports the problem instead of leaving text out, and an existing PDF stays as it was.
    func testExportRefusesToDropText() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        let text = NSMutableAttributedString(string: "Oversized\nFinal", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 3000
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: 10))
        doc.textStorage.setAttributedString(text)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("before".utf8).write(to: url)
        XCTAssertThrowsError(try doc.exportPDF(to: url))
        XCTAssertThrowsError(try doc.printOperation(withSettings: [:]))
        XCTAssertEqual(try Data(contentsOf: url), Data("before".utf8))
    }

    /// What Ktav lays out in full must always print.
    func testUnusualButCompleteLayoutsPrint() {
        func paragraph(_ change: (NSMutableParagraphStyle) -> Void, size: CGFloat = 12) -> NSAttributedString {
            let ps = NSMutableParagraphStyle()
            change(ps)
            return NSAttributedString(string: "A paragraph with some words שלום\n", attributes: [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: ps])
        }
        let plain = paragraph { _ in }
        let cases: [(String, NSAttributedString)] = [
            ("space before", paragraph { $0.paragraphSpacingBefore = 1_000 }),
            ("space after", paragraph { $0.paragraphSpacing = 1_000 }),
            ("double spacing", paragraph { $0.lineHeightMultiple = 3 }),
            ("large font", paragraph({ _ in }, size: 300)),
            ("tight lines", paragraph { $0.maximumLineHeight = 4 }),
        ]
        for (name, special) in cases {
            for repeats in [1, 70] {
                let e = engine("", interactive: false)
                defer { e.detach() }
                let text = NSMutableAttributedString()
                for _ in 0..<repeats { text.append(plain) }
                text.append(special)
                for _ in 0..<repeats { text.append(plain) }
                e.textStorage.setAttributedString(text)
                e.paginateFully()
                XCTAssertTrue(e.paginationComplete, "\(name) ×\(repeats)")
            }
        }
    }

    /// A poster: one word whose line is taller than the page, but whose letters fit. Larger still,
    /// or in a table row that can't be split, text is really cut off.
    func testOnlyVisibleTextCounts() {
        func print(_ text: NSAttributedString) -> Bool {
            let e = engine("")
            defer { e.detach() }
            e.textStorage.setAttributedString(text)
            e.paginateFully()
            return e.paginationComplete
        }
        func word(_ size: CGFloat) -> NSAttributedString {
            let s = NSMutableAttributedString(string: "Before.\nBIG\nAfter.", attributes: [.font: NSFont.systemFont(ofSize: 12)])
            s.addAttribute(.font, value: NSFont.systemFont(ofSize: size), range: NSRange(location: 8, length: 3))
            return s
        }
        XCTAssertTrue(print(word(640)))
        XCTAssertFalse(print(word(1_000)))

        let table = NSTextTable()
        table.numberOfColumns = 2
        func cell(_ row: Int, _ column: Int, span: Int, _ text: String) -> NSAttributedString {
            let ps = NSMutableParagraphStyle()
            ps.textBlocks = [NSTextTableBlock(table: table, startingRow: row, rowSpan: span, startingColumn: column, columnSpan: 1)]
            return NSAttributedString(string: text + "\n", attributes: [.font: NSFont.systemFont(ofSize: 12), .paragraphStyle: ps])
        }
        // A table line taller than the page: cut (and reported), but not made to disappear.
        let giant = NSMutableAttributedString(string: "Before\n", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        giant.append(cell(0, 0, span: 1, "BIG"))
        giant.addAttribute(.font, value: NSFont.systemFont(ofSize: 1_000), range: NSRange(location: 7, length: 3))
        let e = engine("")
        defer { e.detach() }
        e.textStorage.setAttributedString(giant)
        e.paginateFully()
        XCTAssertFalse(e.paginationComplete)
        XCTAssertFalse(e.layoutManager.notShownAttribute(forGlyphAt: 7), "the first giant letter is hidden")

        for (words, complete) in [(100, true), (3_000, false)] {
            let text = NSMutableAttributedString(string: "Before\n", attributes: [.font: NSFont.systemFont(ofSize: 12)])
            text.append(cell(0, 0, span: 2, String(repeating: "word ", count: words)))
            text.append(cell(0, 1, span: 1, "b"))
            text.append(cell(1, 1, span: 1, "c"))
            text.append(NSAttributedString(string: "After\n", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
            XCTAssertEqual(print(text), complete, "\(words) words in a cell over two rows")
        }
    }

    /// Printing right after opening, with no window to have laid the text out: rows and pictures
    /// taller than the page are fitted by the print copy itself, and nothing is refused or lost.
    func testPrintingWithoutAWindowFitsTallContent() throws {
        _ = NSApplication.shared
        let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]
        let table = NSTextTable()
        table.numberOfColumns = 1
        let ps = NSMutableParagraphStyle()
        ps.textBlocks = [NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)]
        let row = NSMutableAttributedString(string: "Before\n", attributes: plain)
        row.append(NSAttributedString(string: String(repeating: "word ", count: 3_000) + "LASTWORD\n",
                                      attributes: [.font: NSFont.systemFont(ofSize: 12), .paragraphStyle: ps]))
        row.append(NSAttributedString(string: "After\n", attributes: plain))

        let picture = NSTextAttachment()
        picture.attachmentCell = NSTextAttachmentCell(imageCell: NSImage(size: NSSize(width: 100, height: 3_000), flipped: false) {
            NSColor.red.setFill(); $0.fill(); return true
        })
        let tall = NSMutableAttributedString(string: "Before\n", attributes: plain)
        tall.append(NSAttributedString(attachment: picture))
        tall.append(NSAttributedString(string: "\nLASTWORD\nAfter\n", attributes: plain))

        for (name, text) in [("row", row), ("picture", tall)] {
            let doc = KtavDocument()
            doc.textStorage.setAttributedString(text)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertNoThrow(try doc.exportPDF(to: url), name)
            guard let pdf = PDFDocument(url: url) else { XCTFail("\(name): no PDF"); continue }
            XCTAssertTrue(pdf.string?.contains("LASTWORD") == true, name)
            XCTAssertTrue(pdf.string?.contains("After") == true, name)
        }
    }

    /// Table rows at a page's bottom move to the next page whole. TextKit alone accepts a row whose
    /// last line only starts on the page, and that line was cut off.
    func testTableRowsAreNotCutAtThePageBottom() {
        func print(rows: Int, lines: Int, before: Int, padding: CGFloat, lastSize: CGFloat) -> PagedTextEngine {
            let table = NSTextTable()
            table.numberOfColumns = 1
            let text = NSMutableAttributedString(string: String(repeating: "Before\n", count: before), attributes: [.font: NSFont.systemFont(ofSize: 12)])
            for r in 0..<rows {
                let block = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: 0, columnSpan: 1)
                block.setWidth(padding, type: .absoluteValueType, for: .padding)
                let ps = NSMutableParagraphStyle()
                ps.textBlocks = [block]
                for _ in 0..<lines {
                    text.append(NSAttributedString(string: "gypsy ", attributes: [.font: NSFont.systemFont(ofSize: 12), .paragraphStyle: ps]))
                    text.append(NSAttributedString(string: "שלום\n", attributes: [.font: NSFont.systemFont(ofSize: lastSize), .paragraphStyle: ps]))
                }
            }
            text.append(NSAttributedString(string: "After\n", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
            let e = engine("")
            e.textStorage.setAttributedString(text)
            e.rebuild()
            e.paginateFully()
            return e
        }
        for (rows, lines) in [(60, 1), (30, 2), (6, 10), (3, 46), (3, 100)] {
            for padding in [CGFloat(0), 5] {
                for lastSize in [CGFloat(12), 20] {   // 20: taller than the line's first font says
                    for before in 0..<6 {
                        let e = print(rows: rows, lines: lines, before: before, padding: padding, lastSize: lastSize)
                        defer { e.detach() }
                        let name = "\(rows)×\(lines) lines, \(before) before, padding \(padding), \(lastSize) pt"
                        XCTAssertTrue(e.paginationComplete, name)
                        var cut = 0
                        for c in e.layoutManager.textContainers {
                            e.layoutManager.enumerateLineFragments(forGlyphRange: e.layoutManager.glyphRange(for: c)) { rect, _, _, _, _ in
                                if rect.height < 10 || rect.maxY > c.size.height + 0.5 { cut += 1 }
                            }
                        }
                        XCTAssertEqual(cut, 0, name)
                    }
                }
            }
        }
    }

    /// A window closed while pagination work is still scheduled: the shared text isn't touched.
    func testDetachCancelsScheduledWork() {
        final class Delegate: PagedTextEngineDelegate {
            var calls = 0
            func engineDidChangePageCount(_ engine: PagedTextEngine) { calls += 1 }
            func engineSelectionDidChange(_ engine: PagedTextEngine) { calls += 1 }
            func engineTextDidChange(_ engine: PagedTextEngine) { calls += 1 }
        }
        let delegate = Delegate()
        let e = engine(String(repeating: "Hello שלום\n", count: 400), interactive: true)
        e.delegate = delegate
        e.layoutManager.showsInvisibleCharacters.toggle()
        e.textStorage.replaceCharacters(in: NSRange(location: 5, length: 3_000), with: "x")
        e.layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: e.textStorage.length))
        e.detach()
        e.detach()
        let calls = delegate.calls
        let pages = e.textViews.count
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(delegate.calls, calls)
        XCTAssertEqual(e.textViews.count, pages)
        XCTAssertTrue(e.textStorage.layoutManagers.isEmpty)
    }
}
