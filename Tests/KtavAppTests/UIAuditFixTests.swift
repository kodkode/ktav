import AppKit
import KtavCore
import XCTest
@testable import Ktav

/// Regression tests for the UI audit: ribbon controls, panels, menus and the page-setup commands,
/// driven through the real window controller and the real controls.
@MainActor
final class UIAuditFixTests: XCTestCase {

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

    // MARK: 1. More Colors…

    /// Opening the Colors panel from Font Color ▸ More Colors… must not report a colour: only a
    /// colour picked afterwards is applied to the selection.
    func testMoreColorsAppliesNothingUntilAColourIsPicked() {
        var picked: [NSColor] = []
        ColorPanelRelay.shared.open(initial: .red) { picked.append($0) }
        defer { NSColorPanel.shared.close() }
        pump(0.1)
        XCTAssertTrue(picked.isEmpty, "the panel's initial colour was applied to the selection when the panel opened")
        // A pick in the panel sends the panel's action; setting its colour does the same.
        NSColorPanel.shared.color = .blue
        pump(0.1)
        XCTAssertEqual(picked.count, 1, "a colour picked in the panel must be applied")
    }

    // MARK: 2. Page Setup input

    /// OK clicked with the mouse while a margin field still holds text its formatter rejects
    /// (negative, not a number): nothing is applied and the sheet stays open.
    func testPageSetupRejectsNegativeAndNonNumericMargins() throws {
        var applied: [PageGeometry] = []
        let original = PageGeometry(paper: .a4, margins: .normal)
        let sheet = PageSetupSheet(geometry: original, units: .centimeters) { applied.append($0) }
        sheet.panel.orderFront(nil)
        defer { sheet.panel.orderOut(nil) }
        let fields = editableFields(in: try XCTUnwrap(sheet.panel.contentView))
        XCTAssertEqual(fields.count, 4, "top, bottom, left and right margin fields")
        for typed in ["-2", "abc", ""] {
            try typeWithoutCommitting(typed, into: fields[0], in: sheet.panel)
            sheet.okPressed(nil)
            XCTAssertTrue(applied.isEmpty, "margin '\(typed)' was accepted: \(String(describing: applied.last?.margins))")
            fields[0].abortEditing()
        }
        try typeWithoutCommitting("3", into: fields[0], in: sheet.panel)
        sheet.okPressed(nil)
        let margins = try XCTUnwrap(applied.last, "a valid margin must be applied").margins
        XCTAssertEqual(margins.top, MeasurementUnit.centimeters.toPoints(3), accuracy: 0.01)
        XCTAssertEqual(margins.bottom, original.margins.bottom, accuracy: 0.01)
    }

    // MARK: 3. Size / Orientation / Margins quick commands

    /// Layout ▸ Size, Orientation and Margins keep a text area of at least 72 pt each way (the Page
    /// Setup sheet's rule) by scaling the margins down, in one undo step.
    func testQuickPageCommandsKeepAMinimumTextArea() throws {
        func textArea(_ g: PageGeometry) -> (width: Double, height: Double) {
            (g.width - g.margins.left - g.margins.right, g.height - g.margins.top - g.margins.bottom)
        }
        func item(tag: Int) -> NSMenuItem {
            let i = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            i.tag = tag
            return i
        }

        // Wide side margins on A4, then the narrower A5.
        let wideSides = PageGeometry(paper: .a4, margins: PageMargins(top: 72, bottom: 72, left: 212, right: 212))
        document.setGeometry(wideSides)
        pump(0.05)   // ends the undo group
        controller.setPaperSize(item(tag: try XCTUnwrap(PaperSize.allCases.firstIndex(of: .a5))))
        var g = document.geometry
        XCTAssertEqual(g.paper, .a5)
        XCTAssertGreaterThanOrEqual(textArea(g).width, 72, "A5 with margins \(g.margins)")
        XCTAssertGreaterThanOrEqual(g.margins.left, 0)
        XCTAssertEqual(g.margins.left, g.margins.right, accuracy: 0.1, "both sides are scaled alike")
        XCTAssertEqual(g.margins.top, 72, accuracy: 0.01, "margins that fit are kept")
        // Page Setup opened on the scaled margins and confirmed as it is: accepted, nothing changes.
        var applied = 0
        let sheet = PageSetupSheet(geometry: g, units: .centimeters) { _ in applied += 1 }
        XCTAssertTrue(sheet.commit(), "the scaled margins \(g.margins) are refused by Page Setup")
        XCTAssertEqual(applied, 0, "OK without changes must not change the page")
        pump(0.05)
        document.undoManager?.undo()
        XCTAssertEqual(document.geometry, wideSides, "one undo step gives the page and its margins back")

        // Tall top and bottom margins in portrait, then landscape.
        pump(0.05)
        let tall = PageGeometry(paper: .a4, margins: PageMargins(top: 300, bottom: 300, left: 72, right: 72))
        document.setGeometry(tall)
        pump(0.05)
        controller.setPageOrientation(item(tag: 1))
        g = document.geometry
        XCTAssertEqual(g.orientation, .landscape)
        XCTAssertGreaterThanOrEqual(textArea(g).height, 72, "landscape with margins \(g.margins)")
        XCTAssertGreaterThanOrEqual(g.margins.top, 0)

        // A small custom page, then the Wide preset (144 pt at the sides).
        pump(0.05)
        document.setGeometry(PageGeometry(width: 300, height: 400, margins: .narrow))
        pump(0.05)
        controller.setMarginsPreset(item(tag: try XCTUnwrap(DocumentWindowController.marginPresets.firstIndex(of: .wide))))
        g = document.geometry
        XCTAssertGreaterThanOrEqual(textArea(g).width, 72, "small page with margins \(g.margins)")
        XCTAssertEqual(g.margins.top, PageMargins.wide.top, accuracy: 0.01)
    }

