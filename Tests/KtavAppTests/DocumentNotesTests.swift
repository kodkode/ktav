import AppKit
import KtavCore
import PDFKit
import XCTest
@testable import Ktav

/// A document with its window, for the notes, outline and table-of-contents tests.
@MainActor
class DocumentToolsTestCase: XCTestCase {
    var document: KtavDocument!
    var controller: DocumentWindowController!
    private var opened: [KtavDocument] = []
    private(set) var directory: URL!

    nonisolated static let docx = "org.openxmlformats.wordprocessingml.document"

    var storage: NSTextStorage { document.textStorage }
    var editor: EditorTextView { controller.bodyTextView! }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ktav-tools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        document = KtavDocument()
        controller = try show(document)
    }

    override func tearDown() async throws {
        for d in opened {
            for wc in d.windowControllers {
                if let window = wc.window, let sheet = window.attachedSheet { window.endSheet(sheet) }
                wc.window?.orderOut(nil)
            }
            d.updateChangeCount(.changeCleared)
            d.close()
        }
        opened = []
        document = nil
        controller = nil
        try? FileManager.default.removeItem(at: directory)
        pump(0.05)
    }

    private func show(_ d: KtavDocument) throws -> DocumentWindowController {
        opened.append(d)
        d.makeWindowControllers()
        let wc = try XCTUnwrap(d.windowControllers.first as? DocumentWindowController)
        wc.window?.orderFront(nil)
        pump(0.1)
        return wc
    }

    func pump(_ seconds: TimeInterval = 0.03) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Paragraphs in the document's styles, as if opened from a file.
    func paragraph(_ text: String, _ style: String? = nil, rtl: Bool = false) -> DocParagraph {
        let s = document.styles.style(id: style) ?? document.styles.normal!
        var p = s.paragraph
        p.styleId = s.id
        p.isRTL = rtl
        var r = s.run
        r.content = .text(text)
        p.runs = text.isEmpty ? [] : [r]
        return p
    }

    func setBlocks(_ blocks: [DocBlock]) {
        var model = DocModel()
        model.styles = document.styles
        storage.setAttributedString(DocxImport.attributedString(blocks: blocks, model: model,
                                                                contentWidth: document.geometry.contentWidth))
        pump()
        document.undoManager?.removeAllActions()
        editor.setSelectedRange(NSRange(location: 0, length: 0))
    }

    func setParagraphs(_ paragraphs: [DocParagraph]) { setBlocks(paragraphs.map { .paragraph($0) }) }

    /// Ends the current event, so that the next edit is an undo step of its own.
    func undo() { pump(); document.undoManager?.undo(); pump() }
    func redo() { pump(); document.undoManager?.redo(); pump() }

    func save(_ d: KtavDocument, _ name: String = "a.docx", type: String = docx) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try d.write(to: url, ofType: type, for: .saveToOperation, originalContentsURL: nil)
        return url
    }

    /// Saves and opens the file again in a new window, which becomes the current one.
    func reopen(_ name: String = "a.docx") throws {
        try open(save(document, name))
    }

    func open(_ url: URL) throws {
        document = try KtavDocument(contentsOf: url, ofType: Self.docx)
        controller = try show(document)
    }

    func documentXML(_ url: URL, _ part: String = "word/document.xml") throws -> String {
        let zip = try XCTUnwrap(ZipReader(data: Data(contentsOf: url)))
        return String(decoding: try XCTUnwrap(zip.contents(of: part)), as: UTF8.self)
    }

    var notes: [DocumentNotes.Entry] { DocumentNotes.entries(in: storage) }
    /// The visible marks, in order.
    var marks: [String] { notes.map { storage.mutableString.substring(with: $0.range) } }

    func end(of s: String) -> NSRange { NSRange(location: NSMaxRange(storage.mutableString.range(of: s)), length: 0) }

    func attributes(at i: Int) -> [NSAttributedString.Key: Any] { storage.attributes(at: i, effectiveRange: nil) }
}

/// Footnotes and endnotes: inserting, editing, numbering, undo, saving and export.
@MainActor
final class DocumentNotesTests: DocumentToolsTestCase {

    // MARK: Ported from the GitHub version

