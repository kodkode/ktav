import AppKit
import PDFKit
import XCTest
import KtavCore
@testable import Ktav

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
            XCTAssertTrue(e.paginationComplete)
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

    private func assertCoverage(_ e: PagedTextEngine) {
        var end = 0
        for container in e.layoutManager.textContainers {
            let range = e.layoutManager.glyphRange(for: container)
            XCTAssertEqual(range.location, end)
            end = NSMaxRange(range)
        }
        XCTAssertEqual(end, e.layoutManager.numberOfGlyphs)
        XCTAssertEqual(e.layoutManager.firstUnlaidCharacterIndex(), e.textStorage.length)
    }

    func testLongPrintLayoutAndVisiblePages() {
        let text = (1...100).map { "Page \($0) שלום 📝" }.joined(separator: "\u{c}\n")
        let e = engine(text)
        defer { e.detach() }
        XCTAssertTrue(e.paginationComplete)
        XCTAssertEqual(e.pageCount, 100)
        assertCoverage(e)
        XCTAssertEqual(e.pagesIntersecting(e.pageRect(67)), 67..<68)
        XCTAssertEqual(e.pagesIntersecting(e.pageRect(50).union(e.pageRect(51))), 50..<52)
        XCTAssertTrue(e.pagesIntersecting(NSRect(x: 0, y: -500, width: 10, height: 10)).isEmpty)
        var pages = NSRange()
        XCTAssertTrue(e.canvas.knowsPageRange(&pages))
        XCTAssertEqual(pages, NSRange(location: 1, length: 100))
        XCTAssertEqual(e.canvas.rectForPage(100), e.pageRect(99))
    }

    func testInteractiveBreakAndRemoval() throws {
        let e = engine("Englishשלום", interactive: true)
        defer { e.detach() }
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
        tv.setSelectedRange(NSRange(location: 9, length: 0))
        tv.deleteBackward(nil)
        XCTAssertEqual(e.textStorage.string, "Englishשלום")
        XCTAssertEqual(tv.selectedRange().location, 7)
        tv.insertPageBreak(nil)
        tv.setSelectedRange(NSRange(location: 7, length: 0))
        tv.deleteForward(nil)
        XCTAssertEqual(e.textStorage.string, "Englishשלום")
        e.paginateFully()
        XCTAssertEqual(e.pageCount, 1)
    }

    func testListReturnAndBackspace() throws {
        let e = engine("שלום\nWorld", interactive: true)
        defer { e.detach() }
        let tv = try XCTUnwrap(e.textViews.first)
        tv.setSelectedRange(NSRange(location: 0, length: e.textStorage.length))
        tv.toggleList(.decimal)
        tv.setSelectedRange(NSRange(location: 8, length: 0))
        tv.insertNewline(nil)
        XCTAssertEqual(e.textStorage.string, "\t1.\tשלום\n\t2.\t\n\t3.\tWorld")
        tv.deleteBackward(nil)
        XCTAssertEqual(e.textStorage.string, "\t1.\tשלום\n\n\t1.\tWorld")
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
}
