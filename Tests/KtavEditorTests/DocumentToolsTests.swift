import AppKit
import PDFKit
import XCTest
import KtavCore
@testable import Ktav

final class DocumentToolsTests: XCTestCase {
    func testNotes() throws {
        _ = NSApplication.shared
        var model = DocModel()
        var foot = DocRun("†")
        foot.note = DocNote(kind: .footnote, text: "הערה & test")
        var end = DocRun("‡")
        end.note = DocNote(kind: .endnote, text: "Source <A>")
        model.blocks = [.paragraph(DocParagraph(runs: [DocRun("First 📝"), foot, DocRun(" second"), end]))]
        let data = DocxWriter().write(model)
        let archive = try XCTUnwrap(ZipReader(data: data))
        let metadata = try XCTUnwrap(DocxNumberingReader.read(archive))
        let imported = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        let restored = DocxListImport.restore(in: imported, paragraphs: metadata)
        XCTAssertTrue(restored.string.hasPrefix("First 📝† second‡"))
        XCTAssertEqual(DocumentNotes.entries(in: restored).map(\.note), [foot.note!, end.note!])
        XCTAssertEqual(metadata.first?.references.count, 2)
    }

    private func controller(_ doc: KtavDocument) -> DocumentWindowController {
        let wc = DocumentWindowController(document: doc)
        doc.addWindowController(wc)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        return wc
    }

