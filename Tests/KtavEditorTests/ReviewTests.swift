import AppKit
import XCTest
import KtavCore
@testable import Ktav

final class ReviewTests: XCTestCase {
    func testParagraphComparison() {
        XCTAssertEqual(ReviewBook.compare("A\r\nB", "A\nB"), L("No text changes"))
        XCTAssertEqual(ReviewBook.compare("A\nשלום\nA", "A\n😊\nA"), "− 2  שלום\n+ 2  😊")
        XCTAssertEqual(ReviewBook.compare("A\nA", "A\nA\nB"), "+ 3  B")
        XCTAssertEqual(ReviewBook.compare("A\nB", "A"), "− 2  B")
        let long = Array(repeating: "a", count: 1600).joined(separator: "\n")
        XCTAssertTrue(ReviewBook.compare(long, "b").hasSuffix("+ 1  b"))
    }

    func testRejectUndoAndAccept() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        let original = NSAttributedString(string: "שלום", attributes: [.font: NSFont.boldSystemFont(ofSize: 21)])
        doc.textStorage.setAttributedString(original)
        let wc = DocumentWindowController(document: doc)
        doc.addWindowController(wc)
        defer { wc.engine.detach() }
        let editor = wc.engine.textViews[0]
        wc.window?.makeFirstResponder(editor)
        wc.startTracking(nil)
        editor.insertText("😊", replacementRange: NSRange(location: 0, length: 4))
        wc.startTracking(nil)
        let undo = try XCTUnwrap(editor.undoManager)
        undo.removeAllActions()
        undo.beginUndoGrouping()
        XCTAssertTrue(wc.finishTracking(reject: true))
        undo.endUndoGrouping()
        XCTAssertEqual(doc.textStorage.string, original.string)
        XCTAssertEqual((doc.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 21)
        undo.undo()
        XCTAssertEqual(doc.textStorage.string, "😊")
        wc.startTracking(nil)
        editor.insertText("!", replacementRange: NSRange(location: 2, length: 0))
        XCTAssertTrue(wc.finishTracking(reject: false))
        XCTAssertNil(doc.reviewBase)
        XCTAssertEqual(doc.textStorage.string, "😊!")
        XCTAssertEqual(doc.review.revisions.last?.text, "😊!")
    }

    func testReviewRoundTripAndDocumentPrivacy() throws {
        _ = NSApplication.shared
        let doc = KtavDocument()
        doc.textStorage.setAttributedString(NSAttributedString(string: "Public"))
        doc.review.comments.append(.init(quote: "Public", body: "PrivateComment", resolved: true))
        doc.review.checkpoint("PrivateDraft")
        doc.review.checkpoint("PrivateDraft")
        let saved = try JSONEncoder().encode(doc.review)
        let restored = try JSONDecoder().decode(ReviewBook.self, from: saved)
        XCTAssertEqual(restored.comments.first?.resolved, true)
        XCTAssertEqual(restored.revisions.count, 1)
        XCTAssertEqual(restored.revisions.first?.text, "PrivateDraft")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: url) }
        try doc.write(to: url, ofType: KtavFileFormat.docxUTI, for: .saveOperation, originalContentsURL: nil)
        let zip = try XCTUnwrap(ZipReader(data: Data(contentsOf: url)))
        let xml = String(decoding: try XCTUnwrap(zip.contents(of: "word/document.xml")), as: UTF8.self)
        XCTAssertTrue(xml.contains("Public"))
        XCTAssertFalse(xml.contains("Private"))
        XCTAssertNil(zip.contents(of: "word/comments.xml"))
    }
}
