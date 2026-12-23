import AppKit
import KtavCore
import XCTest
@testable import Ktav

/// Document templates and the template gallery.
@MainActor
final class TemplateTests: XCTestCase {

    private var opened: [KtavDocument] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
    }

    override func tearDown() async throws {
        for d in opened {
            d.updateChangeCount(.changeCleared)
            for wc in d.windowControllers { wc.window?.orderOut(nil) }
            d.close()
        }
        opened = []
        pump(0.05)
    }

    private func pump(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: - Gallery

    private func cards(_ gallery: TemplateGallery) throws -> [NSButton] {
        let content = try XCTUnwrap(gallery.window?.contentView)
        content.layoutSubtreeIfNeeded()
        return content.subviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
            .compactMap { $0 as? NSButton }.filter { $0.image != nil }
    }

    func testGallerySelection() throws {
        let gallery = TemplateGallery()
        let cards = try cards(gallery)
        XCTAssertEqual(cards.count, DocumentTemplate.allCases.count)
        for card in cards {
            card.performClick(nil)
            XCTAssertEqual(gallery.selected.rawValue, card.tag)
            XCTAssertEqual(cards.filter { $0.state == .on }.count, 1)
        }
        // Clicking the chosen card again keeps it chosen.
        cards.last?.performClick(nil)
        XCTAssertEqual(cards.last?.state, .on)
    }

    func testGalleryKeyboardAndAccessibility() throws {
        let gallery = TemplateGallery()
        let window = try XCTUnwrap(gallery.window)
        let cards = try cards(gallery)
        var created: [DocumentTemplate] = []
        gallery.present { created.append($0) }
        XCTAssertTrue(window.isVisible)

        func key(_ characters: String, _ code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        }
        let next = isHebrewUI ? UInt16(123) : 124
        cards[0].keyDown(with: try key("", next))
        XCTAssertEqual(gallery.selected, .meeting)
        XCTAssertTrue(window.firstResponder === cards[1])
        for (i, card) in cards.enumerated() {
            XCTAssertEqual(card.accessibilityLabel(), DocumentTemplate.allCases[i].title)
            XCTAssertEqual(card.accessibilityRole(), .radioButton)
            XCTAssertEqual(card.accessibilityValue() as? Int, i == 1 ? 1 : 0)
            XCTAssertTrue(window.contentView!.bounds.contains(card.convert(card.bounds, to: nil)))
        }
        XCTAssertTrue(window.performKeyEquivalent(with: try key("\u{1b}", 53)))
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(created, [], "Esc cancels")
        gallery.present { created.append($0) }
        XCTAssertTrue(window.performKeyEquivalent(with: try key("\r", 36)))
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(created, [.meeting], "Return creates")
    }

    // MARK: - Texts

    private func headings(_ text: NSAttributedString) -> [String] {
        var result: [String] = []
        let ns = text.string as NSString
        var p = 0
        while p < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: p, length: 0))
            let ps = text.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle
            if text.attribute(.ktavStyle, at: r.location, effectiveRange: nil) as? String == "Heading1", ps?.headerLevel == 1 {
                result.append(ns.substring(with: r).trimmingCharacters(in: .newlines))
            }
            p = NSMaxRange(r)
        }
        return result
    }

    func testTemplateHeadings() {
        XCTAssertEqual(headings(DocumentTemplate.report.makeText()), [L("Summary"), L("Findings"), L("Recommendations")])
        XCTAssertEqual(headings(DocumentTemplate.report.makeText()).count, 3)
        XCTAssertEqual(headings(DocumentTemplate.meeting.makeText()).count, 3)
        XCTAssertEqual(headings(DocumentTemplate.letter.makeText()).count, 0)
    }

    func testTemplatesSurviveDocxAndShowTheirStyles() throws {
        for template in DocumentTemplate.allCases {
            for rtl in [false, true] {
                let doc = KtavDocument()
                opened.append(doc)
                template.fill(doc, rightToLeft: rtl)
                doc.makeWindowControllers()
                let what = "\(template) rtl \(rtl)"

                let url = FileManager.default.temporaryDirectory.appendingPathComponent("ktav-template-\(UUID().uuidString).docx")
                defer { try? FileManager.default.removeItem(at: url) }
                try doc.write(to: url, ofType: KtavFileFormat.docxUTI, for: .saveToOperation, originalContentsURL: nil)
                let again = try KtavDocument(contentsOf: url, ofType: KtavFileFormat.docxUTI)
                opened.append(again)
                XCTAssertEqual(again.textStorage.string, doc.textStorage.string, what)
                XCTAssertEqual(headings(again.textStorage), headings(doc.textStorage), what)
                XCTAssertTrue(again.styles.style(id: "Heading1")?.headingLevel == 1, what)

                for text in [doc.textStorage, again.textStorage] {
                    text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length), options: []) { value, _, _ in
                        let ps = value as? NSParagraphStyle
                        XCTAssertEqual(ps?.baseWritingDirection, rtl ? .rightToLeft : .leftToRight, what)
                        XCTAssertEqual(ps?.alignment, .natural, what)   // the start edge, as 2.0 stores it
                    }
                }

                // The styles gallery follows the caret, and typing at the end is Normal text.
                let editor = try XCTUnwrap((doc.windowControllers.first as? DocumentWindowController)?.engine.textViews.first)
                if let heading = headings(doc.textStorage).first {
                    editor.setSelectedRange(NSRange(location: doc.textStorage.mutableString.range(of: heading).location, length: 0))
                    XCTAssertEqual(editor.formattingState().styleId, "Heading1", what)
                }
                editor.setSelectedRange(NSRange(location: doc.textStorage.length, length: 0))
                XCTAssertEqual(editor.formattingState().styleId, "Normal", what)
            }
        }
    }

    func testCreateDocument() throws {
        let delegate = AppDelegate()
        let doc = try XCTUnwrap(delegate.createDocument(from: .meeting))
        opened.append(doc)
        XCTAssertEqual(doc.windowControllers.count, 1)
        XCTAssertTrue(doc.isDocumentEdited)
        XCTAssertEqual(doc.fileType, KtavFileFormat.docxUTI)
        XCTAssertNil(doc.fileURL)
        XCTAssertTrue(NSDocumentController.shared.documents.contains(doc))
        XCTAssertTrue(doc.textStorage.string.hasPrefix(L("Meeting Notes") + "\n"))
        // The caret is in the title: the ribbon shows its style, and typing there continues it.
        pump(0.3)
        let editor = try XCTUnwrap((doc.windowControllers.first as? DocumentWindowController)?.engine.textViews.first)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.formattingState().styleId, "Title")
        XCTAssertEqual(editor.typingAttributes[.font] as? NSFont, doc.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        editor.insertText("X", replacementRange: editor.selectedRange())
        XCTAssertEqual(doc.textStorage.attribute(.ktavStyle, at: 0, effectiveRange: nil) as? String, "Title")
        XCTAssertEqual(doc.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
                       doc.textStorage.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)
    }
}
