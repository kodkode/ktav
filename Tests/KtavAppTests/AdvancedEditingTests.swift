import AppKit
import KtavCore
import XCTest
@testable import Ktav

/// Column widths, saved character styles, Position Image, repeated pictures, and the list, link and
/// table behaviour Ktav 1.0's tests asserted, on a real document.
@MainActor
final class AdvancedEditingTests: XCTestCase {

    private var document: KtavDocument!
    private var controller: DocumentWindowController!
    private var opened: [KtavDocument] = []
    private var defaultsSuite = ""

    private var editor: EditorTextView { controller.engine.textViews[0] }
    private var storage: NSTextStorage { document.textStorage }
    private var undoManager: UndoManager { document.undoManager! }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        defaultsSuite = "app.ktav.tests.\(UUID().uuidString)"
        EditorTextView.characterStyleDefaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuite))
        use(KtavDocument())
        controller.window?.orderFront(nil)
        controller.window?.makeFirstResponder(editor)
        pump(0.1)
    }

    override func tearDown() async throws {
        EditorTextView.characterStyleDefaults.removePersistentDomain(forName: defaultsSuite)
        EditorTextView.characterStyleDefaults = .standard
        for d in opened {
            d.updateChangeCount(.changeCleared)
            for wc in d.windowControllers { wc.window?.orderOut(nil) }
            d.close()
        }
        opened = []
        document = nil
        controller = nil
        pump(0.05)
    }

    // MARK: - Lists (attributes in 2.0, no marker text)

    func testNestedListsAndRestart() throws {
        for kind in [ListKind.decimal, .hebrew] {
            let text = "Root\nשלום\nNext\nEnd"
            setText(text)
            editor.setSelectedRange(NSRange(location: 0, length: text.utf16.count))
            editor.toggleList(kind)
            let flat = markers()
            XCTAssertEqual(flat, kind == .decimal ? ["1.", "2.", "3.", "4."] : ["א.", "ב.", "ג.", "ד."])
            let s = storage.mutableString
            let start = s.range(of: "שלום").location
            editor.setSelectedRange(NSRange(location: start, length: NSMaxRange(s.range(of: "Next")) - start))
            editor.increaseIndent(nil)
            let nested = listState(storage)
            XCTAssertEqual(nested.levels, [0, 1, 1, 0])
            // The nested items start again; the parent goes on.
            XCTAssertEqual(markers(), [flat[0]] + (kind == .decimal ? ["a.", "b."] : ["1.", "2."]) + [flat[1]])
            XCTAssertEqual(nested.markers, markers())
            let restored = listState(try saveAndReopen().textStorage)
            XCTAssertEqual(restored.levels, nested.levels)
            XCTAssertEqual(restored.markers, nested.markers)
            editor.decreaseIndent(nil)
            XCTAssertEqual(listState(storage).levels, [0, 0, 0, 0])
            XCTAssertEqual(markers(), flat)
        }
    }

    func testUndoAndRedoNestedListAsOneEdit() throws {
        setText("One\nTwo\nThree")
        editor.setSelectedRange(NSRange(location: 0, length: storage.length))
        editor.toggleList(.decimal)
        editor.setSelectedRange(storage.mutableString.range(of: "Two"))
        let before = NSAttributedString(attributedString: storage)
        resetUndo()
        asOneEdit { editor.increaseIndent(nil) }
        let after = NSAttributedString(attributedString: storage)
        XCTAssertEqual(listState(after).levels, [0, 1, 0])
        XCTAssertEqual(markers(), ["1.", "a.", "2."])
        undoManager.undo()
        XCTAssertEqual(storage.string, before.string)
        XCTAssertEqual(model(storage), model(before))
        undoManager.redo()
        XCTAssertEqual(model(storage), model(after))
        XCTAssertEqual(markers(), ["1.", "a.", "2."])
    }

    func testNestedReturnResumesParentNumbering() {
        setText("One\nTwo\nThree")
        editor.setSelectedRange(NSRange(location: 0, length: storage.length))
        editor.toggleList(.decimal)
        editor.setSelectedRange(storage.mutableString.range(of: "Two"))
        editor.increaseIndent(nil)
        editor.setSelectedRange(NSRange(location: NSMaxRange(storage.mutableString.range(of: "Two")), length: 0))
        editor.insertNewline(nil)
        XCTAssertEqual(storage.string, "One\nTwo\n\nThree")
        XCTAssertEqual(listState(storage).levels, [0, 1, 1, 0])
        XCTAssertEqual(markers(), ["1.", "a.", "b.", "2."])
    }

    // MARK: - Links

    func testLinkPreservationWithoutLists() throws {
        let string = "📝 שלום Apple and Apple"
        setText(string)
        let url = try XCTUnwrap(URL(string: "https://example.com/page?a=1&b=2"))
        let range = (string as NSString).range(of: "Apple", options: .backwards)
        storage.addAttribute(.link, value: url, range: range)
        let result = try saveAndReopen().textStorage
        XCTAssertEqual(result.attribute(.link, at: range.location, effectiveRange: nil) as? URL, url)
        XCTAssertNil(result.attribute(.link, at: (string as NSString).range(of: "Apple").location, effectiveRange: nil))
        XCTAssertEqual(paragraphs(model(result)).map { $0.runs.compactMap(\.link).first }, [url.absoluteString])
    }

    func testMailLinkSurvivesTheFile() throws {
        var run = DocRun("Example")
        run.link = "mailto:example@example.com"
        var doc = DocModel()
        doc.blocks = [.paragraph(DocParagraph(runs: [run]))]
        let read = try DocxReader().read(zip: try XCTUnwrap(ZipReader(data: DocxWriter().write(doc))))
        XCTAssertEqual(paragraphs(read).first?.runs.first?.link, run.link)
    }

    // MARK: - Paragraph formatting

    func testParagraphFormattingAndExport() throws {
        setText("שלום\nEnglish")
        editor.setSelectedRange(NSRange(location: 0, length: storage.length))
        let old = ParagraphSettings(style: editor.currentParagraphStyle, rightToLeft: true, contextualSpacing: false, containerWidth: 0)
        var new = old
        new.spaceBefore = 6
        new.spaceAfter = 12
        new.lineRule = .onePointFive
        new.lineAt = 1.5
        // 2.0 measures "Before text" to the hanging lines, 1.0 to the first line.
        new.startIndent = 18
        new.special = .hanging
        new.specialBy = 18
        editor.applyParagraphSettings(from: old, to: new)
        let xml = try documentXML()
        XCTAssertEqual(xml.components(separatedBy: "w:hanging=\"360\"").count, 3)
        XCTAssertEqual(xml.components(separatedBy: "w:before=\"120\" w:after=\"240\" w:line=\"360\"").count, 3)
    }

    // MARK: - Tables: rows, columns and Tab

    func testDeleteTableAxesAndUndo() throws {
        insertTable(rows: 2, columns: 2)
        for word in ["א", "B", "C", "D"] {
            editor.insertText(word, replacementRange: editor.selectedRange())
            if word != "D" { editor.insertTab(nil) }
        }
        resetUndo()
        let full = storage.string
        XCTAssertEqual(full, "א\nB\nC\nD\n\n")
        asOneEdit { editor.deleteTableColumns(nil) }
        XCTAssertEqual(storage.string, "א\nC\n\n")
        XCTAssertEqual(editor.currentTableCellBlock?.value(for: .width), 100)
        undoManager.undo()
        XCTAssertEqual(storage.string, full)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.deleteTableRows(nil)
        XCTAssertEqual(storage.string, "C\nD\n\n")
        XCTAssertEqual(editor.currentTableCellBlock?.startingRow, 0)
        // 1.0 refused to delete the only row; 2.0 deletes the table, as Word does.
        editor.deleteTableRows(nil)
        XCTAssertEqual(storage.string, "\n")
        XCTAssertNil(editor.currentTableCellBlock)
    }

    func testCellTraversalAndUndoLastTab() throws {
        insertTable(rows: 2, columns: 2)
        editor.insertText("שלום", replacementRange: editor.selectedRange())
        let before = storage.string
        editor.insertTab(nil)
        XCTAssertEqual(editor.currentTableCellBlock?.startingColumn, 1)
        editor.insertBacktab(nil)
        XCTAssertEqual(editor.selectedRange().location, 0)
        editor.insertBacktab(nil)
        XCTAssertEqual(editor.selectedRange().location, 0)
        for _ in 0..<3 { editor.insertTab(nil) }
        XCTAssertEqual(editor.currentTableCellBlock?.startingRow, 1)
        XCTAssertEqual(editor.currentTableCellBlock?.startingColumn, 1)
        XCTAssertEqual(storage.string, before)
        resetUndo()
        asOneEdit { editor.insertTab(nil) }
        XCTAssertEqual(editor.currentTableCellBlock?.startingRow, 2)
        XCTAssertEqual(editor.currentTableCellBlock?.startingColumn, 0)
        undoManager.undo()
        XCTAssertEqual(storage.string, before)
    }

    // MARK: - Tables: column widths

    func testTableStructureAndResizeUndo() throws {
        insertTable(rows: 2, columns: 2)
        editor.insertText("שלום", replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        resetUndo()
        asOneEdit { editor.widenTableColumn(nil) }
        XCTAssertEqual(editor.currentTableCellBlock?.value(for: .width), 55)
        XCTAssertEqual(columnWidths(), [55, 45])
        undoManager.undo()
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.currentTableCellBlock?.value(for: .width), 50)
        undoManager.redo()
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.currentTableCellBlock?.value(for: .width), 55)
        editor.distributeTableColumns(nil)
        XCTAssertEqual(editor.currentTableCellBlock?.value(for: .width), 50)
        editor.insertTableRowBelow(nil)
        XCTAssertEqual(editor.currentTableCellBlock?.startingRow, 1)
        editor.insertTableColumnRight(nil)
        XCTAssertEqual(editor.currentTableCellBlock?.startingColumn, 1)
        let table = try XCTUnwrap(tables(model(storage)).first)
        XCTAssertEqual(table.numberOfColumns, 3)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(table.cells.count, 9)
        XCTAssertEqual(table.cells.first?.paragraphs.first?.plainText, "שלום")
    }

    func testNarrowColumnStopsAtTheMinimumAndTakesTheLastColumnsNeighbour() {
        insertTable(rows: 1, columns: 2)
        editor.setSelectedRange(NSRange(location: 1, length: 0))   // the last column: its neighbour is the first
        editor.narrowTableColumn(nil)
        XCTAssertEqual(columnWidths(), [55, 45])
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 0))
        for _ in 0..<20 { editor.narrowTableColumn(nil) }
        XCTAssertEqual(columnWidths(), [95, 5])
        for _ in 0..<40 { editor.widenTableColumn(nil) }
        XCTAssertEqual(columnWidths(), [5, 95])
    }

    func testTypingAfterWideningStaysInTheCell() throws {
        insertTable(rows: 2, columns: 2)
        editor.widenTableColumn(nil)
        editor.insertText("Hi", replacementRange: editor.selectedRange())
        let table = try XCTUnwrap(tables(model(storage)).first)
        XCTAssertEqual(tables(model(storage)).count, 1)
        XCTAssertEqual(table.cells.count, 4)
        XCTAssertEqual(table.cells.first?.paragraphs.map(\.plainText), ["Hi"])
    }

    func testRightToLeftTableTakesFromTheNextColumnInReadingOrder() throws {
        setText("שלום")
        editor.setSelectedRange(NSRange(location: 0, length: storage.length))
        editor.setParagraphDirection(.rightToLeft)
        editor.setSelectedRange(NSRange(location: storage.length, length: 0))
        editor.insertTable(rows: 2, columns: 3)
        let cell = try XCTUnwrap(editor.currentTableCellBlock)
        XCTAssertTrue(EditorTextView.isRightToLeft(cell.table))
        XCTAssertEqual(cell.startingColumn, 2, "the first column is on the right")
        editor.widenTableColumn(nil)
        let widths = columnWidths()
        XCTAssertEqual(widths[2], 100 / 3 + 5, accuracy: 0.01)
        XCTAssertEqual(widths[1], 100 / 3 - 5, accuracy: 0.01)
        XCTAssertEqual(widths[0], 100 / 3, accuracy: 0.01)
        // Logical order in the file: the first column is the wide one.
        let saved = try XCTUnwrap(tables(try readBack()).first)
        XCTAssertTrue(saved.isRTL)
        XCTAssertGreaterThan(saved.columnWidths[0], saved.columnWidths[2] + 10)
        XCTAssertGreaterThan(saved.columnWidths[2], saved.columnWidths[1] + 10)
    }

    /// A Word table: fixed widths in points, a merged cell and more width than the page has.
    func testImportedTableWidthsRoundTrip() throws {
        for tooWide in [false, true] {
            let grid: [Double] = tooWide ? [300, 200, 300] : [100, 140, 120]
            var cells = (0..<3).map { DocTableCell(row: 0, column: $0, paragraphs: [DocParagraph(runs: [DocRun("c\($0)")])]) }
            cells.append(DocTableCell(row: 1, column: 0, columnSpan: 2, paragraphs: [DocParagraph(runs: [DocRun("merged")])]))
            cells.append(DocTableCell(row: 1, column: 2, paragraphs: [DocParagraph(runs: [DocRun("last")])]))
            var t = DocTable(numberOfColumns: 3, cells: cells)
            t.columnWidths = grid
            t.cantSplitRows = [1]
            var m = DocModel()
            m.blocks = [.table(t), .paragraph(DocParagraph(runs: [DocRun("after")]))]
            use(try open(DocxWriter().write(m)))
            let first = storage.mutableString.range(of: "c0").location
            editor.setSelectedRange(NSRange(location: first, length: 0))
            let shown = try XCTUnwrap(tables(model(storage)).first).columnWidths
            XCTAssertEqual(shown.count, 3)
            if tooWide { XCTAssertEqual(shown[0], 300, accuracy: 0.1, "unchanged columns keep the file's widths") }

            editor.widenTableColumn(nil)
            let saved = try XCTUnwrap(tables(try readBack()).first)
            let total = saved.columnWidths.reduce(0, +)
            let expectedTotal = tooWide ? document.geometry.contentWidth : 360
            XCTAssertEqual(total, expectedTotal, accuracy: 1.5)
            let scale = expectedTotal / grid.reduce(0, +)
            XCTAssertEqual(saved.columnWidths[0], grid[0] * scale + expectedTotal * 0.05, accuracy: 1)
            XCTAssertEqual(saved.columnWidths[1], grid[1] * scale - expectedTotal * 0.05, accuracy: 1)
            XCTAssertEqual(saved.columnWidths[2], grid[2] * scale, accuracy: 1)
            XCTAssertEqual(saved.cantSplitRows, [1])
            XCTAssertEqual(saved.cells.map(\.columnSpan), [1, 1, 1, 2, 1])

            // The merged cell is as wide as the columns it covers, padding and borders included.
            let info = try XCTUnwrap(editor.tableInfo(at: first))
            func outer(_ b: NSTextTableBlock) -> Double {
                Double(b.value(for: .width) + b.width(for: .padding, edge: .minX) + b.width(for: .padding, edge: .maxX))
                    + TableBorders.horizontalBorderAllowance(b)
            }
            XCTAssertEqual(outer(info.cells[3].block), outer(info.cells[0].block) + outer(info.cells[1].block), accuracy: 0.1)

            // The merged cell's two columns grow together.
            editor.setSelectedRange(NSRange(location: storage.mutableString.range(of: "merged").location, length: 0))
            editor.narrowTableColumn(nil)
            let narrowed = try XCTUnwrap(tables(try readBack()).first).columnWidths
            XCTAssertEqual(narrowed[2], saved.columnWidths[2] + expectedTotal * 0.05, accuracy: 1)
            XCTAssertEqual(narrowed.reduce(0, +), total, accuracy: 1)

            editor.distributeTableColumns(nil)
            for w in try XCTUnwrap(tables(try readBack()).first).columnWidths { XCTAssertEqual(w, total / 3, accuracy: 1) }
        }
    }

    func testMergedTableRemainsIntact() {
        let table = NSTextTable()
        table.numberOfColumns = 2
        let block = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 2)
        let style = NSMutableParagraphStyle()
        style.textBlocks = [block]
        let original = NSAttributedString(string: "Merged\n", attributes: [.paragraphStyle: style])
        storage.setAttributedString(original)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.widenTableColumn(nil)
        editor.narrowTableColumn(nil)
        XCTAssertEqual(storage.string, original.string)
        XCTAssertTrue(editor.currentTableCellBlock === block, "no neighbour to take the width from")
        editor.distributeTableColumns(nil)
        XCTAssertEqual(storage.string, original.string)
        XCTAssertEqual(editor.currentTableCellBlock?.columnSpan, 2)
    }

    /// A row taller than a page is shown in parts; they must stay one row in the file.
    func testWideningATableWithARowTallerThanAPage() throws {
        insertTable(rows: 1, columns: 2)
        let lines = (1...90).map { "Line \($0)" }.joined(separator: "\n")
        editor.insertText(lines, replacementRange: editor.selectedRange())
        waitUntil { (self.editor.tableInfo(at: 0)?.rowCount ?? 0) > 1 }
        XCTAssertGreaterThan(try XCTUnwrap(editor.tableInfo(at: 0)).rowCount, 1, "the row wasn't split")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.widenTableColumn(nil)
        pump(0.3)
        let saved = try XCTUnwrap(tables(try readBack()).first)
        XCTAssertEqual(saved.numberOfRows, 1)
        XCTAssertEqual(saved.cells.count, 2)
        XCTAssertEqual(saved.cells.first?.paragraphs.map(\.plainText).joined(separator: "\n"), lines)
        XCTAssertGreaterThan(saved.columnWidths[0], saved.columnWidths[1] + 20)

        // Showing or hiding the borders keeps it one row too.
        editor.toggleTableBorders(nil)
        pump(0.3)
        let toggled = try XCTUnwrap(tables(try readBack()).first)
        XCTAssertEqual(toggled.numberOfRows, 1)
        XCTAssertEqual(toggled.cells.first?.paragraphs.map(\.plainText).joined(separator: "\n"), lines)
    }

    func testColumnWidthValidation() {
        setText("Text")
        let commands = [#selector(EditorTextView.widenTableColumn(_:)), #selector(EditorTextView.narrowTableColumn(_:)),
                        #selector(EditorTextView.distributeTableColumns(_:))]
        func enabled() -> [Bool] { commands.map { editor.validateMenuItem(NSMenuItem(title: "", action: $0, keyEquivalent: "")) } }
        XCTAssertEqual(enabled(), [false, false, false])
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        editor.insertTable(rows: 1, columns: 2)
        XCTAssertEqual(enabled(), [true, true, true])
        XCTAssertTrue(controller.validateRibbonAction(Selector(("widenTableColumn:")), tag: 0, represented: nil).0)
        editor.deleteTableColumns(nil)
        XCTAssertEqual(enabled(), [false, false, false], "one column has no neighbour")
    }

    /// Paragraph ▸ Hanging with nothing "Before text": the text moves in so that the first line can hang.
    func testHangingIndentWithoutAnIndentTakesEffect() {
        var settings = ParagraphSettings()
        settings.special = .hanging
        settings.specialBy = 36
        settings.startIndent = 0
        var result: ParagraphSettings?
        let sheet = ParagraphSheet(settings: settings, units: .points) { _, new in result = new }
        XCTAssertTrue(sheet.commit())
        waitUntil { result != nil }
        XCTAssertEqual(result?.startIndent, 36)
        XCTAssertEqual(result?.specialBy, 36)
    }

    func testParagraphSheetAndTableCommands() throws {
        let settings = ParagraphSettings(style: editor.currentParagraphStyle, rightToLeft: false, contextualSpacing: false, containerWidth: 0)
        let sheet = ParagraphSheet(settings: settings, units: KtavSettings.shared.units) { _, _ in }
        let content = try XCTUnwrap(sheet.panel.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(content.bounds.width, 300)
        XCTAssertGreaterThan(content.bounds.height, 160)

        func enabled(_ action: Selector) -> Bool { editor.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) }
        let below = #selector(EditorTextView.insertTableRowBelow(_:))
        setText("Text")
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        XCTAssertFalse(enabled(below))
        editor.insertTable(rows: 1, columns: 2)
        XCTAssertTrue(enabled(below))
        XCTAssertTrue(enabled(#selector(EditorTextView.deleteTableColumns(_:))))
        // 1.0 disabled it for the only row; in 2.0 it deletes the table.
        XCTAssertTrue(enabled(#selector(EditorTextView.deleteTableRows(_:))))
    }

    /// The part of 1.0's testRibbonWidthsAndContext that 2.0's ribbon has too.
    func testTableTabComesAndGoesWithTheCaret() throws {
        let saved = UserDefaults.standard.object(forKey: "KtavRibbonTab")
        defer { UserDefaults.standard.set(saved, forKey: "KtavRibbonTab") }
        let ribbon = try XCTUnwrap(controller.ribbon)
        setText("Text")
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        controller.refreshAll()
        let tabs = ribbon.visibleTabs.count
        XCTAssertFalse(ribbon.tableTab.isAvailable)
        editor.insertTable(rows: 2, columns: 2)
        controller.refreshAll()
        XCTAssertTrue(ribbon.tableTab.isAvailable)
        XCTAssertEqual(ribbon.visibleTabs.count, tabs + 1)
        editor.setSelectedRange(NSRange(location: storage.length, length: 0))
        controller.refreshAll()
        XCTAssertFalse(ribbon.tableTab.isAvailable)
        XCTAssertEqual(ribbon.visibleTabs.count, tabs)
    }

    // MARK: - While a header is edited

    /// The commands act on the text being edited, never on the body behind it.
    func testCommandsWhileEditingAHeader() throws {
        pump(0.1)   // a new window focuses the body a moment after it opens
        insertTable(rows: 1, columns: 2)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        let body = NSAttributedString(attributedString: storage)
        controller.beginEditingHeaderFooter(.header)
        pump(0.1)
        let header = try XCTUnwrap(controller.engine.headerFooterEditorView)
        XCTAssertTrue(controller.engine.activeTextView === header)
        XCTAssertTrue(controller.window?.firstResponder === header)
        let text = NSMutableAttributedString(string: "Head ", attributes: [.font: NSFont.systemFont(ofSize: 27)])
        text.append(picture())
        header.insertText(text, replacementRange: NSRange(location: 0, length: header.textStorage?.length ?? 0))
        let headerStorage = try XCTUnwrap(header.textStorage)

        // The body's caret is in a table, the header's isn't.
        for name in ["widenTableColumn:", "narrowTableColumn:", "distributeTableColumns:"] {
            XCTAssertFalse(controller.validateRibbonAction(NSSelectorFromString(name), tag: 0, represented: nil).0, name)
            header.perform(NSSelectorFromString(name), with: nil)
        }
        let at = headerStorage.mutableString.range(of: "\u{fffc}")
        XCTAssertEqual(at.length, 1)
        header.setSelectedRange(at)
        XCTAssertFalse(controller.validateRibbonAction(NSSelectorFromString("positionImage:"), tag: 1, represented: nil).0)
        let before = headerStorage.string
        header.positionImage(item(1))
        XCTAssertEqual(headerStorage.string, before)

        // Character styles work in the header too.
        header.setSelectedRange(NSRange(location: 0, length: 4))
        header.setCharacterAttribute(.foregroundColor, NSColor.red, actionName: "Color")
        header.saveCharacterStyle(item(0))
        header.setCharacterAttribute(.foregroundColor, NSColor.blue, actionName: "Color")
        XCTAssertTrue(controller.validateRibbonAction(NSSelectorFromString("applyCharacterStyle:"), tag: 0, represented: nil).0)
        header.applySavedCharacterStyle(item(0))
        XCTAssertEqual(headerStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .red)
        XCTAssertTrue(storage.isEqual(to: body), "the body changed")
        controller.engine.endHeaderFooterEditing()
    }

    // MARK: - Saved character styles

    func testReusableStylePreservesLink() throws {
        let slot = item(99)
        let text = NSMutableAttributedString(string: "AB")
        text.addAttributes([.font: NSFont.boldSystemFont(ofSize: 23), .foregroundColor: NSColor.red],
                           range: NSRange(location: 0, length: 1))
        text.addAttribute(.link, value: "https://example.org", range: NSRange(location: 1, length: 1))
        storage.setAttributedString(text)
        editor.setSelectedRange(NSRange(location: 0, length: 1))
        editor.saveCharacterStyle(slot)
        editor.setSelectedRange(NSRange(location: 1, length: 1))
        editor.applySavedCharacterStyle(slot)
        XCTAssertEqual(editor.currentFont.pointSize, 23)
        XCTAssertEqual(editor.attributeAtSelection(.foregroundColor) as? NSColor, .red)
        XCTAssertEqual(editor.attributeAtSelection(.link) as? String, "https://example.org")
    }

    /// Everything 2.0 shows on text, applied in another document, saved and opened again.
    func testSavedStyleCarriesEveryVisualAttributeAcrossDocuments() throws {
        // Calibri: shown with a stand-in where it isn't installed. The stand-in may lack Hebrew
        // letters, which AppKit then shows in another font, so only the English text is compared.
        for (family, offsets) in [("Calibri", [6]), ("Arial", [0, 6])] {
            var run = DocRun("source")
            run.fontFamily = family
            run.fontSize = 21
            run.bold = true
            run.italic = true
            run.smallCaps = true
            run.doubleStrikethrough = true
            run.underline = true
            run.colorHex = "C00000"
            run.shadingHex = "DDEEFF"
            run.characterSpacing = 1.5
            run.verticalAlign = 1
            storage.setAttributedString(NSAttributedString(string: "source", attributes: AttributeMapping.runAttributes(run)))
            editor.setSelectedRange(NSRange(location: 0, length: 6))
            editor.saveCharacterStyle(item(1))
            let source = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)

            var old = DocRun("שלום abc")
            old.fontFamily = "Times New Roman"
            old.csFontFamily = "Arial Hebrew"
            old.csFontSize = 33
            old.allCaps = true
            old.styleId = "Strong"
            var m = DocModel()
            m.blocks = [.paragraph(DocParagraph(runs: [old], isRTL: true))]
            use(try open(DocxWriter().write(m)))
            editor.setSelectedRange(NSRange(location: 0, length: storage.length))
            editor.applySavedCharacterStyle(item(1))

            for text in [NSAttributedString(attributedString: storage), try saveAndReopen().textStorage] {
                XCTAssertEqual(text.string, "שלום abc")
                for i in offsets {
                    XCTAssertEqual(text.attribute(.font, at: i, effectiveRange: nil) as? NSFont, source, "small caps included")
                    let r = AttributeMapping.run(from: text.attributes(at: i, effectiveRange: nil))
                    XCTAssertEqual(r.fontFamily, family)
                    XCTAssertEqual(r.fontSize, 21)
                    XCTAssertTrue(r.bold && r.italic && r.smallCaps && r.doubleStrikethrough && r.underline)
                    XCTAssertFalse(r.allCaps)
                    XCTAssertEqual(r.colorHex, "C00000")
                    XCTAssertEqual(r.shadingHex, "DDEEFF")
                    XCTAssertNil(r.highlightHex)
                    XCTAssertEqual(r.characterSpacing, 1.5, accuracy: 0.05)
                    XCTAssertEqual(r.verticalAlign, 1)
                    XCTAssertNil(r.styleId)
                }
            }
        }
    }

    /// Arial Hebrew has no italic face: it is shown slanted.
    func testSavedStyleKeepsStandInItalic() throws {
        let family = "Arial Hebrew"
        try XCTSkipUnless(TextDefaults.installedFamilies.contains(family), "Arial Hebrew isn't installed")
        var run = DocRun("א")
        run.fontFamily = family
        run.fontSize = 14
        run.italic = true
        let source = AttributeMapping.runAttributes(run)
        XCTAssertNotNil(source[.obliqueness])
        let data = try SavedCharacterStyle(source).archived()
        var plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10)]
        let style = try XCTUnwrap(SavedCharacterStyle(archived: data))
        style.apply(to: &plain)
        XCTAssertTrue(EditorTextView.hasTrait(.italicFontMask, in: plain))
        XCTAssertEqual(AttributeMapping.run(from: plain).fontFamily, family)
        // And a plain look takes the slant away again.
        SavedCharacterStyle([.font: NSFont.systemFont(ofSize: 10)]).apply(to: &plain)
        XCTAssertFalse(EditorTextView.hasTrait(.italicFontMask, in: plain))
    }

    func testSavedStyleLeavesStructureAloneAndUndoesInOneStep() throws {
        setText("source\nitem link hidden")
        storage.addAttributes([.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.blue], range: NSRange(location: 0, length: 6))
        editor.setSelectedRange(NSRange(location: 8, length: 0))
        editor.toggleList(.decimal)
        let s = storage.mutableString
        storage.addAttribute(.ktavRunExtras, value: KtavRunExtras(hidden: true), range: s.range(of: "hidden"))
        let note = KtavNoteAttribute(kind: .footnote, content: NSAttributedString(string: "Note"))
        let mark = NSMutableAttributedString(string: "1", attributes: storage.attributes(at: 8, effectiveRange: nil))
        mark.addAttributes([.ktavNote: note, .superscript: 1], range: NSRange(location: 0, length: 1))
        mark.append(picture())
        storage.insert(mark, at: storage.length)
        let marks = NSRange(location: storage.length - 2, length: 2)

        editor.setSelectedRange(NSRange(location: 0, length: 6))
        editor.saveCharacterStyle(item(0))
        let target = NSRange(location: 7, length: storage.length - 7)
        let before = NSAttributedString(attributedString: storage)
        editor.setSelectedRange(target)
        resetUndo()
        asOneEdit { editor.applySavedCharacterStyle(item(0)) }

        XCTAssertEqual((storage.attribute(.font, at: 8, effectiveRange: nil) as? NSFont)?.pointSize, 30)
        XCTAssertEqual(storage.attributedSubstring(from: marks), before.attributedSubstring(from: marks), "note mark and picture")
        XCTAssertTrue((storage.attribute(.ktavRunExtras, at: s.range(of: "hidden").location, effectiveRange: nil) as? KtavRunExtras)?.hidden == true)
        for i in [7, storage.length - 1] {
            for key in EditorTextView.paragraphKeys {
                XCTAssertEqual(storage.attribute(key, at: i, effectiveRange: nil) as? NSObject,
                               before.attribute(key, at: i, effectiveRange: nil) as? NSObject, key.rawValue)
            }
        }
        XCTAssertTrue(undoManager.undoActionName == L("Apply Character Style"))
        undoManager.undo()
        XCTAssertTrue(storage.isEqual(to: before))
    }

    func testEmptyDamagedAndOldSlots() throws {
        setText("Text")
        editor.setSelectedRange(NSRange(location: 0, length: 4))
        let apply = NSMenuItem(title: "", action: #selector(EditorTextView.applySavedCharacterStyle(_:)), keyEquivalent: "")
        XCTAssertEqual(NSStringFromSelector(try XCTUnwrap(apply.action)), "applyCharacterStyle:")
        apply.tag = 2
        let before = NSAttributedString(attributedString: storage)
        XCTAssertFalse(editor.validateMenuItem(apply), "nothing saved")
        editor.applySavedCharacterStyle(apply)
        let defaults = EditorTextView.characterStyleDefaults
        for damaged in [Data("junk".utf8), try NSKeyedArchiver.archivedData(withRootObject: ["a": 1], requiringSecureCoding: true)] {
            defaults.set(damaged, forKey: "KtavCharacterStyle.2")
            XCTAssertFalse(editor.validateMenuItem(apply))
            editor.applySavedCharacterStyle(apply)
        }
        XCTAssertTrue(storage.isEqual(to: before))
        // As Ktav 1.0 saved it.
        let old: [String: Any] = [NSAttributedString.Key.font.rawValue: NSFont.systemFont(ofSize: 19),
                                  NSAttributedString.Key.underlineStyle.rawValue: 1]
        defaults.set(try NSKeyedArchiver.archivedData(withRootObject: old, requiringSecureCoding: true), forKey: "KtavCharacterStyle.2")
        XCTAssertTrue(editor.validateMenuItem(apply))
        editor.applySavedCharacterStyle(apply)
        XCTAssertEqual(editor.currentFont.pointSize, 19)
        XCTAssertEqual(editor.attributeAtSelection(.underlineStyle) as? Int, 1)
    }

    // MARK: - Pictures

    func testRepeatedPictureExportAndPlacement() throws {
        let copy = picture()
        let text = NSMutableAttributedString(string: "A")
        text.append(copy)
        text.append(copy)
        text.append(NSAttributedString(string: "B"))
        storage.setAttributedString(text)
        XCTAssertEqual(try documentXML().components(separatedBy: "<w:drawing>").count, 3)
        let reopened = try saveAndReopen().textStorage
        XCTAssertEqual(reopened.string.filter { $0 == "\u{fffc}" }.count, 2)
        XCTAssertNotNil(reopened.attribute(.attachment, at: 2, effectiveRange: nil))
        editor.setSelectedRange(NSRange(location: 1, length: 1))
        editor.positionImage(item(1))
        XCTAssertEqual(storage.string, "A\n\u{fffc}\n\u{fffc}B")
        XCTAssertEqual(editor.currentParagraphStyle.alignment, .center)
        XCTAssertTrue(try documentXML().contains("<w:jc w:val=\"center\""))
        editor.positionImage(item(2))
        XCTAssertEqual(editor.currentParagraphStyle.alignment, .right)
        XCTAssertEqual(storage.string, "A\n\u{fffc}\n\u{fffc}B")
    }

    func testPositionImageKeepsInfoNeighboursAndUndo() throws {
        let attachment = try XCTUnwrap(picture().attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        let ps = NSMutableParagraphStyle()
        ps.alignment = .justified
        ps.baseWritingDirection = .rightToLeft
        ps.firstLineHeadIndent = 20
        let extras = KtavParagraphExtras(pageBreakBefore: true, sectionBreak: .continuous, bookmarks: ["here"])
        let text = NSMutableAttributedString(string: "לפני ")
        text.append(NSAttributedString(attachment: attachment))
        text.append(NSAttributedString(string: " אחרי\nNext"))
        let paragraph = (text.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
        text.addAttributes([.paragraphStyle: ps, .ktavParagraphExtras: extras], range: paragraph)
        let info = KtavImageInfo(attachment: attachment, altText: "alt", crop: nil, anchor: nil, rotation: 5)
        text.addAttribute(.ktavImageInfo, value: info, range: NSRange(location: 5, length: 1))
        storage.setAttributedString(text)
        editor.setSelectedRange(NSRange(location: 5, length: 1))
        resetUndo()
        let before = NSAttributedString(attributedString: storage)
        asOneEdit { editor.positionImage(item(0)) }

        XCTAssertEqual(storage.string, "לפני \n\u{fffc}\n אחרי\nNext")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 6, length: 1))
        XCTAssertTrue(storage.attribute(.attachment, at: 6, effectiveRange: nil) as? NSTextAttachment === attachment)
        XCTAssertTrue(storage.attribute(.ktavImageInfo, at: 6, effectiveRange: nil) as? KtavImageInfo === info)
        func style(_ i: Int) -> NSParagraphStyle? { storage.attribute(.paragraphStyle, at: i, effectiveRange: nil) as? NSParagraphStyle }
        func own(_ i: Int) -> KtavParagraphExtras? { storage.attribute(.ktavParagraphExtras, at: i, effectiveRange: nil) as? KtavParagraphExtras }
        XCTAssertEqual(style(0), ps)
        XCTAssertEqual(style(9), ps)
        XCTAssertEqual(style(6)?.alignment, .left)
        XCTAssertEqual(style(6)?.firstLineHeadIndent, 0)
        XCTAssertEqual(style(6)?.baseWritingDirection, .rightToLeft)
        // Page break and bookmark at the start, section break at the end.
        XCTAssertEqual(own(0), KtavParagraphExtras(pageBreakBefore: true, bookmarks: ["here"]))
        XCTAssertNil(own(6))
        XCTAssertEqual(own(9), KtavParagraphExtras(sectionBreak: .continuous))
        XCTAssertNil(storage.attribute(.attachment, at: 7, effectiveRange: nil))

        // Left in a right-to-left paragraph is the end side, also after the file.
        let reopened = try saveAndReopen().textStorage
        let at = reopened.mutableString.range(of: "\u{fffc}").location
        XCTAssertEqual((reopened.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.alignment, .left)

        undoManager.undo()
        XCTAssertTrue(storage.isEqual(to: before))
        XCTAssertEqual(undoManager.redoActionName, L("Position Image"))
    }

    func testPositionImageOnlyWhereItIsSafe() throws {
        let command = NSMenuItem(title: "", action: #selector(EditorTextView.positionImage(_:)), keyEquivalent: "")
        func check(_ expected: Bool, _ what: String, _ change: (NSMutableAttributedString) -> Void = { _ in }) {
            let text = NSMutableAttributedString(string: "A")
            text.append(picture())
            text.append(NSAttributedString(string: "B\n"))
            change(text)
            storage.setAttributedString(text)
            editor.setSelectedRange(NSRange(location: 1, length: 1))
            XCTAssertEqual(editor.validateMenuItem(command), expected, what)
            let before = storage.string
            editor.positionImage(item(1))
            XCTAssertEqual(storage.string != before, expected, what)
        }
        func blocks(_ block: NSTextBlock) -> (NSMutableAttributedString) -> Void {
            { text in
                let ps = NSMutableParagraphStyle()
                ps.textBlocks = [block]
                text.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: text.length))
            }
        }
        check(true, "plain paragraph")
        check(false, "list") {
            $0.addAttribute(.ktavList, value: KtavListAttribute(list: ListLibrary.numbered(id: 1, style: .decimalDot), level: 0),
                            range: NSRange(location: 0, length: $0.length))
        }
        let table = NSTextTable()
        table.numberOfColumns = 1
        check(false, "table cell", blocks(NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)))
        check(false, "paragraph box", blocks(KtavParagraphBlock()))
        check(false, "floating picture") { text in
            guard let a = text.attribute(.attachment, at: 1, effectiveRange: nil) as? NSTextAttachment else { return }
            text.addAttribute(.ktavImageInfo, value: KtavImageInfo(attachment: a, altText: nil, crop: nil, anchor: DocImageAnchor(xml: "<wp:anchor/>")),
                              range: NSRange(location: 1, length: 1))
        }
        storage.setAttributedString(NSAttributedString(string: "AB"))
        editor.setSelectedRange(NSRange(location: 0, length: 1))
        XCTAssertFalse(editor.validateMenuItem(command), "text")
    }

    // MARK: - Opened files

    /// The first thing typed in an opened file, with the caret still where it starts.
    func testTypingAtOnceInAnOpenedFileKeepsTheLook() throws {
        var first = DocRun("Hello")
        first.fontFamily = "Times New Roman"
        first.fontSize = 20
        var linked = first
        linked.link = "https://example.org"
        for run in [first, linked] {
            var paragraph = DocParagraph(runs: [run])
            paragraph.alignment = .center
            var m = DocModel()
            m.blocks = [.paragraph(paragraph)]
            use(try open(DocxWriter().write(m)))
            controller.window?.orderFront(nil)
            pump(0.1)
            editor.insertText("X", replacementRange: editor.selectedRange())
            let typed = AttributeMapping.run(from: storage.attributes(at: 0, effectiveRange: nil))
            XCTAssertEqual(storage.string.prefix(6), "XHello")
            XCTAssertEqual(typed.fontFamily, "Times New Roman")
            XCTAssertEqual(typed.fontSize, 20)
            XCTAssertNil(typed.link)
            XCTAssertEqual(editor.currentParagraphStyle.alignment, .center)
        }
    }

    // MARK: - Helpers

    private func use(_ d: KtavDocument) {
        if d.windowControllers.isEmpty { d.makeWindowControllers() }
        opened.append(d)
        document = d
        controller = d.windowControllers.first as? DocumentWindowController
        editor.isContinuousSpellCheckingEnabled = false
    }

    private func setText(_ s: String) {
        storage.setAttributedString(NSAttributedString(string: s, attributes: TextDefaults.typingAttributes()))
        editor.setSelectedRange(NSRange(location: 0, length: 0))
    }

    private func item(_ tag: Int) -> NSMenuItem {
        let i = NSMenuItem()
        i.tag = tag
        return i
    }

    /// A left-to-right table at the start of an empty document, whatever the user's settings.
    private func insertTable(rows: Int, columns: Int) {
        storage.setAttributedString(NSAttributedString())
        let ps = NSMutableParagraphStyle()
        ps.baseWritingDirection = .leftToRight
        var ta = TextDefaults.typingAttributes()
        ta[.paragraphStyle] = ps
        editor.typingAttributes = ta
        editor.insertTable(rows: rows, columns: columns)
    }

    /// The table's column widths as its cells store them.
    private func columnWidths() -> [CGFloat] {
        guard let info = editor.tableInfo(at: editor.selectedRange().location) else { return [] }
        return (0..<info.columnCount).map { c in
            info.cells.first { $0.column == c && $0.columnSpan == 1 }?.block.value(for: .width) ?? 0
        }
    }

    private func picture() -> NSAttributedString {
        let wrapper = FileWrapper(regularFileWithContents: SaveAndReopenTests.makePNG(width: 30, height: 20))
        wrapper.preferredFilename = "picture.png"
        return NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper))
    }

    private func model(_ text: NSAttributedString) -> DocModel {
        DocModelBuilder.build(from: text, geometry: document.geometry, headerFooter: HeaderFooterSettings(),
                              defaultFontFamily: document.bodyFontFamily, defaultFontSize: document.bodyFontSize)
    }

    private func paragraphs(_ m: DocModel) -> [DocParagraph] {
        m.blocks.compactMap { if case .paragraph(let p) = $0 { return p }; return nil }
    }

    private func tables(_ m: DocModel) -> [DocTable] {
        m.blocks.compactMap { if case .table(let t) = $0 { return t }; return nil }
    }

    private func listState(_ text: NSAttributedString) -> (levels: [Int?], markers: [String?]) {
        var items: [ListNumbering.Item?] = []
        let ns = text.string as NSString
        var p = 0
        while p < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: p, length: 0))
            let list = text.attribute(.ktavList, at: r.location, effectiveRange: nil) as? KtavListAttribute
            items.append(list.map { ListNumbering.Item(list: $0.list, level: $0.level) })
            p = NSMaxRange(r)
        }
        return (items.map { $0?.level }, ListNumbering.markers(for: items))
    }

    /// The markers as drawn beside the paragraphs.
    private func markers() -> [String?] {
        var result: [String?] = []
        let ns = storage.mutableString
        var p = 0
        while p < ns.length {
            result.append((controller.engine.layoutManager as? KtavLayoutManager)?.marker(forParagraphAt: p))
            p = NSMaxRange(ns.paragraphRange(for: NSRange(location: p, length: 0)))
        }
        return result
    }

    private func resetUndo() {
        editor.breakUndoCoalescing()
        pump(0.02)
        undoManager.removeAllActions()
    }

    private func asOneEdit(_ change: () -> Void) {
        undoManager.beginUndoGrouping()
        change()
        undoManager.endUndoGrouping()
    }

    private func write() throws -> URL {
        try FileManager.default.createDirectory(at: SaveAndReopenTests.directory, withIntermediateDirectories: true)
        let url = SaveAndReopenTests.directory.appendingPathComponent("advanced-\(UUID().uuidString).docx")
        try document.write(to: url, ofType: SaveAndReopenTests.docx, for: .saveToOperation, originalContentsURL: nil)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func archive() throws -> ZipReader { try XCTUnwrap(ZipReader(data: Data(contentsOf: try write()))) }

    private func documentXML() throws -> String {
        String(decoding: try XCTUnwrap(try archive().contents(of: "word/document.xml")), as: UTF8.self)
    }

    private func readBack() throws -> DocModel { try DocxReader().read(zip: try archive()) }

    private func open(_ data: Data) throws -> KtavDocument {
        try FileManager.default.createDirectory(at: SaveAndReopenTests.directory, withIntermediateDirectories: true)
        let url = SaveAndReopenTests.directory.appendingPathComponent("advanced-\(UUID().uuidString).docx")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return try KtavDocument(contentsOf: url, ofType: SaveAndReopenTests.docx)
    }

    private func saveAndReopen() throws -> KtavDocument {
        let d = try KtavDocument(contentsOf: try write(), ofType: SaveAndReopenTests.docx)
        opened.append(d)
        return d
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { pump(0.05) }
    }

    private func pump(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}
