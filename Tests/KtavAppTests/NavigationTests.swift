import AppKit
import KtavCore
import XCTest
@testable import Ktav

/// The navigation sidebar and its search and replace (from the GitHub 1.0 line).
@MainActor
final class NavigationTests: XCTestCase {
    private var document: KtavDocument!
    private var controller: DocumentWindowController!

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        document = KtavDocument()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? DocumentWindowController
        XCTAssertNotNil(controller)
    }

    override func tearDown() async throws {
        document?.updateChangeCount(.changeCleared)
        document?.close()
        document = nil
        controller = nil
    }

    private func setText(_ text: String, _ extra: [NSAttributedString.Key: Any] = [:]) {
        let attrs = TextDefaults.typingAttributes().merging(extra) { $1 }
        document.textStorage.setAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    func testSearchReplaceUndo() throws {
        let original = "📝 שלום שלום־בית שלום Hello HELLO helloWorld"
        setText(original, [.foregroundColor: NSColor.red])
        let editor = try XCTUnwrap(controller.engine.activeTextView)
        let text = document.textStorage
        let matches = DocumentSearch.matches("שלום", in: text, matchCase: false, whole: true)
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(DocumentSearch.matches("hello", in: text, matchCase: false, whole: true).count, 2)
        XCTAssertEqual(DocumentSearch.matches("Hello", in: text, matchCase: true, whole: true).count, 1)
        let undo = try XCTUnwrap(editor.undoManager)
        undo.removeAllActions()
        undo.beginUndoGrouping()
        XCTAssertTrue(DocumentSearch.replace(matches, with: "היי", in: editor))
        undo.endUndoGrouping()
        XCTAssertEqual(text.string, "📝 היי שלום־בית היי Hello HELLO helloWorld")
        XCTAssertEqual(text.attribute(.foregroundColor, at: matches[0].location, effectiveRange: nil) as? NSColor, .red)
        undo.undo()
        XCTAssertEqual(text.string, original)
    }

    func testReplaceCannotRemoveNoteReference() throws {
        setText("Text")
        let editor = try XCTUnwrap(controller.engine.activeTextView)
        editor.setNote(kind: .footnote, text: "Keep", range: NSRange(location: 0, length: 0))
        XCTAssertFalse(DocumentSearch.replace([NSRange(location: 0, length: 1)], with: "", in: editor))
        XCTAssertEqual(DocumentNotes.entries(in: document.textStorage).first?.text, "Keep")
    }

    /// 2.0's note marks are plain numbers in the text: a search for "1" doesn't stop at them, and
    /// they don't glue themselves to the word before.
    func testNoteNumbersAreNotSearchText() throws {
        setText("Chapter 1 and 1 more")
        let editor = try XCTUnwrap(controller.engine.activeTextView)
        editor.setNote(kind: .footnote, text: "Keep", range: NSRange(location: 7, length: 0))
        let text = document.textStorage
        XCTAssertEqual(text.string, "Chapter1 1 and 1 more")
        XCTAssertEqual(DocumentSearch.matches("chapter", in: text, matchCase: false, whole: true).count, 1)
        controller.searchDocument(nil)
        controller.navigation.query.stringValue = "1"
        controller.navigation.replacement.stringValue = "2"
        controller.navigation.reload()
        XCTAssertEqual(controller.navigation.titles.count, 2)
        controller.navigation.replaceAll.performClick(nil)
        XCTAssertEqual(text.string, "Chapter1 2 and 2 more")
        XCTAssertEqual(DocumentNotes.entries(in: text).first?.text, "Keep")
    }

    /// No two commands share a shortcut (hidden alternates of one command aside).
    func testMenuShortcutsAreUnique() {
        func items(_ m: NSMenu) -> [NSMenuItem] { m.items + m.items.compactMap(\.submenu).flatMap(items) }
        var seen: [String: String] = [:]
        for item in items(MainMenu.build()) where !item.keyEquivalent.isEmpty {
            var flags = item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
            let key = item.keyEquivalent.lowercased()
            if key != item.keyEquivalent { flags.insert(.shift) }
            let id = "\(flags.rawValue) \(key)"
            if let other = seen[id], other != item.title { XCTFail("\(item.title) and \(other) share a shortcut") }
            seen[id] = item.title
        }
    }

    func testSidebarSectionsAndLayout() throws {
        let nav = controller.navigation
        let heading = document.styles.heading(1) ?? WordStyles.builtIn(bodyFont: "Arial", bodySize: 11).heading(1)
        setText("Chapter One\nchapter text\nתקציר", [:])
        document.textStorage.addAttribute(.ktavStyle, value: try XCTUnwrap(heading?.id), range: NSRange(location: 0, length: 12))
        XCTAssertTrue(nav.isHidden)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let before = controller.scrollView.frame.width
        controller.toggleNavigation(nil)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(nav.isHidden)
        XCTAssertEqual(nav.frame.width, 270, accuracy: 1)
        XCTAssertGreaterThan(controller.scrollView.frame.width, 400)
        XCTAssertEqual(controller.scrollView.frame.width, before - 270, accuracy: 1)
        XCTAssertGreaterThan(controller.scrollView.frame.height, 200)
        XCTAssertEqual(controller.ruler.frame.width, controller.scrollView.frame.width, accuracy: 1)
        XCTAssertEqual(nav.titles, ["Chapter One"])

        controller.searchDocument(nil)
        XCTAssertEqual(nav.section, .search)
        nav.query.stringValue = "chapter"
        nav.replacement.stringValue = "Part"
        nav.reload()
        XCTAssertEqual(nav.titles.count, 2)
        nav.replaceAll.performClick(nil)
        XCTAssertEqual(document.textStorage.string, "Part One\nPart text\nתקציר")
        XCTAssertEqual(nav.titles.count, 0)

        controller.toggleNavigation(nil)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(nav.isHidden)
        XCTAssertEqual(controller.scrollView.frame.width, before, accuracy: 1)
    }

    /// Replacing from the sidebar while a header is edited changes the body, not the header.
    func testReplaceWhileEditingHeader() throws {
        setText("one two one")
        controller.beginEditingHeaderFooter(.header)
        let header = try XCTUnwrap(controller.engine.headerFooterEditorView)
        let headerText = try XCTUnwrap(header.textStorage)
        header.insertText("one header", replacementRange: NSRange(location: 0, length: 0))
        controller.searchDocument(nil)
        controller.navigation.query.stringValue = "one"
        controller.navigation.replacement.stringValue = "1"
        controller.navigation.reload()
        controller.navigation.replaceAll.performClick(nil)
        XCTAssertEqual(document.textStorage.string, "1 two 1")
        XCTAssertTrue(headerText.string.contains("one header"))
    }

    func testEveryNewCommandHasAHandler() throws {
        let menu = MainMenu.build()
        func items(_ m: NSMenu) -> [NSMenuItem] { m.items + m.items.compactMap(\.submenu).flatMap(items) }
        let wanted = ["showTemplateGallery:", "newFromTemplate:", "searchDocument:", "toggleNavigation:", "showNotes:", "insertOrUpdateContents:",
                      "insertNote:", "saveCharacterStyle:", "applyCharacterStyle:", "positionImage:", "widenTableColumn:",
                      "narrowTableColumn:", "distributeTableColumns:", "startTracking:", "reviewChanges:", "addComment:",
                      "showComments:", "checkpoint:", "reviewHistory:", "compareDocument:", "saveReview:", "loadReview:"]
        let actions = Set(items(menu).compactMap { $0.action.map(NSStringFromSelector) })
        for name in wanted {
            XCTAssertTrue(actions.contains(name), "\(name) is missing from the menu bar")
            let handled = EditorTextView.instancesRespond(to: Selector(name)) || DocumentWindowController.instancesRespond(to: Selector(name))
                || AppDelegate.instancesRespond(to: Selector(name))
            XCTAssertTrue(handled, "nothing implements \(name)")
        }
    }
}
