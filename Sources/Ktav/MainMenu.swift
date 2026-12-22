import AppKit
import KtavCore

/// Builds the menu bar in code (SwiftPM cannot compile .xib files).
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
        buildInsertMenu(main)
        buildFormatMenu(main)
        buildLayoutMenu(main)
        buildViewMenu(main)
        let review = submenu(main, L("Review"))
        add(review, L("Track Changes"), #selector(DocumentWindowController.startTracking(_:)))
        add(review, L("Review Changes…"), #selector(DocumentWindowController.reviewChanges(_:)))
        review.addItem(.separator())
        add(review, L("Add Comment"), #selector(DocumentWindowController.addComment(_:)))
        add(review, L("Comments"), #selector(DocumentWindowController.showComments(_:)))
        review.addItem(.separator())
        add(review, L("Create Text Checkpoint"), #selector(DocumentWindowController.checkpoint(_:)))
        add(review, L("Compare Checkpoint"), #selector(DocumentWindowController.reviewHistory(_:)))
        add(review, L("Compare Document…"), #selector(DocumentWindowController.compareDocument(_:)))
        review.addItem(.separator())
        add(review, L("Comments and checkpoints expire on close unless saved separately."), nil).isEnabled = false
        add(review, L("Save Review Separately…"), #selector(DocumentWindowController.saveReview(_:)))
        add(review, L("Import Review…"), #selector(DocumentWindowController.loadReview(_:)))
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
        m.addItem(.separator())
        add(m, L("Close"), #selector(NSWindow.performClose(_:)), "w")
        add(m, L("Save…"), Selector(("saveDocument:")), "s")
        add(m, L("Save As…"), Selector(("saveDocumentAs:")), "s", [.command, .shift])
        add(m, L("Duplicate"), Selector(("duplicateDocument:")))
        add(m, L("Rename…"), Selector(("renameDocument:")))
        add(m, L("Move To…"), Selector(("moveDocument:")))
        add(m, L("Revert To Saved"), Selector(("revertDocumentToSaved:")))
        m.addItem(.separator())
        add(m, L("Export as PDF…"), #selector(KtavDocument.exportAsPDF(_:)), "e", [.command, .shift])
        m.addItem(.separator())
        add(m, L("Page Setup…"), #selector(DocumentWindowController.showPageSetup(_:)), "p", [.command, .shift])
        add(m, L("Print…"), Selector(("printDocument:")), "p")
    }

    // MARK: Edit

    static func buildEditMenu(_ main: NSMenu) {
        let m = submenu(main, L("Edit"))
        add(m, L("Undo"), Selector(("undo:")), "z")
        add(m, L("Redo"), Selector(("redo:")), "z", [.command, .shift])
        m.addItem(.separator())
        add(m, L("Cut"), #selector(NSText.cut(_:)), "x")
        add(m, L("Copy"), #selector(NSText.copy(_:)), "c")
        add(m, L("Paste"), #selector(NSText.paste(_:)), "v")
        add(m, L("Paste and Match Style"), #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift])
        add(m, L("Delete"), #selector(NSText.delete(_:)))
        add(m, L("Select All"), #selector(NSText.selectAll(_:)), "a")
        m.addItem(.separator())

        let find = submenu(m, L("Find"))
        add(find, L("Find…"), #selector(NSResponder.performTextFinderAction(_:)), "f", tag: NSTextFinder.Action.showFindInterface.rawValue)
        add(find, L("Find and Replace…"), #selector(NSResponder.performTextFinderAction(_:)), "f", [.command, .option], tag: NSTextFinder.Action.showReplaceInterface.rawValue)
        add(find, L("Search in Sidebar"), #selector(DocumentWindowController.searchDocument(_:)), "f", [.command, .shift])
        add(find, L("Find Next"), #selector(NSResponder.performTextFinderAction(_:)), "g", tag: NSTextFinder.Action.nextMatch.rawValue)
        add(find, L("Find Previous"), #selector(NSResponder.performTextFinderAction(_:)), "g", [.command, .shift], tag: NSTextFinder.Action.previousMatch.rawValue)
        add(find, L("Use Selection for Find"), #selector(NSResponder.performTextFinderAction(_:)), "e", tag: NSTextFinder.Action.setSearchString.rawValue)
        add(find, L("Jump to Selection"), #selector(NSResponder.centerSelectionInVisibleArea(_:)), "j")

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
    }

    // MARK: Insert

    static func buildInsertMenu(_ main: NSMenu) {
        let m = submenu(main, L("Insert"))
        add(m, L("Page Break"), #selector(EditorTextView.insertPageBreak(_:)), "\r")
        // ⇧↩ is handled by the editor itself (a menu shortcut would also fire in the find bar,
        // where Shift-Return means "previous match").
        add(m, L("Line Break"), #selector(NSResponder.insertLineBreak(_:)))
        m.addItem(.separator())
        add(m, L("Table…"), #selector(DocumentWindowController.showInsertTable(_:)))
        add(m, L("Image…"), #selector(EditorTextView.insertImageFromFile(_:)))
        add(m, L("Link…"), #selector(EditorTextView.insertLinkFromPanel(_:)), "k")
        m.addItem(.separator())
        add(m, L("Insert or Update Table of Contents"), #selector(DocumentWindowController.insertOrUpdateContents(_:)))
        add(m, L("Footnote"), #selector(DocumentWindowController.insertNote(_:)), tag: 0)
        add(m, L("Endnote"), #selector(DocumentWindowController.insertNote(_:)), tag: 1)
        m.addItem(.separator())
        add(m, L("Date"), #selector(EditorTextView.insertDate(_:)))
        add(m, L("Hebrew Date"), #selector(EditorTextView.insertHebrewDate(_:)))
        m.addItem(.separator())
        add(m, L("Special Characters & Niqqud…"), #selector(AppDelegate.showSpecialCharacters(_:)))
        add(m, L("Emoji & Symbols"), #selector(NSApplication.orderFrontCharacterPalette(_:)), " ", [.command, .control])
    }

    // MARK: Format

    static func buildFormatMenu(_ main: NSMenu) {
        let m = submenu(main, L("Format"))
        let fm = NSFontManager.shared

        let font = submenu(m, L("Font"))
        add(font, L("Show Fonts"), #selector(NSFontManager.orderFrontFontPanel(_:)), "t", target: fm)
        add(font, L("Bold"), #selector(EditorTextView.toggleBold(_:)), "b")
        add(font, L("Italic"), #selector(EditorTextView.toggleItalic(_:)), "i")
        add(font, L("Underline"), #selector(NSText.underline(_:)), "u")
        add(font, L("Strikethrough"), #selector(EditorTextView.toggleStrikethrough(_:)), "x", [.command, .shift])
        font.addItem(.separator())
        add(font, L("Bigger"), #selector(EditorTextView.increaseFontSize(_:)), "+")
        // ⌘= (no Shift) is what most people press for "bigger": a hidden alternate item.
        let biggerAlternate = add(font, L("Bigger"), #selector(EditorTextView.increaseFontSize(_:)), "=")
        biggerAlternate.isHidden = true
        biggerAlternate.allowsKeyEquivalentWhenHidden = true
        add(font, L("Smaller"), #selector(EditorTextView.decreaseFontSize(_:)), "-")
        font.addItem(.separator())
        add(font, L("Superscript"), #selector(NSTextView.superscript(_:)), "=", [.command, .control])
        add(font, L("Subscript"), Selector(("subscript:")), "-", [.command, .control])
        add(font, L("Baseline"), #selector(NSTextView.unscript(_:)))
        font.addItem(.separator())
        add(font, L("Show Colors"), #selector(NSApplication.orderFrontColorPanel(_:)), "c", [.command, .shift])
        add(font, L("Copy Style"), #selector(NSTextView.copyFont(_:)), "c", [.command, .option])
        add(font, L("Paste Style"), #selector(NSTextView.pasteFont(_:)), "v", [.command, .option])

        let styles = submenu(m, L("Styles"))
        for (i, s) in StyleCatalog.all.enumerated() {
            let keyEq: String
            switch s.id {
            case "Normal": keyEq = "0"
            case "Heading1": keyEq = "1"
            case "Heading2": keyEq = "2"
            case "Heading3": keyEq = "3"
            default: keyEq = ""
            }
            add(styles, L(s.name), #selector(EditorTextView.applyStyleFromSender(_:)), keyEq, [.command, .option], tag: i, represented: s.id)
        }
        styles.addItem(.separator())
        let save = submenu(styles, L("Save Character Style"))
        let apply = submenu(styles, L("Apply Character Style"))
        for (index, title) in [L("Style 1"), L("Style 2"), L("Style 3")].enumerated() {
            add(save, title, #selector(EditorTextView.saveCharacterStyle(_:)), tag: index)
            add(apply, title, #selector(EditorTextView.applyCharacterStyle(_:)), tag: index)
        }
        let picture = submenu(m, L("Position Image"))
        for (index, title) in [L("Align Left"), L("Center"), L("Align Right")].enumerated() {
            add(picture, title, #selector(EditorTextView.positionImage(_:)), tag: index)
        }
        add(m, L("Clear Formatting"), #selector(EditorTextView.clearFormatting(_:)))
        m.addItem(.separator())

        let direction = submenu(m, L("Text Direction"))
        add(direction, L("Right to Left"), #selector(EditorTextView.makeParagraphsRightToLeft(_:)), key(NSRightArrowFunctionKey), [.command, .control])
        add(direction, L("Left to Right"), #selector(EditorTextView.makeParagraphsLeftToRight(_:)), key(NSLeftArrowFunctionKey), [.command, .control])
        add(direction, L("Automatic (by first letter)"), #selector(EditorTextView.makeParagraphsNaturalDirection(_:)))

        let align = submenu(m, L("Alignment"))
        add(align, L("Align Left"), #selector(NSText.alignLeft(_:)), "{")
        add(align, L("Center"), #selector(NSText.alignCenter(_:)), "|")
        add(align, L("Justify"), #selector(NSTextView.alignJustified(_:)))
        add(align, L("Align Right"), #selector(NSText.alignRight(_:)), "}")

        let lists = submenu(m, L("Lists"))
        add(lists, L("Bullets"), #selector(EditorTextView.toggleBulletList(_:)), "l", [.command, .option])
        add(lists, L("Numbering"), #selector(EditorTextView.toggleNumberedList(_:)))
        add(lists, L("Hebrew Numbering (א, ב, ג)"), #selector(EditorTextView.toggleHebrewList(_:)))
        lists.addItem(.separator())
        add(lists, L("List Options…"), #selector(NSTextView.orderFrontListPanel(_:)))

        add(m, L("Increase Indent"), #selector(EditorTextView.increaseIndent(_:)), "]")
        add(m, L("Decrease Indent"), #selector(EditorTextView.decreaseIndent(_:)), "[")

        add(m, L("Paragraph Options…"), #selector(EditorTextView.paragraphOptions(_:)))
        let spacing = submenu(m, L("Line Spacing"))
        for (title, tag) in [("1.0", 100), ("1.15", 115), ("1.5", 150), ("2.0", 200), ("2.5", 250), ("3.0", 300)] {
            add(spacing, title, #selector(EditorTextView.setLineSpacing(_:)), tag: tag)
        }
        spacing.addItem(.separator())
        add(spacing, L("Spacing Options…"), #selector(NSTextView.orderFrontSpacingPanel(_:)))

        m.addItem(.separator())
        let table = submenu(m, L("Edit Table"))
        let edits: [(String, EditorTextView.TableEdit)] = [
            (L("Insert Row Below"), .rowBelow), (L("Insert Column After"), .columnAfter),
            (L("Widen Column"), .wider), (L("Narrow Column"), .narrower),
            (L("Distribute Columns Evenly"), .distribute),
            (L("Delete Row"), .deleteRow), (L("Delete Column"), .deleteColumn)
        ]
        for (title, action) in edits {
            add(table, title, #selector(EditorTextView.editTable(_:)), tag: action.rawValue)
        }
        add(m, L("Table Options…"), #selector(NSTextView.orderFrontTablePanel(_:)))
        add(m, L("Copy Paragraph Format"), #selector(NSText.copyRuler(_:)), "c", [.command, .control])
        add(m, L("Paste Paragraph Format"), #selector(NSText.pasteRuler(_:)), "v", [.command, .control])
    }

    // MARK: Layout

    static func buildLayoutMenu(_ main: NSMenu) {
        let m = submenu(main, L("Layout"))
        add(m, L("Page Setup…"), #selector(DocumentWindowController.showPageSetup(_:)))
        add(m, L("Header & Footer…"), #selector(DocumentWindowController.showHeaderFooter(_:)))
        m.addItem(.separator())
        let size = submenu(m, L("Page Size"))
        for (i, p) in PaperSize.allCases.enumerated() {
            add(size, p.displayName, #selector(DocumentWindowController.setPaperSize(_:)), tag: i)
        }
        let orient = submenu(m, L("Orientation"))
        add(orient, L("Portrait"), #selector(DocumentWindowController.setPageOrientation(_:)), tag: 0)
        add(orient, L("Landscape"), #selector(DocumentWindowController.setPageOrientation(_:)), tag: 1)
        let margins = submenu(m, L("Margins"))
        for (i, name) in ["Normal margins", "Narrow margins", "Moderate margins", "Wide margins"].enumerated() {
            add(margins, L(name), #selector(DocumentWindowController.setMarginsPreset(_:)), tag: i)
        }
    }

    // MARK: View

    static func buildViewMenu(_ main: NSMenu) {
        let m = submenu(main, L("View"))
        add(m, L("Page Layout"), #selector(DocumentWindowController.setViewModePage(_:)), "p", [.command, .option])
        add(m, L("Draft"), #selector(DocumentWindowController.setViewModeDraft(_:)), "n", [.command, .option])
        m.addItem(.separator())
        // ⌘> / ⌘< as in Pages (⌥⌘= / ⌥⌘- belong to macOS Accessibility Zoom).
        add(m, L("Zoom In"), #selector(DocumentWindowController.zoomIn(_:)), ">")
        add(m, L("Zoom Out"), #selector(DocumentWindowController.zoomOut(_:)), "<")
        add(m, L("Actual Size"), #selector(DocumentWindowController.zoomActualSize(_:)), "0")
        add(m, L("Fit Page Width"), #selector(DocumentWindowController.zoomFitWidth(_:)))
        m.addItem(.separator())
        add(m, L("Navigation Sidebar"), #selector(DocumentWindowController.toggleNavigation(_:)))
        add(m, L("Notes"), #selector(DocumentWindowController.showNotes(_:)))
        add(m, L("Show Ribbon"), #selector(DocumentWindowController.toggleRibbon(_:)), "r", [.command, .option])
        add(m, L("Show Ruler"), #selector(NSText.toggleRuler(_:)), "r", [.command, .control])
        add(m, L("Show Formatting Marks"), #selector(DocumentWindowController.toggleFormattingMarks(_:)), "8")
        add(m, L("Show Status Bar"), #selector(DocumentWindowController.toggleStatusBar(_:)))
        m.addItem(.separator())
        add(m, L("Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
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
        add(m, L("Zoom"), #selector(NSWindow.performZoom(_:)))
        m.addItem(.separator())
        add(m, L("Bring All to Front"), #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = m
    }

    static func buildHelpMenu(_ main: NSMenu) {
        let m = submenu(main, L("Help"))
        add(m, L("Keyboard Shortcuts"), #selector(AppDelegate.showKeyboardShortcuts(_:)))
        add(m, L("Ktav Guide"), #selector(AppDelegate.openReadme(_:)))
        NSApp.helpMenu = m
    }
}