    /// GitHub: testNotes.
    func testNotesInADocxAreRead() throws {
        setParagraphs([paragraph("First 📝 second")])
        editor.setNote(kind: .endnote, text: "Source <A>", range: end(of: "second"))
        editor.setNote(kind: .footnote, text: "הערה & test", range: end(of: "📝"))
        let url = try save(document)
        XCTAssertEqual(try documentXML(url).components(separatedBy: "Reference w:id=").count - 1, 2)
        try open(url)
        XCTAssertTrue(storage.string.hasPrefix("First 📝1 secondi"), storage.string)
        XCTAssertEqual(notes.map(\.kind), [.footnote, .endnote])
        XCTAssertEqual(notes.map(\.text), ["הערה & test", "Source <A>"])
    }

    /// GitHub: testNotesFlattenAndUndo.
    func testNotesFlattenAndUndo() throws {
        editor.setNote(kind: .endnote, text: "End body", range: NSRange(location: 0, length: 0))
        editor.setNote(kind: .footnote, text: "Foot body", range: NSRange(location: 0, length: 0))
        let flat = DocumentNotes.flattened(storage, document: document).string
        XCTAssertTrue(flat.contains("Foot body"))
        XCTAssertTrue(flat.contains("End body"))
        // GitHub's marks are "†1‡1"; Ktav 2.0 shows Word's own numbers.
        XCTAssertTrue(flat.hasPrefix("1i"), flat)
        pump()
        document.undoManager?.removeAllActions()
        editor.setNote(kind: .footnote, text: nil, range: NSRange(location: 0, length: 1))
        XCTAssertEqual(notes.count, 1)
        undo()
        XCTAssertEqual(notes.count, 2)
    }

    /// GitHub: testPDFAndPlainTextIncludeBothNoteBodies.
    func testPDFAndPlainTextIncludeBothNoteBodies() throws {
        setParagraphs([paragraph("Reference")])
        for kind in [DocNote.Kind.footnote, .endnote] {
            editor.setNote(kind: kind, text: kind.rawValue + " source", range: NSRange(location: storage.length, length: 0))
        }
        let pdfURL = directory.appendingPathComponent("a.pdf")
        document.writePDF(to: pdfURL)
        let pdf = try XCTUnwrap(PDFDocument(url: pdfURL)?.string)
        let plain = try String(contentsOf: save(document, "a.txt", type: "public.plain-text"), encoding: .utf8)
        for kind in [DocNote.Kind.footnote, .endnote] {
            XCTAssertTrue(pdf.contains(kind.rawValue + " source"), pdf)
            XCTAssertTrue(plain.contains(kind.rawValue + " source"), plain)
        }
        XCTAssertEqual(storage.string, "Reference1i")
    }

    // MARK: Numbering

    func testNotesAreNumberedInDocumentOrder() {
        setParagraphs([paragraph("one two three four")])
        editor.setNote(kind: .footnote, text: "C", range: end(of: "three"))
        pump()
        let before = NSAttributedString(attributedString: storage)
        editor.setNote(kind: .footnote, text: "A", range: end(of: "one"))
        XCTAssertEqual(storage.string, "one1 two three2 four")
        XCTAssertEqual(notes.map(\.text), ["A", "C"])
        let after = NSAttributedString(attributedString: storage)
        undo()
        XCTAssertTrue(storage.isEqual(to: before), "one undo restores the text, numbers and formatting: \(storage.string)")
        redo()
        XCTAssertTrue(storage.isEqual(to: after), "redo: \(storage.string)")

        // Endnotes have their own numbers.
        editor.setNote(kind: .endnote, text: "E", range: end(of: "two"))
        XCTAssertEqual(storage.string, "one1 twoi three2 four")
        XCTAssertEqual(notes.map(\.label), ["1", "i", "2"])
    }