    // MARK: 4. Layout ▸ Indent / Spacing bounds

    /// The Layout tab's fields take no more than the Paragraph dialog (1584 pt) and, for indents,
    /// leave half an inch of text in the line, as the ruler does.
    func testLayoutIndentAndSpacingFieldsAreBounded() throws {
        let ribbon = try XCTUnwrap(controller.ribbon)
        let view = try XCTUnwrap(controller.engine.textViews.first)
        controller.window?.makeFirstResponder(view)
        view.insertText("Some text in one paragraph.", replacementRange: view.selectedRange())
        pump(0.05)
        func style() -> NSParagraphStyle {
            (document.textStorage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle) ?? .default
        }
        let width = controller.engine.contentSize.width

        try commit("500", in: ribbon.indentStartField)   // 500 cm or inches
        XCTAssertLessThanOrEqual(style().headIndent, width - 36 + 0.5, "start indent wider than the text column")
        XCTAssertGreaterThan(style().headIndent, 36, "the indent is limited, not refused")

        try commit("0", in: ribbon.indentStartField)
        XCTAssertEqual(style().headIndent, 0, accuracy: 0.01)
        try commit("500", in: ribbon.indentEndField)
        XCTAssertLessThanOrEqual(-style().tailIndent, width - 36 + 0.5, "end indent wider than the text column")
        XCTAssertGreaterThan(-style().tailIndent, 36)

        try commit("99999", in: ribbon.spaceBeforeField)
        XCTAssertEqual(style().paragraphSpacingBefore, 1584, accuracy: 0.01, "space before above the Paragraph dialog's limit")
        try commit("99999", in: ribbon.spaceAfterField)
        XCTAssertEqual(style().paragraphSpacing, 1584, accuracy: 0.01, "space after above the Paragraph dialog's limit")
    }

    // MARK: 5. Accessibility of ribbon buttons

    func testRibbonButtonsHaveAccessibilityLabelsValuesAndMenus() throws {
        let ribbon = try XCTUnwrap(controller.ribbon)
        XCTAssertEqual(ribbon.boldButton.accessibilityLabel(), L("Bold"))
        XCTAssertEqual(ribbon.fontColorButton.accessibilityLabel(), L("Font Color"))
        var count = 0
        for tab in ribbon.tabs {
            for group in tab.groups {
                for button in descendants(of: group, as: RibbonButton.self) {
                    count += 1
                    XCTAssertFalse((button.accessibilityLabel() ?? "").isEmpty,
                                   "a button of \(tab.title) ▸ \(group.title) has no accessibility label (tip: \(button.tip?.title ?? "–"))")
                }
            }
        }
        XCTAssertGreaterThan(count, 40, "the ribbon's buttons were not found")

        // On/off state of a split button (Bullets) and of a toggle (Bold).
        for button in [ribbon.bulletsButton!, ribbon.boldButton!] {
            button.isOn = true
            XCTAssertEqual(button.accessibilityValue() as? NSNumber, NSNumber(value: true))
            button.isOn = false
            XCTAssertEqual(button.accessibilityValue() as? NSNumber, NSNumber(value: false))
        }

        // The ▾ part of a split button opens through the accessibility "show menu" action.
        let split = try XCTUnwrap(ribbon.highlightButton)
        let dropdown = split.dropdown
        defer { split.dropdown = dropdown }
        var opened = 0
        split.dropdown = { _ in opened += 1 }
        split.isEnabled = true
        XCTAssertTrue(split.accessibilityPerformShowMenu(), "a split button must offer its dropdown")
        XCTAssertEqual(opened, 1)
        XCTAssertFalse(ribbon.boldButton.accessibilityPerformShowMenu(), "a button without a dropdown has no menu")
    }

