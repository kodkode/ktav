import AppKit
import XCTest
import KtavCore
@testable import Ktav

final class AdvancedEditingTests: XCTestCase {
    private var engine: PagedTextEngine!
    private var window: NSWindow!
    private var editor: EditorTextView { engine.textViews[0] }

    override func setUp() {
        _ = NSApplication.shared
        engine = PagedTextEngine(textStorage: NSTextStorage(), geometry: PageGeometry(paper: .a4),
                                 headerFooter: HeaderFooterSettings(), bodyFontFamily: "Arial", bodyFontSize: 12, interactive: true)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 800), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = engine.canvas
        window.makeFirstResponder(editor)
        editor.isContinuousSpellCheckingEnabled = false
    }

    override func tearDown() {
        window.contentView = nil
        engine.detach()
        engine = nil
        window = nil
    }

    private func model(_ text: NSAttributedString) -> DocModel {
        DocModelBuilder.build(from: text, geometry: engine.geometry, headerFooter: engine.headerFooter,
                              defaultFontFamily: "Arial", defaultFontSize: 12)
    }

    private func reopen(_ model: DocModel) throws -> NSAttributedString {
        let data = DocxWriter().write(model)
        let zip = try XCTUnwrap(ZipReader(data: data))
        let metadata = try XCTUnwrap(DocxNumberingReader.read(zip))
        let imported = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        return DocxListImport.restore(in: imported, paragraphs: metadata)
    }

    func testNestedListsAndRestart() throws {
        for kind in [ListKind.decimal, .hebrew] {
            let text = "Root\nשלום\nNext\nEnd"
            engine.textStorage.setAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)]))
            editor.setSelectedRange(NSRange(location: 0, length: text.utf16.count))
            editor.toggleList(kind)
            let s = engine.textStorage.mutableString
            let start = s.range(of: "שלום").location
            editor.setSelectedRange(NSRange(location: start, length: NSMaxRange(s.range(of: "Next")) - start))
            editor.increaseIndent(nil)
            let first = model(engine.textStorage)
            let items = first.blocks.compactMap { if case .paragraph(let p) = $0 { return p.listItem }; return nil }
            XCTAssertEqual(items.map(\.level), [0, 1, 1, 0])
            XCTAssertEqual(items.map(\.index), [1, 1, 2, 2])
            let again = model(try reopen(first))
            let restored = again.blocks.compactMap { if case .paragraph(let p) = $0 { return p.listItem }; return nil }
            XCTAssertEqual(restored, items)
            editor.decreaseIndent(nil)
            let flat = model(engine.textStorage).blocks.compactMap { if case .paragraph(let p) = $0 { return p.listItem }; return nil }
            XCTAssertEqual(flat.map(\.level), [0, 0, 0, 0])
            XCTAssertEqual(flat.map(\.index), [1, 2, 3, 4])
        }
    }

    func testLinkPreservationWithoutLists() throws {
        let text = NSMutableAttributedString(string: "📝 שלום Apple and Apple", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let url = try XCTUnwrap(URL(string: "https://example.com/page?a=1&b=2"))
        let range = (text.string as NSString).range(of: "Apple", options: .backwards)
        text.addAttribute(.link, value: url, range: range)
        let result = try reopen(model(text))
        XCTAssertEqual(result.attribute(.link, at: range.location, effectiveRange: nil) as? URL, url)
        XCTAssertNil(result.attribute(.link, at: (text.string as NSString).range(of: "Apple").location, effectiveRange: nil))
        XCTAssertEqual(model(result).blocks.compactMap { if case .paragraph(let p) = $0 { return p.runs.compactMap(\.link).first }; return nil }, [url.absoluteString])
    }

    func testDeleteTableAxesAndUndo() throws {
        editor.insertTable(rows: 2, columns: 2)
        for word in ["א", "B", "C", "D"] {
            editor.insertText(word, replacementRange: editor.selectedRange())
            if word != "D" { editor.insertTab(nil) }
        }
        let undo = try XCTUnwrap(editor.undoManager)
        undo.removeAllActions()
        undo.beginUndoGrouping()
        XCTAssertTrue(editor.applyTableEdit(.deleteColumn))
        undo.endUndoGrouping()
        XCTAssertEqual(engine.textStorage.string, "א\nC\n\n")
        XCTAssertEqual(editor.currentCell?.value(for: .width), 100)
        XCTAssertFalse(editor.applyTableEdit(.deleteColumn))
        undo.undo()
        XCTAssertEqual(engine.textStorage.string, "א\nB\nC\nD\n\n")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertTrue(editor.applyTableEdit(.deleteRow))
        XCTAssertEqual(engine.textStorage.string, "C\nD\n\n")
        XCTAssertFalse(editor.applyTableEdit(.deleteRow))
        XCTAssertEqual(editor.currentCell?.startingRow, 0)
    }

    func testReusableStylePreservesLink() throws {
        let item = NSMenuItem()
        item.tag = 99
        defer { UserDefaults.standard.removeObject(forKey: "KtavCharacterStyle.99") }
        let text = NSMutableAttributedString(string: "AB")
        text.addAttributes([.font: NSFont.boldSystemFont(ofSize: 23), .foregroundColor: NSColor.red],
                           range: NSRange(location: 0, length: 1))
        text.addAttribute(.link, value: "https://example.org", range: NSRange(location: 1, length: 1))
        engine.textStorage.setAttributedString(text)
        editor.setSelectedRange(NSRange(location: 0, length: 1))
        editor.saveCharacterStyle(item)
        editor.setSelectedRange(NSRange(location: 1, length: 1))
        editor.applyCharacterStyle(item)
        XCTAssertEqual(editor.currentFont.pointSize, 23)
        XCTAssertEqual(editor.attributeAtSelection(.foregroundColor) as? NSColor, .red)
        XCTAssertEqual(editor.attributeAtSelection(.link) as? String, "https://example.org")
    }

    func testRepeatedPictureExportAndPlacement() throws {
        let image = NSImage(size: NSSize(width: 30, height: 20), flipped: false) { rect in
            NSColor.blue.setFill()
            rect.fill()
            return true
        }
        let attachment = NSTextAttachment()
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        let picture = NSAttributedString(attachment: attachment)
        let text = NSMutableAttributedString(string: "A")
        text.append(picture)
        text.append(picture)
        text.append(NSAttributedString(string: "B"))
        engine.textStorage.setAttributedString(text)
        func xml() throws -> String {
            let zip = try XCTUnwrap(ZipReader(data: DocxWriter().write(model(engine.textStorage))))
            return String(decoding: try XCTUnwrap(zip.contents(of: "word/document.xml")), as: UTF8.self)
        }
        XCTAssertEqual(try xml().components(separatedBy: "<w:drawing>").count, 3)
        editor.setSelectedRange(NSRange(location: 1, length: 1))
        let item = NSMenuItem()
        item.tag = 1
        editor.positionImage(item)
        XCTAssertEqual(engine.textStorage.string, "A\n\u{fffc}\n\u{fffc}B")
        XCTAssertEqual(editor.currentParagraphStyle.alignment, .center)
        XCTAssertTrue(try xml().contains("<w:jc w:val=\"center\""))
        item.tag = 2
        editor.positionImage(item)
        XCTAssertEqual(editor.currentParagraphStyle.alignment, .right)
        XCTAssertEqual(engine.textStorage.string, "A\n\u{fffc}\n\u{fffc}B")
    }

    func testCellTraversalAndUndoLastTab() throws {
        editor.insertTable(rows: 2, columns: 2)
        editor.insertText("שלום", replacementRange: editor.selectedRange())
        let before = engine.textStorage.string
        editor.insertTab(nil)
        XCTAssertEqual(editor.currentCell?.startingColumn, 1)
        editor.insertBacktab(nil)
        XCTAssertEqual(editor.selectedRange().location, 0)
        editor.insertBacktab(nil)
        XCTAssertEqual(editor.selectedRange().location, 0)
        for _ in 0..<3 { editor.insertTab(nil) }
        XCTAssertEqual(editor.currentCell?.startingRow, 1)
        XCTAssertEqual(editor.currentCell?.startingColumn, 1)
        XCTAssertEqual(engine.textStorage.string, before)
        let undo = try XCTUnwrap(editor.undoManager)
        undo.removeAllActions()
        undo.beginUndoGrouping()
        editor.insertTab(nil)
        undo.endUndoGrouping()
        XCTAssertEqual(editor.currentCell?.startingRow, 2)
        XCTAssertEqual(editor.currentCell?.startingColumn, 0)
        undo.undo()
        XCTAssertEqual(engine.textStorage.string, before)
    }

    func testTableStructureAndResizeUndo() throws {
        editor.insertTable(rows: 2, columns: 2)
        editor.insertText("שלום", replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        let undo = try XCTUnwrap(editor.undoManager)
        editor.breakUndoCoalescing()
        undo.removeAllActions()
        undo.beginUndoGrouping()
        XCTAssertTrue(editor.applyTableEdit(.wider))
        undo.endUndoGrouping()
        XCTAssertEqual(editor.currentCell?.value(for: .width), 55)
        undo.undo()
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.currentCell?.value(for: .width), 50)
        undo.redo()
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.currentCell?.value(for: .width), 55)
        XCTAssertTrue(editor.applyTableEdit(.distribute))
        XCTAssertEqual(editor.currentCell?.value(for: .width), 50)
        XCTAssertTrue(editor.applyTableEdit(.rowBelow))
        XCTAssertEqual(editor.currentCell?.startingRow, 1)
        XCTAssertTrue(editor.applyTableEdit(.columnAfter))
        XCTAssertEqual(editor.currentCell?.startingColumn, 1)
        let table = try XCTUnwrap(model(engine.textStorage).blocks.compactMap { if case .table(let t) = $0 { return t }; return nil }.first)
        XCTAssertEqual(table.numberOfColumns, 3)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(table.cells.count, 9)
        XCTAssertEqual(table.cells.first?.paragraphs.first?.plainText, "שלום")
    }

    func testParagraphFormattingAndExport() throws {
        editor.insertText("שלום\nEnglish", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 0, length: engine.textStorage.length))
        editor.applyParagraphOptions(before: 6, after: 12, multiple: 1.5, first: 0, hanging: 18)
        let doc = model(engine.textStorage)
        let zip = try XCTUnwrap(ZipReader(data: DocxWriter().write(doc)))
        let xml = String(decoding: try XCTUnwrap(zip.contents(of: "word/document.xml")), as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "w:hanging=\"360\"").count, 3)
        XCTAssertEqual(xml.components(separatedBy: "w:before=\"120\" w:after=\"240\" w:line=\"360\"").count, 3)
    }

    func testUndoAndRedoNestedListAsOneEdit() throws {
        editor.insertText("One\nTwo\nThree", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 0, length: engine.textStorage.length))
        editor.toggleList(.decimal)
        editor.setSelectedRange(engine.textStorage.mutableString.range(of: "Two"))
        let before = NSAttributedString(attributedString: engine.textStorage)
        let undo = try XCTUnwrap(editor.undoManager)
        editor.breakUndoCoalescing()
        undo.removeAllActions()
        editor.increaseIndent(nil)
        let after = NSAttributedString(attributedString: engine.textStorage)
        XCTAssertEqual(after.string, "\t1.\tOne\n\t1.\tTwo\n\t2.\tThree")
        undo.undo()
        XCTAssertEqual(engine.textStorage.string, before.string)
        XCTAssertEqual(model(engine.textStorage), model(before))
        undo.redo()
        XCTAssertEqual(model(engine.textStorage), model(after))
    }

    func testNestedReturnResumesParentNumbering() {
        editor.insertText("One\nTwo\nThree", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 0, length: engine.textStorage.length))
        editor.toggleList(.decimal)
        editor.setSelectedRange(engine.textStorage.mutableString.range(of: "Two"))
        editor.increaseIndent(nil)
        editor.setSelectedRange(NSRange(location: NSMaxRange(engine.textStorage.mutableString.range(of: "Two")), length: 0))
        editor.insertNewline(nil)
        XCTAssertEqual(engine.textStorage.string, "\t1.\tOne\n\t1.\tTwo\n\t2.\t\n\t2.\tThree")
        let levels = model(engine.textStorage).blocks.compactMap { if case .paragraph(let p) = $0 { return p.listItem?.level }; return nil }
        XCTAssertEqual(levels, [0, 1, 1, 0])
    }

    func testUnsupportedLinkAndMismatchedText() throws {
        var doc = DocModel()
        var run = DocRun("Example")
        run.link = "file:///private/example"
        doc.blocks = [.paragraph(DocParagraph(runs: [run]))]
        let zip = try XCTUnwrap(ZipReader(data: DocxWriter().write(doc)))
        XCTAssertNil(DocxNumberingReader.read(zip))
        run.link = "mailto:example@example.com"
        doc.blocks = [.paragraph(DocParagraph(runs: [run]))]
        let emailZip = try XCTUnwrap(ZipReader(data: DocxWriter().write(doc)))
        let metadata = try XCTUnwrap(DocxNumberingReader.read(emailZip))
        XCTAssertEqual(metadata.first?.links.first?.url.absoluteString, run.link)
        let other = DocxListImport.restore(in: NSAttributedString(string: "Changed"), paragraphs: metadata)
        XCTAssertNil(other.attribute(.link, at: 0, effectiveRange: nil))
    }

    func testMergedTableRemainsIntact() {
        let table = NSTextTable()
        table.numberOfColumns = 2
        let block = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 2)
        let style = NSMutableParagraphStyle()
        style.textBlocks = [block]
        let original = NSAttributedString(string: "Merged\n", attributes: [.paragraphStyle: style])
        engine.textStorage.setAttributedString(original)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertFalse(editor.applyTableEdit(.columnAfter))
        XCTAssertFalse(editor.applyTableEdit(.rowBelow))
        XCTAssertEqual(engine.textStorage.string, original.string)
        XCTAssertEqual(editor.currentCell?.columnSpan, 2)
    }

    func testParagraphSheetAndTableMenu() throws {
        let sheet = ParagraphOptionsSheet(editor: editor)
        let content = try XCTUnwrap(sheet.panel.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(content.bounds.width, 300)
        XCTAssertGreaterThan(content.bounds.height, 160)
        let main = NSMenu()
        MainMenu.buildFormatMenu(main)
        let format = try XCTUnwrap(main.items.first?.submenu)
        let menu = try XCTUnwrap(format.items.first { $0.title == L("Edit Table") }?.submenu)
        let row = try XCTUnwrap(menu.items.first)
        XCTAssertFalse(editor.validateMenuItem(row))
        editor.insertTable(rows: 1, columns: 2)
        XCTAssertTrue(editor.validateMenuItem(row))
        XCTAssertEqual(menu.items.count, 7)
        let deleteRow = try XCTUnwrap(menu.items.first { $0.title == L("Delete Row") })
        let deleteColumn = try XCTUnwrap(menu.items.first { $0.title == L("Delete Column") })
        XCTAssertFalse(editor.validateMenuItem(deleteRow))
        XCTAssertTrue(editor.validateMenuItem(deleteColumn))
    }
}
