import AppKit
import KtavCore

/// Builds the menu bar in code (SwiftPM cannot compile .xib files), organised like Word for Mac.
/// Items whose actions live in other files are named with `Selector(("…:"))` (action contract in
/// docs/ARCHITECTURE.md); AppKit disables them while no responder implements them.
enum MainMenu {

    static func key(_ functionKey: Int) -> String {
        String(Character(UnicodeScalar(UInt32(functionKey))!))
    }

    @discardableResult
    static func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ keyEquivalent: String = "",
                    _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0,
                    target: AnyObject? = nil, represented: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.keyEquivalentModifierMask = keyEquivalent.isEmpty ? [] : modifiers
        item.tag = tag
        item.target = target
        item.representedObject = represented
        menu.addItem(item)
        return item
    }

    /// A hidden item that only provides an extra shortcut for an action.
    static func alternate(_ menu: NSMenu, _ title: String, _ action: Selector?, _ keyEquivalent: String,
                          _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
        let item = add(menu, title, action, keyEquivalent, modifiers, target: target)
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true
    }

    static func submenu(_ parent: NSMenu, _ title: String) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        parent.addItem(item)
        return menu
    }

    static func build() -> NSMenu {
        let main = NSMenu(title: "Main")
        buildAppMenu(main)
        buildFileMenu(main)
        buildEditMenu(main)
        buildViewMenu(main)
        buildInsertMenu(main)
        buildFormatMenu(main)
        buildTableMenu(main)
        buildReviewMenu(main)
        buildToolsMenu(main)
        buildWindowMenu(main)
        buildHelpMenu(main)
        return main
    }

    // MARK: App

    static func buildAppMenu(_ main: NSMenu) {
        let m = submenu(main, "Ktav")
        add(m, L("About Ktav"), #selector(AppDelegate.showAboutKtav(_:)))
        m.addItem(.separator())
        add(m, L("Settings…"), #selector(AppDelegate.showPreferences(_:)), ",")
        m.addItem(.separator())
        let services = submenu(m, L("Services"))
        NSApp.servicesMenu = services
        m.addItem(.separator())
        add(m, L("Hide Ktav"), #selector(NSApplication.hide(_:)), "h")
        add(m, L("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(m, L("Show All"), #selector(NSApplication.unhideAllApplications(_:)))
        m.addItem(.separator())
        add(m, L("Quit Ktav"), #selector(NSApplication.terminate(_:)), "q")
    }

    // MARK: File

    static func buildFileMenu(_ main: NSMenu) {
        let m = submenu(main, L("File"))
        add(m, L("New"), #selector(NSDocumentController.newDocument(_:)), "n")
        add(m, L("Template Gallery…"), #selector(AppDelegate.showTemplateGallery(_:)))
        let templates = submenu(m, L("New from Template"))
        for template in DocumentTemplate.allCases {
            add(templates, template.title, #selector(AppDelegate.newFromTemplate(_:)), tag: template.rawValue)
        }
        add(m, L("Open…"), #selector(NSDocumentController.openDocument(_:)), "o")
        let recent = submenu(m, L("Open Recent"))
        add(recent, L("Clear Menu"), #selector(NSDocumentController.clearRecentDocuments(_:)))
        recent.delegate = RecentDocumentsMenu.shared
        m.addItem(.separator())
        add(m, L("Close"), #selector(NSWindow.performClose(_:)), "w")
        add(m, L("Save"), Selector(("saveDocument:")), "s")
        add(m, L("Save As…"), Selector(("saveDocumentAs:")), "s", [.command, .shift])
        add(m, L("Duplicate"), Selector(("duplicateDocument:")))
        add(m, L("Rename…"), Selector(("renameDocument:")))
        add(m, L("Move To…"), Selector(("moveDocument:")))
        add(m, L("Revert To Saved"), Selector(("revertDocumentToSaved:")))
        m.addItem(.separator())
        add(m, L("Export as PDF…"), Selector(("exportAsPDF:")), "e", [.command, .shift])
        m.addItem(.separator())
        add(m, L("Page Setup…"), #selector(DocumentWindowController.showPageSetup(_:)), "p", [.command, .shift])
        add(m, L("Print…"), Selector(("printDocument:")), "p")
    }

    // MARK: Edit

    static func buildEditMenu(_ main: NSMenu) {
        let m = submenu(main, L("Edit"))
        add(m, L("Undo"), Selector(("undo:")), "z")
        add(m, L("Redo"), Selector(("redo:")), "z", [.command, .shift])
        alternate(m, L("Redo"), Selector(("redo:")), "y")   // Word's Redo shortcut
        m.addItem(.separator())
        add(m, L("Cut"), #selector(NSText.cut(_:)), "x")
        add(m, L("Copy"), #selector(NSText.copy(_:)), "c")
        add(m, L("Paste"), #selector(NSText.paste(_:)), "v")
        add(m, L("Paste and Match Style"), #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift])
        add(m, L("Delete"), #selector(NSText.delete(_:)))
        add(m, L("Select All"), #selector(NSText.selectAll(_:)), "a")
        m.addItem(.separator())

        let find = submenu(m, L("Find"))
        add(find, L("Find…"), #selector(DocumentWindowController.focusSearchField(_:)), "f")
        add(find, L("Replace…"), #selector(NSResponder.performTextFinderAction(_:)), "f", [.command, .option],
            tag: NSTextFinder.Action.showReplaceInterface.rawValue)
        add(find, L("Advanced Find…"), #selector(NSResponder.performTextFinderAction(_:)),
            tag: NSTextFinder.Action.showFindInterface.rawValue)
        add(find, L("Search in Sidebar"), #selector(DocumentWindowController.searchDocument(_:)), "f", [.command, .shift])
        find.addItem(.separator())
        add(find, L("Find Next"), #selector(DocumentWindowController.findNextMatch(_:)), "g")
        add(find, L("Find Previous"), #selector(DocumentWindowController.findPreviousMatch(_:)), "g", [.command, .shift])
        add(find, L("Use Selection for Find"), #selector(NSResponder.performTextFinderAction(_:)),
            tag: NSTextFinder.Action.setSearchString.rawValue)
        add(find, L("Jump to Selection"), #selector(NSResponder.centerSelectionInVisibleArea(_:)))

        let spelling = submenu(m, L("Spelling and Grammar"))
        add(spelling, L("Show Spelling and Grammar"), #selector(NSText.showGuessPanel(_:)), ":")
        add(spelling, L("Check Document Now"), #selector(NSText.checkSpelling(_:)), ";")
        spelling.addItem(.separator())
        add(spelling, L("Check Spelling While Typing"), #selector(NSTextView.toggleContinuousSpellChecking(_:)))
        add(spelling, L("Check Grammar With Spelling"), #selector(NSTextView.toggleGrammarChecking(_:)))
        add(spelling, L("Correct Spelling Automatically"), #selector(NSTextView.toggleAutomaticSpellingCorrection(_:)))

        let subst = submenu(m, L("Substitutions"))
        add(subst, L("Show Substitutions"), #selector(NSTextView.orderFrontSubstitutionsPanel(_:)))
        subst.addItem(.separator())
        add(subst, L("Smart Copy/Paste"), #selector(NSTextView.toggleSmartInsertDelete(_:)))
        add(subst, L("Smart Quotes"), #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)))
        add(subst, L("Smart Dashes"), #selector(NSTextView.toggleAutomaticDashSubstitution(_:)))
        add(subst, L("Smart Links"), #selector(NSTextView.toggleAutomaticLinkDetection(_:)))
        add(subst, L("Text Replacement"), #selector(NSTextView.toggleAutomaticTextReplacement(_:)))

        let transform = submenu(m, L("Transformations"))
        add(transform, L("Make Upper Case"), #selector(NSResponder.uppercaseWord(_:)))
        add(transform, L("Make Lower Case"), #selector(NSResponder.lowercaseWord(_:)))
        add(transform, L("Capitalize"), #selector(NSResponder.capitalizeWord(_:)))

        let speech = submenu(m, L("Speech"))
        add(speech, L("Start Speaking"), #selector(NSTextView.startSpeaking(_:)))
        add(speech, L("Stop Speaking"), #selector(NSTextView.stopSpeaking(_:)))
        m.addItem(.separator())
        add(m, L("Emoji & Symbols"), #selector(NSApplication.orderFrontCharacterPalette(_:)), " ", [.command, .control])
    }

    // MARK: View

    static func buildViewMenu(_ main: NSMenu) {
        let m = submenu(main, L("View"))
        add(m, L("Print Layout"), #selector(DocumentWindowController.setViewModePage(_:)), "p", [.command, .option])
        add(m, L("Draft"), #selector(DocumentWindowController.setViewModeDraft(_:)), "n", [.command, .option])
        m.addItem(.separator())
        add(m, L("Navigation Sidebar"), #selector(DocumentWindowController.toggleNavigation(_:)))
        add(m, L("Notes"), #selector(DocumentWindowController.showNotes(_:)))
        add(m, L("Ruler"), #selector(DocumentWindowController.toggleWordRuler(_:)), "r", [.command, .control])
        add(m, L("Formatting Marks"), #selector(DocumentWindowController.toggleFormattingMarks(_:)), "8")
        add(m, L("Ribbon"), #selector(DocumentWindowController.toggleRibbon(_:)), "r", [.command, .option])
        add(m, L("Status Bar"), #selector(DocumentWindowController.toggleStatusBar(_:)))
        m.addItem(.separator())
        let zoom = submenu(m, L("Zoom"))
        // ⌘> / ⌘< are Word's Grow/Shrink Font; ⌥⌘= / ⌥⌘- belong to macOS Accessibility Zoom.
        add(zoom, L("Zoom In"), #selector(DocumentWindowController.zoomIn(_:)), "=", [.command, .control])
        add(zoom, L("Zoom Out"), #selector(DocumentWindowController.zoomOut(_:)), "-", [.command, .control])
        add(zoom, L("Actual Size"), #selector(DocumentWindowController.zoomActualSize(_:)), "0")
        zoom.addItem(.separator())
        for percent in [50, 75, 150, 200] {
            add(zoom, "\(percent)%", #selector(DocumentWindowController.zoomToPercent(_:)), tag: percent)
        }
        zoom.addItem(.separator())
        add(zoom, L("Page Width"), #selector(DocumentWindowController.zoomFitWidth(_:)))
        add(zoom, L("One Page"), #selector(DocumentWindowController.zoomOnePage(_:)))
        m.addItem(.separator())
        add(m, L("Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
    }

    // MARK: Insert

    static func buildInsertMenu(_ main: NSMenu) {
        let m = submenu(main, L("Insert"))
        add(m, L("Page Break"), Selector(("insertPageBreak:")), "\r")
        // ⇧↩ is handled by the editor itself (a menu shortcut would also fire in the find bar,
        // where Shift-Return means "previous match").
        add(m, L("Line Break"), #selector(NSResponder.insertLineBreak(_:)))
        add(m, L("Blank Page"), Selector(("insertBlankPage:")))
        m.addItem(.separator())
        add(m, L("Table…"), #selector(DocumentWindowController.showInsertTable(_:)))
        add(m, L("Picture…"), Selector(("insertImageFromFile:")))
        add(m, L("Link…"), Selector(("insertLinkFromPanel:")), "k")
        m.addItem(.separator())
        add(m, L("Insert or Update Table of Contents"), #selector(DocumentWindowController.insertOrUpdateContents(_:)))
        add(m, L("Footnote"), #selector(DocumentWindowController.insertNote(_:)), tag: 0)
        add(m, L("Endnote"), #selector(DocumentWindowController.insertNote(_:)), tag: 1)
        m.addItem(.separator())
        add(m, L("Date"), Selector(("insertDate:")))
        add(m, L("Hebrew Date"), Selector(("insertHebrewDate:")))
        add(m, L("Symbol…"), #selector(AppDelegate.showSpecialCharacters(_:)))
        m.addItem(.separator())
        add(m, L("Header"), Selector(("editHeader:")))
        add(m, L("Footer"), Selector(("editFooter:")))
        let numbers = submenu(m, L("Page Numbers"))
        let positions = [L("Top Left"), L("Top Center"), L("Top Right"), L("Bottom Left"), L("Bottom Center"), L("Bottom Right")]
        for (tag, title) in positions.enumerated() {
            add(numbers, title, Selector(("insertPageNumber:")), tag: tag, represented: "{page}")
        }
        numbers.addItem(.separator())
        let xOfY = isHebrewUI ? "עמוד {page} מתוך {pages}" : "Page {page} of {pages}"
        add(numbers, L("Page X of Y (Bottom Center)"), Selector(("insertPageNumber:")), tag: 4, represented: xOfY)
        numbers.addItem(.separator())
        add(numbers, L("Remove Page Numbers"), Selector(("removePageNumbers:")))
        add(m, L("Header & Footer Settings…"), #selector(DocumentWindowController.showHeaderFooter(_:)))
    }

    // MARK: Format

    static func buildFormatMenu(_ main: NSMenu) {
        let m = submenu(main, L("Format"))
        let fm = NSFontManager.shared
        add(m, L("Font…"), #selector(NSFontManager.orderFrontFontPanel(_:)), "d", target: fm)
        alternate(m, L("Font…"), #selector(NSFontManager.orderFrontFontPanel(_:)), "t", target: fm)
        add(m, L("Paragraph…"), Selector(("showParagraphDialog:")), "m", [.command, .option])
        m.addItem(.separator())
        add(m, L("Bold"), #selector(EditorTextView.toggleBold(_:)), "b")
        add(m, L("Italic"), #selector(EditorTextView.toggleItalic(_:)), "i")
        add(m, L("Underline"), #selector(NSText.underline(_:)), "u")
        add(m, L("Strikethrough"), #selector(EditorTextView.toggleStrikethrough(_:)), "x", [.command, .shift])
        add(m, L("Superscript"), Selector(("toggleSuperscript:")), "+")        // ⇧⌘=
        add(m, L("Subscript"), Selector(("toggleSubscript:")), "=")            // ⌘=
        add(m, L("Grow Font"), #selector(EditorTextView.increaseFontSize(_:)), ">")   // ⇧⌘.
        add(m, L("Shrink Font"), #selector(EditorTextView.decreaseFontSize(_:)), "<") // ⇧⌘,
        let changeCase = submenu(m, L("Change Case"))
        for (tag, title) in [L("Sentence case."), L("lowercase"), L("UPPERCASE"), L("Capitalize Each Word"), L("tOGGLE cASE")].enumerated() {
            add(changeCase, title, Selector(("changeCase:")), tag: tag)
        }
        add(m, L("Font Color…"), #selector(NSApplication.orderFrontColorPanel(_:)), "c", [.command, .shift])
        m.addItem(.separator())

        let direction = submenu(m, L("Text Direction"))
        add(direction, L("Right to Left"), #selector(EditorTextView.makeParagraphsRightToLeft(_:)), key(NSRightArrowFunctionKey), [.command, .control])
        add(direction, L("Left to Right"), #selector(EditorTextView.makeParagraphsLeftToRight(_:)), key(NSLeftArrowFunctionKey), [.command, .control])
        add(direction, L("Automatic (by first letter)"), #selector(EditorTextView.makeParagraphsNaturalDirection(_:)))

        let align = submenu(m, L("Align"))
        add(align, L("Align Left"), #selector(NSText.alignLeft(_:)), "l")
        add(align, L("Center"), #selector(NSText.alignCenter(_:)), "e")
        add(align, L("Align Right"), #selector(NSText.alignRight(_:)), "r")
        add(align, L("Justify"), #selector(NSTextView.alignJustified(_:)), "j")

        let spacing = submenu(m, L("Line Spacing"))
        for (title, tag) in [("1.0", 100), ("1.15", 115), ("1.5", 150), ("2.0", 200), ("2.5", 250), ("3.0", 300)] {
            add(spacing, title, #selector(EditorTextView.setLineSpacing(_:)), tag: tag)
        }
        spacing.addItem(.separator())
        add(spacing, L("Add or Remove Space Before Paragraph"), Selector(("toggleSpaceBeforeParagraph:")))
        add(spacing, L("Add or Remove Space After Paragraph"), Selector(("toggleSpaceAfterParagraph:")))
        add(spacing, L("Line Spacing Options…"), Selector(("showParagraphDialog:")))

        add(m, L("Increase Indent"), #selector(EditorTextView.increaseIndent(_:)), "]")
        add(m, L("Decrease Indent"), #selector(EditorTextView.decreaseIndent(_:)), "[")
        m.addItem(.separator())
        add(m, L("Bullets"), #selector(EditorTextView.toggleBulletList(_:)), "l", [.command, .option])
        add(m, L("Numbering"), #selector(EditorTextView.toggleNumberedList(_:)))
        add(m, L("Hebrew Numbering (א, ב, ג)"), #selector(EditorTextView.toggleHebrewList(_:)))
        add(m, L("Restart Numbering"), Selector(("restartNumbering:")))
        add(m, L("Continue Numbering"), Selector(("continueNumbering:")))
        m.addItem(.separator())

        let styles = submenu(m, L("Styles"))
        let gallery = WordStyles.gallery(WordStyles.builtIn(bodyFont: KtavSettings.shared.defaultFontFamily, bodySize: 11))
        for style in gallery {
            let keyEquivalent: (String, NSEvent.ModifierFlags)
            switch style.id {
            case "Normal": keyEquivalent = ("n", [.command, .shift])
            case "Heading1": keyEquivalent = ("1", [.command, .option])
            case "Heading2": keyEquivalent = ("2", [.command, .option])
            case "Heading3": keyEquivalent = ("3", [.command, .option])
            default: keyEquivalent = ("", [])
            }
            // Routed through the window controller: it applies the document's equivalent of the
            // built-in style (localized Word files use other ids for Normal and the headings).
            add(styles, L(style.displayName), #selector(DocumentWindowController.applyBuiltInStyleFromSender(_:)),
                keyEquivalent.0, keyEquivalent.1, represented: style.id)
        }
        styles.addItem(.separator())
        let save = submenu(styles, L("Save Character Style"))
        let apply = submenu(styles, L("Apply Character Style"))
        for (index, title) in [L("Style 1"), L("Style 2"), L("Style 3")].enumerated() {
            add(save, title, Selector(("saveCharacterStyle:")), tag: index)
            add(apply, title, Selector(("applyCharacterStyle:")), tag: index)
        }
        let picture = submenu(m, L("Position Image"))
        for (index, title) in [L("Align Left"), L("Center"), L("Align Right")].enumerated() {
            add(picture, title, Selector(("positionImage:")), tag: index)
        }
        add(m, L("Clear Formatting"), #selector(EditorTextView.clearFormatting(_:)))
        m.addItem(.separator())
        add(m, L("Copy Style"), #selector(NSTextView.copyFont(_:)), "c", [.command, .option])
        add(m, L("Paste Style"), #selector(NSTextView.pasteFont(_:)), "v", [.command, .option])
        add(m, L("Copy Paragraph Format"), #selector(NSText.copyRuler(_:)), "c", [.command, .control])
        add(m, L("Paste Paragraph Format"), #selector(NSText.pasteRuler(_:)), "v", [.command, .control])
        m.addItem(.separator())

        // Document layout (Word for Mac keeps it under Format ▸ Document).
        let margins = submenu(m, L("Margins"))
        for (i, name) in ["Normal margins", "Narrow margins", "Moderate margins", "Wide margins"].enumerated() {
            add(margins, L(name), #selector(DocumentWindowController.setMarginsPreset(_:)), tag: i)
        }
        margins.addItem(.separator())
        add(margins, L("Custom Margins…"), #selector(DocumentWindowController.showPageSetup(_:)))
        let orient = submenu(m, L("Orientation"))
        add(orient, L("Portrait"), #selector(DocumentWindowController.setPageOrientation(_:)), tag: 0)
        add(orient, L("Landscape"), #selector(DocumentWindowController.setPageOrientation(_:)), tag: 1)
        let size = submenu(m, L("Page Size"))
        for (i, p) in PaperSize.allCases.enumerated() {
            add(size, p.displayName, #selector(DocumentWindowController.setPaperSize(_:)), tag: i)
        }
    }

    // MARK: Table

    static func buildTableMenu(_ main: NSMenu) {
        let m = submenu(main, L("Table"))
        add(m, L("Insert Table…"), #selector(DocumentWindowController.showInsertTable(_:)))
        let insert = submenu(m, L("Insert"))
        add(insert, L("Rows Above"), Selector(("insertTableRowAbove:")))
        add(insert, L("Rows Below"), Selector(("insertTableRowBelow:")))
        add(insert, L("Columns to the Left"), Selector(("insertTableColumnLeft:")))
        add(insert, L("Columns to the Right"), Selector(("insertTableColumnRight:")))
        let delete = submenu(m, L("Delete"))
        add(delete, L("Rows"), Selector(("deleteTableRows:")))
        add(delete, L("Columns"), Selector(("deleteTableColumns:")))
        add(delete, L("Table"), Selector(("deleteTable:")))
        m.addItem(.separator())
        add(m, L("Widen Column"), Selector(("widenTableColumn:")))
        add(m, L("Narrow Column"), Selector(("narrowTableColumn:")))
        add(m, L("Distribute Columns Evenly"), Selector(("distributeTableColumns:")))
        m.addItem(.separator())
        add(m, L("Borders"), Selector(("toggleTableBorders:")))
        add(m, L("Table Properties…"), #selector(NSTextView.orderFrontTablePanel(_:)))
    }

    // MARK: Review

    static func buildReviewMenu(_ main: NSMenu) {
        let m = submenu(main, L("Review"))
        add(m, L("Track Changes"), #selector(DocumentWindowController.startTracking(_:)))
        add(m, L("Review Changes…"), #selector(DocumentWindowController.reviewChanges(_:)))
        m.addItem(.separator())
        add(m, L("Add Comment"), #selector(DocumentWindowController.addComment(_:)))
        add(m, L("Comments"), #selector(DocumentWindowController.showComments(_:)))
        m.addItem(.separator())
        add(m, L("Create Text Checkpoint"), #selector(DocumentWindowController.checkpoint(_:)))
        add(m, L("Compare Checkpoint"), #selector(DocumentWindowController.reviewHistory(_:)))
        add(m, L("Compare Document…"), #selector(DocumentWindowController.compareDocument(_:)))
        m.addItem(.separator())
        add(m, L("Comments and checkpoints expire on close unless saved separately."), nil).isEnabled = false
        add(m, L("Save Review Separately…"), #selector(DocumentWindowController.saveReview(_:)))
        add(m, L("Import Review…"), #selector(DocumentWindowController.loadReview(_:)))
    }

    // MARK: Tools

    static func buildToolsMenu(_ main: NSMenu) {
        let m = submenu(main, L("Tools"))
        add(m, L("Word Count…"), #selector(DocumentWindowController.showWordCount(_:)))
        add(m, L("Spelling and Grammar…"), #selector(NSText.showGuessPanel(_:)))
        m.addItem(.separator())
        add(m, L("Settings…"), #selector(AppDelegate.showPreferences(_:)))
    }

    // MARK: Window & Help

    static func buildWindowMenu(_ main: NSMenu) {
        let m = submenu(main, L("Window"))
        add(m, L("Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m")
        // "Zoom" is the document zoom (View ▸ Zoom, the ribbon); this one resizes the window.
        add(m, L("Zoom Window"), #selector(NSWindow.performZoom(_:)))
        m.addItem(.separator())
        add(m, L("Bring All to Front"), #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = m
    }

    static func buildHelpMenu(_ main: NSMenu) {
        let m = submenu(main, L("Help"))
        add(m, L("Ktav Help"), #selector(AppDelegate.openReadme(_:)))
        add(m, L("Keyboard Shortcuts"), #selector(AppDelegate.showKeyboardShortcuts(_:)))
        NSApp.helpMenu = m
    }
}

/// Fills File ▸ Open Recent. AppKit lists the recent documents only in the menu a nib marks as
/// the recent-documents menu; a menu built in code stayed empty ("Clear Menu" alone), so this
/// lists what `NSDocumentController` knows each time the menu is about to show.
final class RecentDocumentsMenu: NSObject, NSMenuDelegate {
    static let shared = RecentDocumentsMenu()

    func menuNeedsUpdate(_ menu: NSMenu) {
        let clearAction = #selector(NSDocumentController.clearRecentDocuments(_:))
        guard let clear = menu.items.last(where: { $0.action == clearAction }) else { return }
        menu.removeAllItems()
        for url in NSDocumentController.shared.recentDocumentURLs {
            let item = NSMenuItem(title: FileManager.default.displayName(atPath: url.path),
                                  action: #selector(openRecentDocument(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(clear)
    }

    /// The documents have no shortcuts: a key press needn't list them first.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
                              action: UnsafeMutablePointer<Selector?>) -> Bool {
        false
    }

    @objc func openRecentDocument(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }
}