    // MARK: 6. Colour bars

    /// The last colours used are shared by all windows: every window's Font Color and Highlight
    /// buttons show the colour a click on them applies.
    func testColourBarsShowTheSharedLastColours() throws {
        let ribbon = try XCTUnwrap(controller.ribbon)
        let font = RibbonView.lastFontColor, highlight = RibbonView.lastHighlight
        defer {
            RibbonView.lastFontColor = font
            RibbonView.lastHighlight = highlight
        }
        // As a pick in another window leaves them.
        RibbonView.lastFontColor = WordTheme.rgb(0x0070C0)
        RibbonView.lastHighlight = WordTheme.rgb(0x00FF00)
        controller.refreshFormatting()
        XCTAssertTrue(RibbonColors.sameColor(ribbon.fontColorButton.barColor, WordTheme.rgb(0x0070C0)),
                      "Font Color shows \(String(describing: ribbon.fontColorButton.barColor?.hexString))")
        XCTAssertTrue(RibbonColors.sameColor(ribbon.highlightButton.barColor, WordTheme.rgb(0x00FF00)),
                      "Highlight shows \(String(describing: ribbon.highlightButton.barColor?.hexString))")
        RibbonView.lastFontColor = nil   // Automatic
        RibbonView.lastHighlight = nil   // No Color
        controller.refreshFormatting()
        XCTAssertTrue(RibbonColors.sameColor(ribbon.fontColorButton.barColor, .black))
        XCTAssertNil(ribbon.highlightButton.barColor)
    }

    // MARK: 7. Layout spin fields: arrow keys and stepper