    func testEveryWayOfDeletingRenumbers() {
        func fresh() {
            setParagraphs([paragraph("a b c")])
            for s in ["c", "b", "a"] { editor.setNote(kind: .footnote, text: "note " + s, range: end(of: s)) }
            pump()
            document.undoManager?.removeAllActions()
            XCTAssertEqual(storage.string, "a1 b2 c3")
        }
        let edits: [(String, () -> Void)] = [
            ("setNote", { self.editor.setNote(kind: .footnote, text: nil, range: self.notes[0].range) }),
            ("backspace", { self.editor.setSelectedRange(NSRange(location: 2, length: 0)); self.editor.deleteBackward(nil) }),
            ("forward delete", { self.editor.setSelectedRange(NSRange(location: 1, length: 0)); self.editor.deleteForward(nil) }),
            ("type over", { self.editor.setSelectedRange(NSRange(location: 1, length: 1))
                self.editor.insertText("", replacementRange: NSRange(location: 1, length: 1)) }),
        ]
        for (name, edit) in edits {
            fresh()
            edit()
            XCTAssertEqual(storage.string, "a b1 c2", name)
            XCTAssertEqual(notes.map(\.text), ["note b", "note c"], name)
            undo()
            XCTAssertEqual(storage.string, "a1 b2 c3", "undo: \(name)")
            XCTAssertEqual(notes.map(\.text), ["note a", "note b", "note c"], "undo: \(name)")
            redo()
            XCTAssertEqual(storage.string, "a b1 c2", "redo: \(name)")
        }
    }

    /// Every page has a text view of its own; the numbers go on across them.
    func testDeletingOnOnePageRenumbersTheNext() throws {
        setParagraphs([paragraph("First page"), paragraph("\u{c}"), paragraph("Second page")])
        editor.setNote(kind: .footnote, text: "B", range: end(of: "Second"))
        editor.setNote(kind: .footnote, text: "A", range: end(of: "First"))
        pump(0.3)
        let views = controller.engine.textViews
        XCTAssertEqual(views.count, 2)
        XCTAssertEqual(marks, ["1", "2"])
        let before = NSAttributedString(attributedString: storage)

        controller.window?.makeFirstResponder(views[0])
        views[0].setSelectedRange(NSRange(location: NSMaxRange(notes[0].range), length: 0))
        views[0].deleteBackward(nil)
        XCTAssertEqual(storage.string, "First page\n\u{c}\nSecond1 page")
        XCTAssertEqual(notes.map(\.text), ["B"])
        undo()
        XCTAssertTrue(storage.isEqual(to: before), storage.string)

        // From the second page's view: a note there, then its removal on the first page's.
        let second = controller.engine.textViews[1]
        controller.window?.makeFirstResponder(second)
        second.setNote(kind: .footnote, text: "C", range: NSRange(location: storage.length, length: 0))
        XCTAssertEqual(marks, ["1", "2", "3"])
        undo()
        XCTAssertTrue(storage.isEqual(to: before), storage.string)
    }