    func testTemplatesOutlineSidebarAndContents() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        doc.textStorage.setAttributedString(DocumentTemplate.report.makeText())
        let wc = controller(doc)
        defer { wc.engine.detach() }
        let tv = try XCTUnwrap(wc.engine.activeTextView)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(DocumentHeading.scan(doc.textStorage).count, 3)
        wc.toggleNavigation(nil)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(wc.navigation.isHidden)
        XCTAssertEqual(wc.navigation.frame.width, 270, accuracy: 1)
        XCTAssertGreaterThan(wc.scrollView.frame.width, 400)
        wc.searchDocument(nil)
        XCTAssertEqual(wc.navigation.section, .search)
        wc.toggleNavigation(nil)
        XCTAssertTrue(wc.navigation.isHidden)
        wc.insertOrUpdateContents(nil)
        let range = try XCTUnwrap(ContentsBuilder.existing(in: doc.textStorage))
        XCTAssertTrue(doc.textStorage.mutableString.substring(with: range).contains(L("Summary") + "\t1"))
        let length = doc.textStorage.length
        wc.insertOrUpdateContents(nil)
        XCTAssertEqual(doc.textStorage.length, length)
        XCTAssertEqual(DocumentHeading.scan(doc.textStorage).count, 3)
        XCTAssertEqual(DocumentHeading.scan(DocumentTemplate.meeting.makeText()).count, 3)
        XCTAssertEqual(DocumentHeading.scan(DocumentTemplate.letter.makeText()).count, 0)
    }

    func testDocxSaveReopenAndRefresh() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        doc.textStorage.setAttributedString(DocumentTemplate.meeting.makeText())
        let wc = controller(doc)
        defer { wc.engine.detach() }
        wc.insertOrUpdateContents(nil)
        let tv = try XCTUnwrap(wc.engine.activeTextView)
        let marker = DocNote(kind: .footnote, text: "מקור ראשון")
        tv.setNote(marker, range: NSRange(location: doc.textStorage.length - 1, length: 0))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: url) }
        try doc.write(to: url, ofType: KtavFileFormat.docxUTI, for: .saveOperation, originalContentsURL: nil)
        let zip = try XCTUnwrap(ZipReader(data: Data(contentsOf: url)))
        let xml = String(decoding: try XCTUnwrap(zip.contents(of: "word/document.xml")), as: UTF8.self)
        XCTAssertTrue(xml.contains(#"TOC \o "1-3""#))
        XCTAssertTrue(xml.contains("w:footnoteReference"))
        let reopened = KtavDocument()
        try reopened.read(from: url, ofType: KtavFileFormat.docxUTI)
        XCTAssertEqual(DocumentNotes.entries(in: reopened.textStorage).map(\.note), [marker])
        XCTAssertEqual(DocumentHeading.scan(reopened.textStorage).count, 3)
        let before = try XCTUnwrap(ContentsBuilder.existing(in: reopened.textStorage))
        let wc2 = controller(reopened)
        defer { wc2.engine.detach() }
        wc2.insertOrUpdateContents(nil)
        XCTAssertEqual(ContentsBuilder.existing(in: reopened.textStorage), before)
        XCTAssertEqual(DocumentHeading.scan(reopened.textStorage).count, 3)
    }

    func testSearchReplaceUndo() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        let original = "📝 שלום שלום־בית שלום Hello HELLO helloWorld"
        doc.textStorage.setAttributedString(NSAttributedString(string: original, attributes: [.foregroundColor: NSColor.red]))
        let wc = controller(doc)
        defer { wc.engine.detach() }
        let editor = try XCTUnwrap(wc.engine.activeTextView)
        let matches = DocumentSearch.matches("שלום", in: doc.textStorage, matchCase: false, whole: true)
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(DocumentSearch.matches("hello", in: doc.textStorage, matchCase: false, whole: true).count, 2)
        XCTAssertEqual(DocumentSearch.matches("Hello", in: doc.textStorage, matchCase: true, whole: true).count, 1)
        XCTAssertTrue(DocumentSearch.replace(matches, with: "היי", in: editor))
        XCTAssertEqual(doc.textStorage.string, "📝 היי שלום־בית היי Hello HELLO helloWorld")
        XCTAssertEqual(doc.textStorage.attribute(.foregroundColor, at: matches[0].location, effectiveRange: nil) as? NSColor, .red)
        let undo = try XCTUnwrap(editor.undoManager)
        undo.undo()
        XCTAssertEqual(doc.textStorage.string, original)
    }

    func testNotesFlattenAndUndo() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        let wc = controller(doc)
        defer { wc.engine.detach() }
        let tv = try XCTUnwrap(wc.engine.activeTextView)
        tv.setNote(DocNote(kind: .endnote, text: "End body"), range: NSRange(location: 0, length: 0))
        tv.setNote(DocNote(kind: .footnote, text: "Foot body"), range: NSRange(location: 0, length: 0))
        let flat = DocumentNotes.flattened(doc.textStorage).string
        XCTAssertTrue(flat.contains("Foot body"))
        XCTAssertTrue(flat.contains("End body"))
        XCTAssertTrue(flat.hasPrefix("†1‡1"))
        let undo = try XCTUnwrap(tv.undoManager)
        undo.removeAllActions()
        tv.setNote(nil, range: NSRange(location: 0, length: 1))
        XCTAssertEqual(DocumentNotes.entries(in: doc.textStorage).count, 1)
        undo.undo()
        XCTAssertEqual(DocumentNotes.entries(in: doc.textStorage).count, 2)
    }

    func testContentsAccountsForPageBreakAndCustomFirstPage() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        doc.headerFooter.startNumber = 7
        let text = NSMutableAttributedString()
        let attrs: [NSAttributedString.Key: Any] = [.ktavStyle: "Heading1", .font: TextDefaults.bodyFont()]
        text.append(NSAttributedString(string: "First\n", attributes: attrs))
        text.append(NSAttributedString(string: "Body\u{c}\n", attributes: TextDefaults.typingAttributes()))
        text.append(NSAttributedString(string: "כותרת\n", attributes: attrs))
        doc.textStorage.setAttributedString(text)
        let wc = controller(doc)
        defer { wc.engine.detach() }
        let contents = try XCTUnwrap(ContentsBuilder.build(in: text, replacing: NSRange(location: 0, length: 0), engine: wc.engine))
        XCTAssertTrue(contents.string.contains("First\t7"))
        XCTAssertTrue(contents.string.contains("כותרת\t8"))
    }

    func testPDFAndPlainTextIncludeBothNoteBodies() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        let body = NSMutableAttributedString(string: "Reference", attributes: TextDefaults.typingAttributes())
        for kind in DocNote.Kind.allCases {
            body.append(DocumentNotes.marker(DocNote(kind: kind, text: kind.rawValue + " source"), attributes: TextDefaults.typingAttributes()))
        }
        doc.textStorage.setAttributedString(body)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pdfURL = base.appendingPathExtension("pdf")
        let txtURL = base.appendingPathExtension("txt")
        defer {
            try? FileManager.default.removeItem(at: pdfURL)
            try? FileManager.default.removeItem(at: txtURL)
        }
        doc.writePDF(to: pdfURL)
        let pdf = try XCTUnwrap(PDFDocument(url: pdfURL)?.string)
        try doc.write(to: txtURL, ofType: "public.plain-text", for: .saveToOperation, originalContentsURL: nil)
        let plain = try String(contentsOf: txtURL, encoding: .utf8)
        for kind in DocNote.Kind.allCases {
            XCTAssertTrue(pdf.contains(kind.rawValue + " source"))
            XCTAssertTrue(plain.contains(kind.rawValue + " source"))
        }
        XCTAssertEqual(doc.textStorage.string, "Reference†‡")
    }

    func testReplaceCannotRemoveNoteReference() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        let wc = controller(doc)
        defer { wc.engine.detach() }
        let tv = try XCTUnwrap(wc.engine.activeTextView)
        tv.setNote(DocNote(kind: .footnote, text: "Keep"), range: NSRange(location: 0, length: 0))
        XCTAssertFalse(DocumentSearch.replace([NSRange(location: 0, length: 1)], with: "", in: tv))
        XCTAssertEqual(DocumentNotes.entries(in: doc.textStorage).first?.note.text, "Keep")
    }
}