    /// ↑ in a Layout field steps the value and leaves the keyboard in the field, so the next ↑
    /// steps again.
    func testArrowKeysInALayoutFieldKeepTheKeyboard() throws {
        let ribbon = try XCTUnwrap(controller.ribbon)
        let window = try XCTUnwrap(controller.window)
        try prepareParagraph()
        ribbon.select(ribbon.layoutTab, remember: false)
        pump(0.05)
        let spin = try XCTUnwrap(ribbon.spaceBeforeField)
        let field = try XCTUnwrap(editableFields(in: spin).first)
        for step in 1...3 {
            if field.currentEditor() == nil { XCTAssertTrue(window.makeFirstResponder(field)) }
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            XCTAssertTrue(spin.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:))))
            pump(0.05)
            XCTAssertEqual(spaceBefore(), CGFloat(6 * step), accuracy: 0.01)
            XCTAssertNotNil(field.currentEditor(), "after ↑ number \(step) the keyboard left the field")
        }
    }

    /// A click on the stepper while the field holds typed, uncommitted text steps from that text.
    func testStepperStepsFromTypedText() throws {
        let ribbon = try XCTUnwrap(controller.ribbon)
        let window = try XCTUnwrap(controller.window)
        try prepareParagraph()
        ribbon.select(ribbon.layoutTab, remember: false)
        pump(0.05)
        let spin = try XCTUnwrap(ribbon.spaceBeforeField)
        let field = try XCTUnwrap(editableFields(in: spin).first)
        let stepper = try XCTUnwrap(descendants(of: spin, as: NSStepper.self).first)
        try typeWithoutCommitting("30", into: field, in: window)
        stepper.doubleValue += stepper.increment   // a click on ▲
        NSApp.sendAction(try XCTUnwrap(stepper.action), to: stepper.target, from: stepper)
        pump(0.05)
        XCTAssertEqual(spaceBefore(), 36, accuracy: 0.01, "the stepper ignored the typed 30 pt")
    }

    // MARK: 8. Insert Table

    func testInsertTableSteppersFollowTypedValues() throws {
        let sheet = InsertTableSheet { _, _ in }
        sheet.panel.orderFront(nil)
        defer { sheet.panel.orderOut(nil) }
        let content = try XCTUnwrap(sheet.panel.contentView)
        let fields = editableFields(in: content)
        let steppers = descendants(of: content, as: NSStepper.self)
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(steppers.count, 2)
        for i in 0..<2 {
            try typeWithoutCommitting("20", into: fields[i], in: sheet.panel)
            XCTAssertEqual(steppers[i].integerValue, 20, "stepper \(i) did not follow the typed value")
            steppers[i].integerValue = 21   // a click on ▲
            NSApp.sendAction(try XCTUnwrap(steppers[i].action), to: steppers[i].target, from: steppers[i])
            XCTAssertEqual(fields[i].integerValue, 21, "▲ after typing 20")
        }
    }

    // MARK: Open Recent

    /// File ▸ Open Recent is built in code: it must list the documents NSDocumentController knows.
    func testOpenRecentMenuListsRecentDocuments() throws {
        func recentMenu(in menu: NSMenu) -> NSMenu? {
            for item in menu.items {
                if item.action == #selector(NSDocumentController.clearRecentDocuments(_:)) { return menu }
                if let sub = item.submenu, let found = recentMenu(in: sub) { return found }
            }
            return nil
        }
        let recent = try XCTUnwrap(recentMenu(in: MainMenu.build()), "no Open Recent submenu")
        let name = "ktav-ui-audit-\(UUID().uuidString).txt"
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
        try "recent".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let documents = NSDocumentController.shared
        documents.noteNewRecentDocumentURL(url)
        defer { documents.clearRecentDocuments(nil) }
        pump(0.3)
        XCTAssertTrue(documents.recentDocumentURLs.contains { $0.lastPathComponent == name }, "the test could not note a recent document")

        recent.delegate?.menuNeedsUpdate?(recent)   // what AppKit asks before it shows the menu
        let entry = try XCTUnwrap(recent.items.first { ($0.representedObject as? URL)?.lastPathComponent == name },
                                  "Open Recent lists \(recent.items.map(\.title))")
        XCTAssertEqual(entry.title, name)
        XCTAssertNotNil(entry.action)
        XCTAssertEqual(recent.items.last?.action, #selector(NSDocumentController.clearRecentDocuments(_:)), "Clear Menu stays last")

        // Updating again doesn't list a document twice, and Clear Menu empties the list.
        recent.delegate?.menuNeedsUpdate?(recent)
        XCTAssertEqual(recent.items.filter { ($0.representedObject as? URL)?.lastPathComponent == name }.count, 1)
        documents.clearRecentDocuments(nil)
        pump(0.1)
        recent.delegate?.menuNeedsUpdate?(recent)
        XCTAssertEqual(recent.items.count, 1, "after Clear Menu: \(recent.items.map(\.title))")
    }

    // MARK: Settings

    /// A default font size typed in Settings is kept when the window is closed without Return.
    func testDefaultFontSizeIsSavedWhenSettingsCloses() throws {
        let settings = KtavSettings.shared
        let old = settings.defaultFontSize
        defer { settings.defaultFontSize = old }
        let wanted: Double = old == 17 ? 18 : 17
        let preferences = PreferencesWindowController.shared
        preferences.showWindow(nil)
        let window = try XCTUnwrap(preferences.window)
        pump(0.1)
        let field = try XCTUnwrap(editableFields(in: try XCTUnwrap(window.contentView)).first, "the font size field")
        try typeWithoutCommitting(String(Int(wanted)), into: field, in: window)
        window.close()
        pump(0.1)
        XCTAssertEqual(settings.defaultFontSize, wanted, accuracy: 0.01, "the typed size was lost when the window closed")
    }

    // MARK: Helpers

    private func pump(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func descendants<T: NSView>(of view: NSView, as type: T.Type) -> [T] {
        var found: [T] = []
        for sub in view.subviews {
            if let match = sub as? T { found.append(match) }
            found += descendants(of: sub, as: type)
        }
        return found
    }

    private func editableFields(in view: NSView) -> [NSTextField] {
        descendants(of: view, as: NSTextField.self).filter { $0.isEditable }
    }

    /// Types `text` into `field` as the keyboard does, leaving the field in editing (no Return, no Tab).
    private func typeWithoutCommitting(_ text: String, into field: NSTextField, in window: NSWindow) throws {
        if field.currentEditor() == nil { XCTAssertTrue(window.makeFirstResponder(field), "the field refused the keyboard") }
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView, "no field editor")
        editor.string = text
        editor.didChangeText()
    }

    /// Sets a ribbon field's text and commits it, as Return does.
    private func commit(_ text: String, in spin: RibbonSpinField) throws {
        let field = try XCTUnwrap(editableFields(in: spin).first)
        field.stringValue = text
        NSApp.sendAction(try XCTUnwrap(field.action), to: field.target, from: field)
        pump(0.05)
    }

    private func prepareParagraph() throws {
        let view = try XCTUnwrap(controller.engine.textViews.first)
        controller.window?.makeFirstResponder(view)
        view.insertText("Some text in one paragraph.", replacementRange: view.selectedRange())
        pump(0.05)
    }

    private func spaceBefore() -> CGFloat {
        ((document.textStorage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle) ?? .default).paragraphSpacingBefore
    }
}