    func testNumbersOfSeveralDigitsAreOneUnit() {
        setParagraphs([paragraph((1...12).map { "w\($0)x" }.joined(separator: " "))])
        for i in 1...12 { editor.setNote(kind: .footnote, text: "n\(i)", range: end(of: "w\(i)x")) }
        XCTAssertEqual(marks, (1...12).map(String.init))
        let mark = notes[11].range
        XCTAssertEqual(mark.length, 2)
        editor.setSelectedRange(NSRange(location: mark.location, length: 0))
        editor.moveRight(nil)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: NSMaxRange(mark), length: 0), "the caret steps over the number")
        editor.moveLeft(nil)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: mark.location, length: 0))
        editor.moveRightAndModifySelection(nil)
        XCTAssertEqual(editor.selectedRange(), mark)
        editor.setSelectedRange(NSRange(location: NSMaxRange(mark), length: 0))
        editor.deleteBackward(nil)
        XCTAssertEqual(notes.count, 11, "backspace removes the whole mark")
        XCTAssertTrue(storage.string.hasSuffix("w12x"))
        pump()
        editor.setNote(kind: .footnote, text: nil, range: notes[0].range)
        XCTAssertEqual(marks, (1...10).map(String.init), "10 and 11 became 9 and 10")
        undo()
        XCTAssertEqual(marks, (1...11).map(String.init))
    }

    func testPastedCopyIsANoteOfItsOwn() throws {
        setParagraphs([paragraph("one two")])
        editor.setNote(kind: .footnote, text: "A", range: end(of: "one"))
        let copy = storage.attributedSubstring(from: NSRange(location: 0, length: 4))   // "one1"
        pump()
        editor.setSelectedRange(notes[0].range)
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        editor.pasteKtavText(storage.attributedSubstring(from: notes[0].range))
        XCTAssertEqual(storage.string, "one12 two")
        XCTAssertEqual(notes.count, 2, "a copy next to its original doesn't merge with it")
        undo()
        XCTAssertEqual(storage.string, "one1 two")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.pasteKtavText(copy)
        XCTAssertEqual(storage.string, "one1one2 two")
        try reopen()
        XCTAssertEqual(storage.string, "one1one2 two")
        XCTAssertEqual(notes.map(\.text), ["A", "A"])
    }

    // MARK: Around the mark

    func testMarkLooksLikeAnImportedOneAndTextAfterItDoesNot() throws {
        setParagraphs([paragraph("Bold text", "Heading1")])
        let plain = attributes(at: 0)
        editor.setNote(kind: .footnote, text: "n", range: end(of: "Bold"))
        let mark = attributes(at: 4)
        XCTAssertEqual(mark[.superscript] as? Int, 1)
        XCTAssertEqual(mark[.toolTip] as? String, "n")
        XCTAssertLessThan(try XCTUnwrap(mark[.font] as? NSFont).pointSize, try XCTUnwrap(plain[.font] as? NSFont).pointSize)
        for k in EditorTextView.paragraphKeys { XCTAssertEqual(mark[k] as? NSObject, plain[k] as? NSObject, k.rawValue) }

        editor.insertText("X", replacementRange: editor.selectedRange())
        // The same after the caret comes back to the mark.
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.insertText("Y", replacementRange: editor.selectedRange())
        XCTAssertEqual(storage.string, "Bold1YX text")
        for i in [5, 6] {
            XCTAssertTrue((attributes(at: i) as NSDictionary).isEqual(plain), "\(i): \(attributes(at: i))")
        }
        editor.setNote(kind: .footnote, text: nil, range: notes[0].range)
        XCTAssertEqual(storage.string, "BoldYX text")
        editor.insertText("Z", replacementRange: editor.selectedRange())
        XCTAssertTrue((attributes(at: 4) as NSDictionary).isEqual(plain), "typing where a note was deleted")
    }

    func testNotesStayOutOfHeadersAndFooters() throws {
        setParagraphs([paragraph("Body")])
        editor.setNote(kind: .footnote, text: "n", range: end(of: "Body"))
        let copy = NSAttributedString(attributedString: storage)
        controller.engine.beginHeaderFooterEditing(.header, pageIndex: 0)
        let header = try XCTUnwrap(controller.engine.headerFooterEditorView)
        header.setNote(kind: .footnote, text: "no", range: NSRange(location: 0, length: 0))
        XCTAssertEqual(DocumentNotes.entries(in: try XCTUnwrap(header.textStorage)).count, 0)
        header.pasteKtavText(copy)
        XCTAssertTrue(try XCTUnwrap(header.textStorage).string.hasPrefix("Body"))
        XCTAssertFalse(try XCTUnwrap(header.textStorage).string.contains("1"), "the mark is left out with its note")
        XCTAssertEqual(notes.count, 1)
    }

    // MARK: Editing

    /// A bold word, a link and a picture in two paragraphs.
    private func insertRichNote() throws {
        var bold = DocRun("bold"); bold.bold = true
        var link = DocRun("site"); link.link = "https://example.com/"
        let png = try XCTUnwrap(NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
            .tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
        let picture = DocRun(image: DocImage(data: png, fileExtension: "png", widthPoints: 8, heightPoints: 8))
        let first = DocParagraph(runs: [DocRun(" See "), bold, DocRun(" and "), link, DocRun(".")])
        let second = DocParagraph(runs: [DocRun("Second "), picture, DocRun(" end")])
        var body = paragraph("Text")
        body.runs.append(DocRun(note: DocNote(kind: .footnote, blocks: [.paragraph(first), .paragraph(second)])))
        setParagraphs([body])
        XCTAssertEqual(notes.map(\.text), ["See bold and site.\nSecond  end"])
    }

    private func value(_ key: NSAttributedString.Key, of s: String) -> Any? {
        let content = notes[0].attribute.content
        return content.attribute(key, at: (content.string as NSString).range(of: s).location, effectiveRange: nil)
    }

    private func isBold(_ s: String) -> Bool {
        (value(.font, of: s) as? NSFont).map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } ?? false
    }

    func testSettingTheSameTextChangesNothing() throws {
        try insertRichNote()
        let old = notes[0].attribute
        editor.setNote(kind: .footnote, text: notes[0].text, range: notes[0].range)
        XCTAssertTrue(notes[0].attribute === old)
        XCTAssertFalse(document.undoManager?.canUndo ?? false)
    }

    func testChangingTheTextKeepsTheRestOfARichNote() throws {
        try insertRichNote()
        let old = notes[0].attribute
        editor.setNote(kind: .footnote, text: "See bold or site.\nSecond  end, longer", range: notes[0].range)
        XCTAssertEqual(notes[0].text, "See bold or site.\nSecond  end, longer")
        XCTAssertEqual(notes[0].attribute.content.string, " See bold or site.\nSecond \u{FFFC} end, longer")
        XCTAssertTrue(isBold("bold"))
        XCTAssertFalse(isBold("or "))
        XCTAssertNotNil(value(.link, of: "site"))
        XCTAssertNil(value(.link, of: "or "))
        XCTAssertNotNil(value(.attachment, of: "\u{FFFC}"), "the picture stays")
        XCTAssertEqual(storage.string, "Text1")
        undo()
        XCTAssertTrue(notes[0].attribute === old)
        redo()
        try reopen()
        XCTAssertEqual(notes[0].text, "See bold or site.\nSecond  end, longer")
        XCTAssertTrue(isBold("bold"))
        XCTAssertNotNil(value(.attachment, of: "\u{FFFC}"))
    }

    func testEditedTextIsExactlyTheNewText() throws {
        try insertRichNote()
        let content = notes[0].attribute.content
        for text in ["x", "See", "bold", "😀", "See 😀 bold and site.", "a\nb\nc", "See bold and site.Second  end", "See\nbold and site.\nSecond  end",
                     "New See bold and site.\nSecond  end", "שלום bold and site", "site and bold See.\nend Second"] {
            let edited = DocumentNotes.edited(content, to: text, kind: .footnote, document: document)
            XCTAssertEqual(DocumentNotes.plainText(of: edited), text)
            XCTAssertTrue(edited.string.contains("\u{FFFC}"), text)
            let ns = edited.string as NSString
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, _, r, _ in
                var whole = NSRange()
                _ = edited.attribute(.paragraphStyle, at: r.location, longestEffectiveRange: &whole, in: r)
                XCTAssertEqual(whole, r, "one paragraph style per paragraph: \(text)")
            }
        }
    }

    func testSheetEditsTheFormattedText() throws {
        try insertRichNote()
        let old = notes[0].attribute
        // Not touched: nothing changes, not even the object.
        let untouched = NoteSheet(editor: editor, kind: .footnote, existing: notes[0])
        XCTAssertTrue(untouched.commit())
        XCTAssertTrue(notes[0].attribute === old)

        let sheet = NoteSheet(editor: editor, kind: .footnote, existing: notes[0])
        sheet.textView.insertText("!", replacementRange: NSRange(location: (sheet.textView.string as NSString).range(of: "bold").location + 4, length: 0))
        XCTAssertTrue(sheet.commit())
        XCTAssertEqual(notes[0].text, "See bold! and site.\nSecond  end")
        XCTAssertTrue(isBold("bold"))
        XCTAssertNotNil(value(.link, of: "site"))
        XCTAssertNotNil(value(.attachment, of: "\u{FFFC}"))

        let delete = NoteSheet(editor: editor, kind: .footnote, existing: notes[0])
        delete.deletePressed(nil)
        XCTAssertEqual(storage.string, "Text")
    }

    func testSheetInsertsANewNote() throws {
        setParagraphs([paragraph("Text here")])
        editor.setSelectedRange(NSRange(location: 0, length: 4))
        editor.showNote(.endnote)
        pump(0.1)
        let window = try XCTUnwrap(controller.window?.attachedSheet)
        window.contentView?.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> NSTextView? { v as? NSTextView ?? v.subviews.lazy.compactMap(find).first }
        let box = try XCTUnwrap(window.contentView.flatMap(find)), clip = try XCTUnwrap(box.enclosingScrollView?.contentView)
        XCTAssertEqual(box.frame.width, clip.bounds.width, accuracy: 0.5, "the scroll bar covers the ends of the lines")
        XCTAssertEqual(clip.bounds.minX, 0, accuracy: 0.5)
        controller.window?.attachedSheet.map { controller.window?.endSheet($0) }
        pump(0.1)
        let sheet = NoteSheet(editor: editor, kind: .endnote, existing: nil)
        XCTAssertFalse(sheet.commit(), "an empty note isn't inserted")
        sheet.textView.insertText("מקור", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(sheet.commit())
        XCTAssertEqual(storage.string, "Texti here", "after the selection, which stays")
        XCTAssertEqual(notes.map(\.text), ["מקור"])
    }

    // MARK: Files

    func testNewNotesAreNativeWordNotes() throws {
        setParagraphs([paragraph("Alpha beta")])
        editor.setNote(kind: .footnote, text: "Foot one\nFoot two", range: end(of: "Alpha"))
        editor.setNote(kind: .endnote, text: "הערת סיום", range: end(of: "beta"))
        let url = try save(document)
        XCTAssertTrue(try documentXML(url).contains("<w:footnoteReference"))
        XCTAssertTrue(try documentXML(url).contains("<w:endnoteReference"))
        let footnotes = try documentXML(url, "word/footnotes.xml")
        XCTAssertTrue(footnotes.contains("Foot one"))
        XCTAssertTrue(try documentXML(url, "word/endnotes.xml").contains("<w:bidi/>"), "a Hebrew note is right-to-left")
        try open(url)
        XCTAssertEqual(storage.string, "Alpha1 betai")
        XCTAssertEqual(notes.map(\.text), ["Foot one\nFoot two", "הערת סיום"])
        XCTAssertEqual(notes[0].attribute.content.attribute(.ktavStyle, at: 1, effectiveRange: nil) as? String, "FootnoteText")
        XCTAssertEqual(try documentXML(save(document, "b.docx"), "word/footnotes.xml"), footnotes, "saving again writes the same")
    }

    func testFlattenedKeepsTheDocumentAndPlainFormatsGetTheNotes() throws {
        var section = paragraph("Second")
        section.bookmarks = ["mark"]
        section.shadingHex = "FFEE00"
        try insertRichNote()
        let note = notes[0].attribute
        setBlocks([.paragraph(paragraph("Title", "Heading1")), .paragraph(section),
                   .table(DocTable(numberOfColumns: 1, cells: [DocTableCell(row: 0, column: 0, paragraphs: [paragraph("cell")])])),
                   .paragraph(paragraph("Last", "Heading1"))])
        editor.setNote(kind: .footnote, content: note.content, range: end(of: "Last"))
        editor.setNote(kind: .footnote, text: "In the cell", range: end(of: "cell"))
        let flat = DocumentNotes.flattened(storage, document: document)
        XCTAssertTrue(flat.string.hasPrefix(storage.string))
        let at = (flat.string as NSString).range(of: "Second").location
        XCTAssertEqual((flat.attribute(.ktavParagraphExtras, at: at, effectiveRange: nil) as? KtavParagraphExtras)?.bookmarks, ["mark"])
        let tail = NSRange(location: storage.length, length: flat.length - storage.length)
        let text = (flat.string as NSString).substring(with: tail)
        XCTAssertTrue(text.contains(L("Footnotes") + "\n1. In the cell\n2. See bold and site.\nSecond "), text)
        XCTAssertFalse(text.contains(L("Endnotes")))
        // Nothing of the heading, the table or the notes themselves in what is added.
        XCTAssertEqual(DocumentHeading.scan(flat, styles: document.styles).map(\.title), ["Title", "Last2"], "the number is text in the copy")
        XCTAssertEqual(DocumentNotes.entries(in: flat).count, 0)
        flat.enumerateAttribute(.paragraphStyle, in: NSRange(location: tail.location + 1, length: tail.length - 1), options: []) { v, _, _ in
            XCTAssertEqual((v as? NSParagraphStyle)?.textBlocks.count, 0)
        }
        XCTAssertEqual(DocumentNotes.entries(in: storage).count, 2, "the document itself isn't changed")

        for (name, type) in [("a.rtf", "public.rtf"), ("a.html", "public.html"), ("a.odt", "org.oasis-open.opendocument.text"), ("a.rtfd", "com.apple.rtfd")] {
            let url = try save(document, name, type: type)
            let read = try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
            XCTAssertTrue(read.contains("In the cell"), "\(name): \(read)")
            XCTAssertTrue(read.contains("See bold and site."), name)
        }
    }

    func testTextWithoutNotesIsNotChangedByFlattening() {
        setParagraphs([paragraph("No notes")])
        XCTAssertTrue(DocumentNotes.flattened(storage, document: document) === storage)
    }
}
