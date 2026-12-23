import AppKit
import XCTest
@testable import Ktav

/// Pastes a long text into a new document in the real editor (document, window, page engine and
/// text views), types a character in a few places and checks that all the text is still there
/// and laid out on the right number of pages.
@MainActor
final class PasteAndTypeTests: XCTestCase {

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

    // MARK: Tests

    func testPastePlainTextThenType() throws {
        try pasteAndType { pb, text in pb.setString(text, forType: .string) }
    }

    func testPasteRTFThenType() throws {
        try pasteAndType { pb, text in
            let rich = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 12)!])
            let rtf = try XCTUnwrap(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]))
            pb.setData(rtf, forType: .rtf)
            pb.setString(text, forType: .string)
        }
    }

    func testPasteHTMLThenType() throws {
        try pasteAndType { pb, text in
            let paragraphs = text.components(separatedBy: "\n").map { "<p>\($0)</p>" }.joined(separator: "\n")
            let html = "<html><body style=\"font-family: Helvetica; font-size: 12pt\">\(paragraphs)</body></html>"
            pb.setString(html, forType: .html)
            pb.setString(text, forType: .string)
        }
    }

    // MARK: Helpers

    private var engine: PagedTextEngine { controller.engine }
    private var storage: NSTextStorage { document.textStorage }

    /// ~3,200 words in paragraphs of 40–120 words.
    static func sampleText(words: Int = 3_200) -> String {
        let vocabulary = ["the", "quick", "brown", "fox", "jumps", "over", "lazy", "dog", "while", "writers",
                          "document", "paragraph", "editor", "pages", "layout", "simple", "text", "keeps",
                          "growing", "and", "again", "with", "every", "sentence", "we", "add", "more"]
        var paragraphs: [String] = []
        var count = 0
        var seed: UInt64 = 42
        func next() -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33)
        }
        while count < words {
            let n = min(words - count, 40 + next() % 80)
            var p: [String] = []
            for i in 0..<n {
                var w = vocabulary[next() % vocabulary.count]
                if i == 0 { w = w.prefix(1).uppercased() + w.dropFirst() }
                p.append(w)
            }
            paragraphs.append(p.joined(separator: " ") + ".")
            count += n
        }
        return paragraphs.joined(separator: "\n")
    }

    private func pasteAndType(fill: (NSPasteboard, String) throws -> Void) throws {
        let text = Self.sampleText()
        let tv = try XCTUnwrap(engine.textViews.first)
        controller.window?.makeFirstResponder(tv)

        let pb = NSPasteboard(name: NSPasteboard.Name("app.ktav.tests.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        try fill(pb, text)
        XCTAssertTrue(tv.readSelection(from: pb), "paste failed")
        waitForLayout()

        let words = wordCount(storage.string)
        XCTAssertGreaterThan(words, 3_100, "pasted text is missing words")
        let lengthAfterPaste = storage.length
        let pagesAfterPaste = engine.pageCount
        try checkLayout(context: "after paste")

        // Type one character at the start, in the middle, near the end and at the end.
        for fraction in [0.0, 0.5, 0.9, 1.0] {
            let location = Int(Double(storage.length) * fraction)
            let target = try XCTUnwrap(engine.textViews.first)
            target.setSelectedRange(NSRange(location: location, length: 0))
            let view = engine.activeTextView ?? target
            controller.window?.makeFirstResponder(view)
            type("x", into: view)
            waitForLayout()
            try checkLayout(context: "after typing at \(Int(fraction * 100))%")
        }

        XCTAssertEqual(storage.length, lengthAfterPaste + 4, "text was lost while typing")
        XCTAssertEqual(wordCount(storage.string), words, accuracy: 4)
        XCTAssertEqual(engine.pageCount, pagesAfterPaste, accuracy: 1, "page count changed while typing")

        // Delete one word (select it and press Delete) at the start, in the middle and near the end.
        for fraction in [0.0, 0.5, 0.9] {
            let ns = storage.string as NSString
            var location = Int(Double(ns.length) * fraction)
            while location < ns.length, !CharacterSet.letters.contains(Unicode.Scalar(ns.character(at: location))!) { location += 1 }
            let word = try XCTUnwrap(engine.textViews.first).selectionRange(forProposedRange: NSRange(location: location, length: 0),
                                                                            granularity: .selectByWord)
            let before = wordCount(storage.string)
            let target = try XCTUnwrap(engine.textViews.first)
            target.setSelectedRange(word)
            let view = engine.activeTextView ?? target
            controller.window?.makeFirstResponder(view)
            view.deleteBackward(nil)
            waitForLayout()
            XCTAssertEqual(wordCount(storage.string), before - 1, "deleting a word at \(Int(fraction * 100))%")
            try checkLayout(context: "after deleting a word at \(Int(fraction * 100))%")
        }
        XCTAssertEqual(engine.pageCount, pagesAfterPaste, accuracy: 1, "page count changed while deleting")
    }

    /// Every glyph sits in a page, and the number of pages matches the text's height.
    private func checkLayout(context: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let lm = engine.layoutManager
        let glyphs = lm.numberOfGlyphs
        XCTAssertEqual(lm.firstUnlaidCharacterIndex(), storage.length, "layout incomplete \(context)", file: file, line: line)
        var placed = 0
        var usedHeight: CGFloat = 0
        for c in lm.textContainers {
            let r = lm.glyphRange(for: c)
            placed = max(placed, NSMaxRange(r))
            usedHeight += lm.usedRect(for: c).height
        }
        // Each page's text view shows that page's container, at that page's place.
        XCTAssertEqual(engine.textViews.count, lm.textContainers.count, "views and containers differ \(context)", file: file, line: line)
        for (i, tv) in engine.textViews.enumerated() where i < lm.textContainers.count {
            XCTAssertTrue(tv.textContainer === lm.textContainers[i], "page \(i + 1) shows another page's text \(context)", file: file, line: line)
            let r = engine.textRect(forPage: i)
            XCTAssertEqual(tv.frame.minY, r.minY, accuracy: 1, "page \(i + 1) is misplaced \(context)", file: file, line: line)
            XCTAssertTrue(tv.superview === engine.canvas, "page \(i + 1) isn't on the canvas \(context)", file: file, line: line)
        }
        XCTAssertEqual(placed, glyphs, "only \(placed) of \(glyphs) glyphs are on a page \(context)", file: file, line: line)

        // An independent estimate: the text laid out in one endless column.
        let column = NSLayoutManager()
        column.usesFontLeading = true
        let copy = NSTextStorage(attributedString: storage)
        copy.addLayoutManager(column)
        let container = NSTextContainer(size: NSSize(width: engine.contentSize.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        column.addTextContainer(container)
        column.ensureLayout(for: container)
        let height = column.usedRect(for: container).height
        let expected = Int(ceil(height / engine.contentSize.height))
        XCTAssertEqual(engine.pageCount, expected, accuracy: max(1, expected / 10),
                       "\(engine.pageCount) pages for text \(Int(height)) pt tall (\(expected) expected) \(context)",
                       file: file, line: line)
        XCTAssertGreaterThanOrEqual(usedHeight, height * 0.9, "pages show less text than there is \(context)",
                                    file: file, line: line)
    }

    private func type(_ s: String, into view: NSTextView) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                     characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 7)!
        view.keyDown(with: event)
    }

    /// Runs the main run loop until background layout (and the page bookkeeping it schedules) settles.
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
        s.split(whereSeparator: { $0.isWhitespace }).count
    }
}
