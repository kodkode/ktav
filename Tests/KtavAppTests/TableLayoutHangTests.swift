import AppKit
import XCTest
import KtavCore
@testable import Ktav

/// Table rows that can never fit on a page because of the space before their paragraphs (Word
/// allows up to 1584 pt; a damaged file can ask for far more). TextKit's typesetter never
/// returned from laying out the second such row, which froze the window as soon as the document
/// opened.
@MainActor
final class TableLayoutHangTests: XCTestCase {

    private var document: KtavDocument!
    private var controller: DocumentWindowController!
    private var engine: PagedTextEngine { controller.engine }
    private var storage: NSTextStorage { document.textStorage }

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

    private func pump(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// A frozen main thread can't fail a test: stop the test process instead of hanging the suite.
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }

    private func withWatchdog(_ seconds: TimeInterval, _ what: String, _ body: () throws -> Void) rethrows {
        let done = Flag()
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            if !done.isSet { fatalError("layout froze: \(what)") }
        }
        defer { done.set() }
        try body()
    }

    /// Sets the space before/after every paragraph of the document, as an edit in the editor.
    private func setSpacing(before: CGFloat? = nil, after: CGFloat? = nil, in view: EditorTextView) {
        let full = NSRange(location: 0, length: storage.length)
        XCTAssertTrue(view.shouldChangeText(in: full, replacementString: nil))
        storage.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, range, _ in
            let ps = ((value as? NSParagraphStyle) ?? .default).mutableCopy() as! NSMutableParagraphStyle
            if let before { ps.paragraphSpacingBefore = before }
            if let after { ps.paragraphSpacing = after }
            storage.addAttribute(.paragraphStyle, value: ps.copy(), range: range)
        }
        view.didChangeText()
    }

    private func assertEverythingIsLaidOut(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let lm = engine.layoutManager
        engine.paginateFully()
        pump(0.3)
        XCTAssertGreaterThanOrEqual(lm.firstUnlaidCharacterIndex(), storage.length, "\(context): text left unlaid", file: file, line: line)
        if storage.length > 0 {
            let glyph = lm.glyphIndexForCharacter(at: storage.length - 1)
            XCTAssertNotNil(lm.textContainer(forGlyphAt: glyph, effectiveRange: nil),
                            "\(context): the end of the text is on no page", file: file, line: line)
        }
        XCTAssertLessThan(engine.pageCount, 60, "\(context): runaway page count", file: file, line: line)
    }

    private func makeTable(rows: Int, columns: Int) throws -> EditorTextView {
        let tv = try XCTUnwrap(engine.textViews.first)
        controller.window?.makeFirstResponder(tv)
        tv.insertText("Before the table.\n", replacementRange: tv.selectedRange())
        tv.insertTable(rows: rows, columns: columns)
        pump(0.2)
        // Text in every cell (the paragraphs that carry table blocks).
        var cells: [NSRange] = []
        let ns = storage.string as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, sub, _, _ in
            guard sub.location < self.storage.length || sub.length == 0, sub.location < self.storage.length else { return }
            let ps = self.storage.attribute(.paragraphStyle, at: sub.location, effectiveRange: nil) as? NSParagraphStyle
            if ps?.textBlocks.contains(where: { $0 is NSTextTableBlock }) == true { cells.append(sub) }
        }
        XCTAssertEqual(cells.count, rows * columns)
        for (i, cell) in cells.enumerated().reversed() {
            tv.insertText("cell \(i)", replacementRange: NSRange(location: cell.location, length: 0))
        }
        pump(0.2)
        return tv
    }

    /// The original freeze: two rows in a row whose paragraphs have more space before them than a
    /// page is tall.
    func testRowsWithSpaceBeforeTallerThanAPage() throws {
        let tv = try makeTable(rows: 3, columns: 3)
        withWatchdog(30, "900 pt before every cell paragraph") {
            setSpacing(before: 900, in: tv)
            pump(0.5)
            assertEverythingIsLaidOut("900 pt space before")
        }
        // The paragraphs keep the spacing they were given (it is what gets saved).
        let ps = storage.attribute(.paragraphStyle, at: storage.length - 2, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(ps?.paragraphSpacingBefore, 900)
    }

    func testRowsWithSpaceBeforeFarBeyondWordsLimit() throws {
        let tv = try makeTable(rows: 2, columns: 2)
        withWatchdog(30, "100000 pt before every cell paragraph") {
            setSpacing(before: 100_000, in: tv)
            pump(0.5)
            assertEverythingIsLaidOut("100000 pt space before")
        }
    }

    func testRowsWithSpaceAfterTallerThanAPage() throws {
        let tv = try makeTable(rows: 3, columns: 2)
        withWatchdog(30, "900 pt after every cell paragraph") {
            setSpacing(after: 900, in: tv)
            pump(0.5)
            assertEverythingIsLaidOut("900 pt space after")
        }
    }

    /// Opening a file whose default paragraph spacing is absurd (found by fuzzing the example
    /// document): the whole document, table included, gets it.
    func testOpeningDocumentWithAbsurdDefaultSpacing() throws {
        var first = DocParagraph()
        first.runs = [DocRun("Before")]
        first.spaceBefore = 100_000
        var cells: [DocTableCell] = []
        for row in 0..<3 {
            for column in 0..<2 {
                var p = DocParagraph()
                p.runs = [DocRun("r\(row)c\(column)")]
                p.spaceBefore = 100_000
                var cell = DocTableCell(row: row, column: column)
                cell.paragraphs = [p]
                cells.append(cell)
            }
        }
        var table = DocTable(numberOfColumns: 2, cells: cells)
        table.columnWidths = [200, 200]
        var model = DocModel()
        model.blocks = [.paragraph(first), .table(table), .paragraph(first)]
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ktav-hang-\(UUID().uuidString).docx")
        try DocxWriter().write(model).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try withWatchdog(40, "opening a document with 100000 pt space before every paragraph") {
            let opened = try KtavDocument(contentsOf: url, ofType: "org.openxmlformats.wordprocessingml.document")
            opened.makeWindowControllers()
            opened.showWindows()
            pump(0.5)
            let wc = try XCTUnwrap(opened.windowControllers.first as? DocumentWindowController)
            wc.engine.paginateFully()
            pump(0.3)
            XCTAssertGreaterThanOrEqual(wc.engine.layoutManager.firstUnlaidCharacterIndex(), opened.textStorage.length)
            XCTAssertTrue(opened.textStorage.string.contains("r2c1"))
            opened.updateChangeCount(.changeCleared)
            wc.window?.orderOut(nil)
            opened.close()
        }
    }
}
