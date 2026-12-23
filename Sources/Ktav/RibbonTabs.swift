import AppKit
import CoreText
import KtavCore

/// The content of the ribbon tabs. Every control sends a selector of the action contract
/// (docs/ARCHITECTURE.md); selectors implemented elsewhere are named by string, so the ribbon
/// compiles on its own and simply shows them disabled until a responder implements them.
extension RibbonView {

    private func gap(_ w: CGFloat = 4) -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: w).isActive = true
        v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return v
    }

    // MARK: - Home

    func buildHome(_ tab: RibbonTab) {
        // Clipboard
        let paste = button(.large, .split, L("Paste"), .symbol("doc.on.clipboard", "▤", accent: true), "paste:",
                           tip: RibbonTip(L("Paste"), "⌘V", L("Add content from the Clipboard to your document.")),
                           menu: { [weak self] in
                               guard let self else { return nil }
                               let m = NSMenu()
                               m.addItem(self.menuItem(L("Paste"), "paste:"))
                               m.addItem(self.menuItem(L("Keep Text Only"), "pasteAsPlainText:"))
                               return m
                           })
        let cut = button(.small, .push, L("Cut"), .symbol("scissors", "✂"), "cut:",
                         tip: RibbonTip(L("Cut"), "⌘X", L("Remove the selection and put it on the Clipboard.")))
        let copy = button(.small, .push, L("Copy"), .symbol("doc.on.doc", "⧉"), "copy:",
                          tip: RibbonTip(L("Copy"), "⌘C", L("Put a copy of the selection on the Clipboard.")))
        // Shown pressed while the painter is armed (or locked by a double-click), as in Word.
        let painter = button(.small, .push, L("Format Painter"), .symbol("paintbrush.pointed", "🖌", accent: true), "formatPainter:",
                             tip: RibbonTip(L("Format Painter"), nil, L("Copy the formatting of the selection and apply it to the next text you select.")),
                             stateFromValidation: true)
        let clipboard = group(L("Clipboard"), icon: paste.icon, hstack([paste, vstack([cut, copy, painter])], spacing: 4))
        clipboard.compactButtons = [cut, copy, painter]

        // Font
        fontBox = RibbonComboField(width: 128, accessibilityLabel: L("Font"))
        fontBox.tip = RibbonTip(L("Font"), nil, L("Pick a new font for your text."))
        fontBox.menuProvider = { [weak self] in self?.fontMenu() }
        fontBox.onCommit = { [weak self] name in self?.applyFontName(name) }
        fontBox.completion = { FontMenus.completion(for: $0) }
        register(fontBox, "applyFontFamily:")
        sizeBox = RibbonComboField(width: 48, accessibilityLabel: L("Font Size"))
        sizeBox.tip = RibbonTip(L("Font Size"), nil, L("Change the size of your text."))
        sizeBox.menuProvider = { [weak self] in self?.sizeMenu() }
        sizeBox.onCommit = { [weak self] text in self?.applySize(text) }
        register(sizeBox, "applyFontSizeFromSender:")
        let grow = button(.small, .push, "", Icons.growFont, "increaseFontSize:",
                          tip: RibbonTip(L("Increase Font Size"), "⌘>", L("Make your text a bit bigger.")))
        let shrink = button(.small, .push, "", Icons.shrinkFont, "decreaseFontSize:",
                            tip: RibbonTip(L("Decrease Font Size"), "⌘<", L("Make your text a bit smaller.")))
        let changeCase = button(.small, .menu, "", Icons.changeCase, nil,
                                tip: RibbonTip(L("Change Case"), nil, L("Change the selected text to uppercase, lowercase, or other common capitalizations.")),
                                validate: "changeCase:", menu: { [weak self] in self?.changeCaseMenu() })
        let clear = button(.small, .push, "", Icons.clearFormatting, "clearFormatting:",
                           tip: RibbonTip(L("Clear All Formatting"), nil, L("Remove all formatting from the selection, leaving only the normal, unformatted text.")))
        let row1 = hstack([fontBox, sizeBox, gap(), grow, shrink, changeCase, clear])
        row1.setCustomSpacing(3, after: fontBox)

        boldButton = button(.small, .toggle, "", Icons.bold, "toggleBold:",
                            tip: RibbonTip(L("Bold"), "⌘B", L("Make your text bold.")))
        italicButton = button(.small, .toggle, "", Icons.italic, "toggleItalic:",
                              tip: RibbonTip(L("Italic"), "⌘I", L("Italicize your text.")))
        let doubleUnderline = Selector(("toggleDoubleUnderline:"))
        if EditorTextView.instancesRespond(to: doubleUnderline) {
            underlineButton = button(.small, .split, "", Icons.underline, "underline:",
                                     tip: RibbonTip(L("Underline"), "⌘U", L("Underline your text.")),
                                     menu: { [weak self] in
                                         guard let self else { return nil }
                                         let m = NSMenu()
                                         m.addItem(self.menuItem(L("Underline"), "underline:"))
                                         m.addItem(self.menuItem(L("Double Underline"), "toggleDoubleUnderline:"))
                                         return m
                                     })
        } else {
            underlineButton = button(.small, .toggle, "", Icons.underline, "underline:",
                                     tip: RibbonTip(L("Underline"), "⌘U", L("Underline your text.")))
        }
        strikeButton = button(.small, .toggle, "", Icons.strikethrough, "toggleStrikethrough:",
                              tip: RibbonTip(L("Strikethrough"), "⇧⌘X", L("Cross something out by drawing a line through it.")))
        subscriptButton = button(.small, .toggle, "", Icons.subscriptIcon, "toggleSubscript:",
                                 tip: RibbonTip(L("Subscript"), "⌘=", L("Type very small letters just below the line of text.")))
        superscriptButton = button(.small, .toggle, "", Icons.superscriptIcon, "toggleSuperscript:",
                                   tip: RibbonTip(L("Superscript"), "⇧⌘=", L("Type very small letters just above the line of text.")))

        highlightButton = button(.small, .split, "", Icons.highlight, nil,
                                 tip: RibbonTip(L("Text Highlight Color"), nil, L("Make your text stand out by highlighting it in a bright color.")),
                                 validate: "applyHighlight:", dropdown: { [weak self] b in self?.showHighlightPicker(from: b) })
        highlightButton.target = self
        highlightButton.action = #selector(applyLastHighlight(_:))
        highlightButton.hasColorBar = true
        highlightButton.barColor = Self.lastHighlight
        fontColorButton = button(.small, .split, "", Icons.fontColor, nil,
                                 tip: RibbonTip(L("Font Color"), nil, L("Change the color of your text.")),
                                 validate: "applyTextColor:", dropdown: { [weak self] b in self?.showFontColorPicker(from: b) })
        fontColorButton.target = self
        fontColorButton.action = #selector(applyLastFontColor(_:))
        fontColorButton.hasColorBar = true
        fontColorButton.barColor = Self.lastFontColor ?? .black
        let row2 = hstack([boldButton, italicButton, underlineButton, strikeButton, subscriptButton, superscriptButton, gap(6),
                           highlightButton, fontColorButton])
        let fontGroup = group(L("Font"), icon: Icons.fontColor, vstack([row1, row2], spacing: 6),
                              launcher: (RibbonTip(L("Font"), "⌘D", L("Show the Fonts window for more font options.")), { [weak self] in
                                  self?.controller?.focusEditor()
                                  NSFontManager.shared.orderFrontFontPanel(nil)
                              }))

        // Paragraph
        bulletsButton = button(.small, .split, "", Icons.bullets, "toggleBulletList:",
                               tip: RibbonTip(L("Bullets"), "⌥⌘L", L("Create a bulleted list.")),
                               dropdown: { [weak self] b in self?.showBulletLibrary(from: b) })
        numberingButton = button(.small, .split, "", Icons.numbering, "toggleNumberedList:",
                                 tip: RibbonTip(L("Numbering"), nil, L("Create a numbered list.")),
                                 dropdown: { [weak self] b in self?.showNumberingLibrary(from: b) })
        numberingButton.target = self
        numberingButton.action = #selector(toggleNumbering(_:))
        let outdent = button(.small, .push, "", Icons.decreaseIndent, "decreaseIndent:",
                             tip: RibbonTip(L("Decrease Indent"), "⌘[", L("Move your paragraph closer to the margin.")))
        let indent = button(.small, .push, "", Icons.increaseIndent, "increaseIndent:",
                            tip: RibbonTip(L("Increase Indent"), "⌘]", L("Move your paragraph farther away from the margin.")))
        let marks = button(.small, .toggle, "", Icons.showMarks, "toggleFormattingMarks:",
                           tip: RibbonTip(L("Show/Hide ¶"), "⌘8", L("Show paragraph marks and other hidden formatting symbols.")),
                           stateFromValidation: true)
        let pRow1 = hstack([bulletsButton, numberingButton, gap(), outdent, indent, gap(), marks])

        alignButtons = [
            button(.small, .toggle, "", Icons.alignLeft, "alignLeft:", tip: RibbonTip(L("Align Left"), "⌘L", L("Align your content with the left margin."))),
            button(.small, .toggle, "", Icons.alignCenter, "alignCenter:", tip: RibbonTip(L("Center"), "⌘E", L("Center your content on the page."))),
            button(.small, .toggle, "", Icons.alignRight, "alignRight:", tip: RibbonTip(L("Align Right"), "⌘R", L("Align your content with the right margin."))),
            button(.small, .toggle, "", Icons.justify, "alignJustified:", tip: RibbonTip(L("Justify"), "⌘J", L("Distribute your text evenly between the margins."))),
        ]
        // Left / center / right are physical positions: the order stays in the Hebrew interface.
        let alignStack = hstack(alignButtons)
        alignStack.userInterfaceLayoutDirection = .leftToRight
        let ltr = button(.small, .toggle, "", Icons.direction(rtl: false), "makeParagraphsLeftToRight:",
                         tip: RibbonTip(L("Left-to-Right Text Direction"), "⌃⌘←", L("Make the paragraph flow from left to right (English).")))
        let rtl = button(.small, .toggle, "", Icons.direction(rtl: true), "makeParagraphsRightToLeft:",
                         tip: RibbonTip(L("Right-to-Left Text Direction"), "⌃⌘→", L("Make the paragraph flow from right to left (Hebrew).")))
        directionButtons.append((rtl: rtl, ltr: ltr))
        let directionStack = hstack([ltr, rtl])
        directionStack.userInterfaceLayoutDirection = .leftToRight
        let spacing = button(.small, .menu, "", Icons.lineSpacing, nil,
                             tip: RibbonTip(L("Line and Paragraph Spacing"), nil, L("Choose how much space appears between lines of text or between paragraphs.")),
                             validate: "setLineSpacing:", menu: { [weak self] in self?.lineSpacingMenu() })
        if let last = buildingTab?.validated.indices.last {
            buildingTab?.validated[last] = Validated(view: spacing, selector: Selector(("setLineSpacing:")), tag: 100, represented: nil,
                                                     stateFromValidation: false)
        }
        let pRow2 = hstack([alignStack, gap(6), directionStack, gap(6), spacing])
        let paragraphGroup = group(L("Paragraph"), icon: Icons.alignLeft, vstack([pRow1, pRow2], spacing: 6),
                                   launcher: (RibbonTip(L("Paragraph Settings"), "⌥⌘M", L("Fine-tune indents, spacing, alignment and direction.")), { [weak self] in
                                       self?.perform("showParagraphDialog:")
                                   }))

        // Styles
        gallery = StyleGalleryView(frame: NSRect(x: 0, y: 0, width: 200, height: 62))
        gallery.onApply = { [weak self] id in self?.perform("applyStyleFromSender:", represented: id) }
        gallery.onMore = { [weak self] view in self?.showStylesMenu(from: view) }
        register(gallery, "applyStyleFromSender:")
        let styles = group(L("Styles"), icon: Icons.stylesIcon, gallery,
                           launcher: (RibbonTip(L("Styles"), nil, L("Show all the styles of this document.")), { [weak self] in
                               guard let self else { return }
                               self.showStylesMenu(from: self.gallery)
                           }))
        styles.flexible = gallery
        styles.collapsedDropdown = { [weak self] b in self?.showStylesMenu(from: b) }

        // Editing
        let find = button(.small, .split, L("Find"), .symbol("magnifyingglass", "⌕"), "performTextFinderAction:",
                          tag: NSTextFinder.Action.showFindInterface.rawValue,
                          tip: RibbonTip(L("Find"), nil, L("Find text in the document.")),
                          menu: { [weak self] in self?.findMenu() })
        let replace = button(.small, .push, L("Replace"), .symbol("arrow.2.squarepath", "⇄"), "performTextFinderAction:",
                             tag: NSTextFinder.Action.showReplaceInterface.rawValue,
                             tip: RibbonTip(L("Replace"), "⌥⌘F", L("Search for text you'd like to change and replace it with something else.")))
        let select = button(.small, .menu, L("Select"), .symbol("cursorarrow", "↖"), nil,
                            tip: RibbonTip(L("Select"), nil, L("Select text in your document.")), validate: "selectAll:",
                            menu: { [weak self] in
                                guard let self else { return nil }
                                let m = NSMenu()
                                m.addItem(self.menuItem(L("Select All"), "selectAll:"))
                                return m
                            })
        let editing = group(L("Editing"), icon: .symbol("magnifyingglass", "⌕"), vstack([find, replace, select]))
        editing.compactButtons = [find, replace, select]

        tab.reductions = [(clipboard, .compact), (editing, .compact), (editing, .collapsed), (clipboard, .collapsed),
                          (styles, .collapsed), (paragraphGroup, .collapsed), (fontGroup, .collapsed)]
    }

    // MARK: Home: actions and dropdowns

    @objc func applyLastHighlight(_ sender: Any?) {
        perform("applyHighlight:", represented: Self.lastHighlight)
    }

    @objc func applyLastFontColor(_ sender: Any?) {
        perform("applyTextColor:", represented: Self.lastFontColor)
    }

    /// Home ▸ Numbering (main part). The button is lit for any numbered list, but the editor's
    /// `toggleNumberedList:` only removes decimal numbering (on a Hebrew-letter list it would start
    /// a new decimal list): in a Hebrew list the click sends `toggleHebrewList:`, which removes it.
    @objc func toggleNumbering(_ sender: Any?) {
        let kind = controller?.formattingTextView?.formattingState().listKind ?? state.listKind
        perform(kind == .hebrew ? "toggleHebrewList:" : "toggleNumberedList:")
    }

    func showHighlightPicker(from button: RibbonButton) {
        let panel = RibbonColors.highlightPanel(current: state.highlightColor) { [weak self] color in
            Self.lastHighlight = color
            self?.highlightButton.barColor = color
            self?.perform("applyHighlight:", represented: color)
        }
        RibbonPopover.show(panel, relativeTo: button)
    }

    func showFontColorPicker(from button: RibbonButton) {
        let current = state.textColor
        let panel = RibbonColors.fontColorPanel(current: current, onPick: { [weak self] color in
            self?.useFontColor(color)
        }, onMore: { [weak self] in
            // The Colors panel stays open while the user moves between windows: a colour picked
            // later goes to the document window in front then (the panel never becomes main), not
            // to the window that opened it.
            ColorPanelRelay.shared.open(initial: current) { [weak self] color in
                let main = (NSApp.mainWindow?.windowController as? DocumentWindowController)?.ribbon
                (main ?? self)?.useFontColor(color)
            }
        })
        RibbonPopover.show(panel, relativeTo: button)
    }

    private func useFontColor(_ color: NSColor?) {
        Self.lastFontColor = color
        fontColorButton.barColor = color ?? .black
        perform("applyTextColor:", represented: color)
    }

    func applyFontName(_ name: String) {
        let family = FontMenus.resolve(name)
        FontMenus.noteRecent(family)
        fontBox.field.stringValue = family
        perform("applyFontFamily:", represented: family)
    }

    func applySize(_ text: String) {
        let cleaned = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Double(cleaned), v >= 1, v <= 1638 else {
            NSSound.beep()
            sizeBox.field.stringValue = Self.sizeText(state.fontSize)
            return
        }
        perform("applyFontSizeFromSender:", represented: NSNumber(value: (v * 2).rounded() / 2))
    }

    @objc private func fontChosen(_ item: NSMenuItem) {
        guard let family = item.representedObject as? String else { return }
        applyFontName(family)
    }

    @objc private func sizeChosen(_ item: NSMenuItem) {
        guard let n = item.representedObject as? NSNumber else { return }
        sizeBox.field.stringValue = Self.sizeText(CGFloat(n.doubleValue))
        perform("applyFontSizeFromSender:", represented: n)
    }

    /// Fonts rendered in their own face: Recently Used, Fonts with Hebrew, All Fonts.
    func fontMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        let current = state.fontFamily
        func header(_ title: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor,
            ])
            item.isEnabled = false
            m.addItem(item)
        }
        func add(_ family: String) {
            let item = NSMenuItem(title: family, action: #selector(fontChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = family
            item.attributedTitle = FontMenus.title(family)
            item.state = family == current ? .on : .off
            m.addItem(item)
        }
        let installed = Set(FontMenus.families)
        let recent = FontMenus.recent.filter { installed.contains($0) }
        if !recent.isEmpty {
            header(L("Recently Used Fonts"))
            recent.forEach(add)
            m.addItem(.separator())
        }
        let hebrew = TextDefaults.hebrewCapableFamilies
        if !hebrew.isEmpty {
            header(L("Fonts with Hebrew"))
            hebrew.forEach(add)
            m.addItem(.separator())
        }
        header(L("All Fonts"))
        FontMenus.families.forEach(add)
        return m
    }

    func sizeMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        for size in TextDefaults.fontSizes {
            let item = NSMenuItem(title: Self.sizeText(size), action: #selector(sizeChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: Double(size))
            item.state = abs(size - state.fontSize) < 0.01 ? .on : .off
            m.addItem(item)
        }
        return m
    }

    func changeCaseMenu() -> NSMenu {
        let m = NSMenu()
        let titles = [L("Sentence case."), L("lowercase"), L("UPPERCASE"), L("Capitalize Each Word"), L("tOGGLE cASE")]
        for (i, t) in titles.enumerated() { m.addItem(menuItem(t, "changeCase:", tag: i)) }
        return m
    }

    func lineSpacingMenu() -> NSMenu {
        let m = NSMenu()
        for (title, tag) in [("1.0", 100), ("1.15", 115), ("1.5", 150), ("2.0", 200), ("2.5", 250), ("3.0", 300)] {
            m.addItem(menuItem(title, "setLineSpacing:", tag: tag))
        }
        m.addItem(.separator())
        m.addItem(menuItem(L("Line Spacing Options…"), "showParagraphDialog:"))
        m.addItem(.separator())
        m.addItem(menuItem(state.spaceBefore > 0 ? L("Remove Space Before Paragraph") : L("Add Space Before Paragraph"),
                           "toggleSpaceBeforeParagraph:"))
        m.addItem(menuItem(state.spaceAfter > 0 ? L("Remove Space After Paragraph") : L("Add Space After Paragraph"),
                           "toggleSpaceAfterParagraph:"))
        return m
    }

    func findMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(menuItem(L("Find"), "performTextFinderAction:", tag: NSTextFinder.Action.showFindInterface.rawValue))
        m.addItem(menuItem(L("Replace"), "performTextFinderAction:", tag: NSTextFinder.Action.showReplaceInterface.rawValue))
        m.addItem(.separator())
        m.addItem(menuItem(L("Search in Document"), "focusSearchField:"))
        return m
    }

    func showBulletLibrary(from button: RibbonButton) {
        let rtl = state.resolvedDirection == .rightToLeft
        let tiles = ListLibrary.bullets.map { bullet -> TileGridView.Tile in
            TileGridView.Tile(toolTip: nil, draw: { r, hovered in
                TileGridView.drawBox(r, hovered: hovered, selected: false)
                ListPreviews.drawBullet(bullet, in: r, rtl: rtl)
            }, action: { [weak self] in self?.perform("applyBulletStyle:", represented: bullet) })
        }
        let panel = PickerPanel(rows: [
            .header(L("Bullet Library")),
            .view(TileGridView(tiles: tiles, columns: 4, tileSize: NSSize(width: 50, height: 50), hSpacing: 6, vSpacing: 6, inset: 8)),
        ])
        RibbonPopover.show(panel, relativeTo: button)
    }

    func showNumberingLibrary(from button: RibbonButton) {
        let tiles = ListLibrary.NumberingStyle.allCases.map { style -> TileGridView.Tile in
            TileGridView.Tile(toolTip: ListPreviews.numberingName(style), draw: { r, hovered in
                TileGridView.drawBox(r, hovered: hovered, selected: false)
                ListPreviews.drawNumbering(style, in: r)
            }, action: { [weak self] in self?.perform("applyNumberingStyle:", represented: style.rawValue) })
        }
        let panel = PickerPanel(rows: [
            .header(L("Numbering Library")),
            .view(TileGridView(tiles: tiles, columns: 4, tileSize: NSSize(width: 64, height: 64), hSpacing: 6, vSpacing: 6, inset: 8)),
            .separator,
            .command(L("Restart Numbering"), nil, checked: false, { [weak self] in self?.perform("restartNumbering:") }),
            .command(L("Continue Numbering"), nil, checked: false, { [weak self] in self?.perform("continueNumbering:") }),
        ])
        RibbonPopover.show(panel, relativeTo: button)
    }

    func showStylesMenu(from view: NSView) {
        let m = NSMenu()
        for style in gallery.galleryStyles {
            let title = NSAttributedString(string: L(style.displayName), attributes: StyleGalleryView.menuAttributes(for: style))
            let item = menuItem(L(style.displayName), "applyStyleFromSender:", represented: style.id, attributedTitle: title)
            m.addItem(item)
        }
        m.addItem(.separator())
        m.addItem(menuItem(L("Clear Formatting"), "clearFormatting:"))
        m.userInterfaceLayoutDirection = view.userInterfaceLayoutDirection
        let y = view.isFlipped ? view.bounds.height + 2 : -2
        m.popUp(positioning: nil, at: NSPoint(x: view.isRTLLayout ? view.bounds.width : 0, y: y), in: view)
    }

    // MARK: - Insert

    func buildInsert(_ tab: RibbonTab) {
        let blank = button(.large, .push, L("Blank Page"), Icons.blankPage, "insertBlankPage:",
                           tip: RibbonTip(L("Blank Page"), nil, L("Add a new blank page at the cursor position.")))
        let pageBreak = button(.large, .push, L("Page Break"), Icons.pageBreak, "insertPageBreak:",
                               tip: RibbonTip(L("Page Break"), "⌘↩", L("End the current page here and move to the next page.")))
        let pages = group(L("Pages"), icon: Icons.blankPage, hstack([blank, pageBreak]))

        let table = button(.large, .menu, L("Table"), Icons.table, nil,
                           tip: RibbonTip(L("Add a Table"), nil, L("Organize information in a table.")),
                           validate: "insertPageBreak:", dropdown: { [weak self] b in self?.showTableGrid(from: b) })
        let tables = group(L("Tables"), icon: Icons.table, table)

        let pictures = button(.large, .push, L("Pictures"), .symbol("photo", "▣", accent: true), "insertImageFromFile:",
                              tip: RibbonTip(L("Insert Pictures"), nil, L("Insert pictures from your computer.")))
        let illustrations = group(L("Illustrations"), icon: pictures.icon, pictures)

        let link = button(.large, .push, L("Link"), .symbol("link", "⛓"), "insertLinkFromPanel:",
                          tip: RibbonTip(L("Add a Link"), "⌘K", L("Create a link to a webpage or a file.")))
        let links = group(L("Links"), icon: link.icon, link)

        let hf = group(L("Header & Footer"), icon: Icons.header, hstack(headerFooterButtons()))

        let date = button(.large, .menu, L("Date & Time"), .symbol("calendar", "31", accent: true), nil,
                          tip: RibbonTip(L("Date & Time"), nil, L("Insert today's date or today's Hebrew date.")),
                          validate: "insertDate:", menu: { [weak self] in self?.dateMenu() })
        let text = group(L("Text"), icon: date.icon, date)

        let symbol = button(.large, .menu, L("Symbol"), .text("Ω", WordTheme.font(25)), nil,
                            tip: RibbonTip(L("Symbol"), nil, L("Add symbols that aren't on your keyboard: currency, copyright, Hebrew marks and more.")),
                            validate: "insertSymbolFromSender:", dropdown: { [weak self] b in self?.showSymbolPicker(from: b) })
        if let last = buildingTab?.validated.indices.last {
            buildingTab?.validated[last] = Validated(view: symbol, selector: Selector(("insertSymbolFromSender:")), tag: 0,
                                                     represented: "₪", stateFromValidation: false)
        }
        let emoji = button(.large, .push, L("Emoji"), .symbol("face.smiling", "☺"), "orderFrontCharacterPalette:",
                           tip: RibbonTip(L("Emoji & Symbols"), "⌃⌘Space", L("Open the Character Viewer.")))
        let symbols = group(L("Symbols"), icon: symbol.icon, hstack([symbol, emoji]))

        tab.reductions = [(symbols, .collapsed), (text, .collapsed), (links, .collapsed), (illustrations, .collapsed),
                          (pages, .collapsed), (tables, .collapsed), (hf, .collapsed)]
    }

    /// Header ▾, Footer ▾ and Page Number ▾ (Insert tab and the Header & Footer tab).
    private func headerFooterButtons() -> [RibbonButton] {
        let header = button(.large, .menu, L("Header"), Icons.header, nil,
                            tip: RibbonTip(L("Header"), nil, L("Edit the header. Its content appears at the top of each printed page.")),
                            validate: "editHeader:", menu: { [weak self] in self?.headerFooterMenu(header: true) })
        let footer = button(.large, .menu, L("Footer"), Icons.footer, nil,
                            tip: RibbonTip(L("Footer"), nil, L("Edit the footer. Its content appears at the bottom of each printed page.")),
                            validate: "editFooter:", menu: { [weak self] in self?.headerFooterMenu(header: false) })
        let pageNumber = button(.large, .menu, L("Page Number"), Icons.pageNumber, nil,
                                tip: RibbonTip(L("Page Number"), nil, L("Number the pages in your document.")),
                                validate: "insertPageNumber:", menu: { [weak self] in self?.pageNumberMenu() })
        return [header, footer, pageNumber]
    }

    func headerFooterMenu(header: Bool) -> NSMenu {
        let m = NSMenu()
        m.addItem(menuItem(header ? L("Edit Header") : L("Edit Footer"), header ? "editHeader:" : "editFooter:"))
        m.addItem(menuItem(header ? L("Remove Header") : L("Remove Footer"), header ? "removeHeader:" : "removeFooter:"))
        m.addItem(.separator())
        m.addItem(menuItem(L("Header & Footer Settings…"), "showHeaderFooter:"))
        return m
    }

    func pageNumberMenu() -> NSMenu {
        let m = NSMenu()
        let simple = "{page}"
        let xOfY = isHebrewUI ? "עמוד {page} מתוך {pages}" : "Page {page} of {pages}"
        func positions(_ format: String, tags: [Int]) -> NSMenu {
            let sub = NSMenu()
            for (title, tag) in zip([L("Left"), L("Center"), L("Right")], tags) {
                sub.addItem(menuItem(title, "insertPageNumber:", tag: tag, represented: format))
            }
            return sub
        }
        let top = NSMenuItem(title: L("Top of Page"), action: nil, keyEquivalent: "")
        top.submenu = positions(simple, tags: [0, 1, 2])
        m.addItem(top)
        let bottom = NSMenuItem(title: L("Bottom of Page"), action: nil, keyEquivalent: "")
        bottom.submenu = positions(simple, tags: [3, 4, 5])
        m.addItem(bottom)
        let pageOf = NSMenuItem(title: L("Page X of Y"), action: nil, keyEquivalent: "")
        let pageOfMenu = NSMenu()
        let topOf = NSMenuItem(title: L("Top of Page"), action: nil, keyEquivalent: "")
        topOf.submenu = positions(xOfY, tags: [0, 1, 2])
        let bottomOf = NSMenuItem(title: L("Bottom of Page"), action: nil, keyEquivalent: "")
        bottomOf.submenu = positions(xOfY, tags: [3, 4, 5])
        pageOfMenu.addItem(topOf)
        pageOfMenu.addItem(bottomOf)
        pageOf.submenu = pageOfMenu
        m.addItem(pageOf)
        m.addItem(.separator())
        m.addItem(menuItem(L("Remove Page Numbers"), "removePageNumbers:"))
        m.addItem(.separator())
        m.addItem(menuItem(L("Header & Footer Settings…"), "showHeaderFooter:"))
        return m
    }

    func dateMenu() -> NSMenu {
        let m = NSMenu()
        let now = Date()
        let gregorian = DateText.gregorian(now, localeIdentifier: isHebrewUI ? "he_IL" : (Locale.current.identifier))
        m.addItem(menuItem(L("Date"), "insertDate:", attributedTitle: RibbonMenuImages.twoLineTitle(L("Date"), gregorian)))
        m.addItem(menuItem(L("Hebrew Date"), "insertHebrewDate:",
                           attributedTitle: RibbonMenuImages.twoLineTitle(L("Hebrew Date"), DateText.hebrewCalendar(now))))
        return m
    }

    func showTableGrid(from button: RibbonButton) {
        let grid = TableGridPickerView { [weak self] rows, columns in
            self?.controller?.insertTable(rows: rows, columns: columns)
        }
        let panel = PickerPanel(rows: [
            .view(grid),
            .separator,
            .command(L("Insert Table…"), Icons.table, checked: false, { [weak self] in self?.perform("showInsertTable:") }),
        ], minWidth: 200)
        RibbonPopover.show(panel, relativeTo: button)
    }

    static let commonSymbols = ["₪", "€", "£", "$", "©", "®", "™", "°", "±", "×", "÷", "≠", "≤", "≥", "∞", "…", "—", "–", "•",
                                "\u{05BE}", "\u{05F3}", "\u{05F4}"]

    func showSymbolPicker(from button: RibbonButton) {
        let tiles = Self.commonSymbols.map { symbol -> TileGridView.Tile in
            let scalar = symbol.unicodeScalars.first!
            let name = (scalar.properties.name ?? "").capitalized
            let tip = name + "  " + String(format: "U+%04X", scalar.value)
            return TileGridView.Tile(toolTip: tip, draw: { r, hovered in
                TileGridView.drawBox(r, hovered: hovered, selected: false)
                let font = NSFont(name: "Arial Hebrew", size: 16) ?? .systemFont(ofSize: 16)
                RibbonIcon.drawText(symbol, font: font, color: WordTheme.resolved(WordTheme.controlText), in: r)
            }, action: { [weak self] in self?.perform("insertSymbolFromSender:", represented: symbol) })
        }
        let panel = PickerPanel(rows: [
            .view(TileGridView(tiles: tiles, columns: 8, tileSize: NSSize(width: 28, height: 28), hSpacing: 3, vSpacing: 3, inset: 8)),
            .separator,
            .command(L("More Symbols…"), .text("Ω", WordTheme.font(13)), checked: false, { [weak self] in self?.perform("showSpecialCharacters:") }),
        ])
        RibbonPopover.show(panel, relativeTo: button)
    }

    // MARK: - Layout

    func buildLayout(_ tab: RibbonTab) {
        let margins = button(.large, .menu, L("Margins"), Icons.margins, nil,
                             tip: RibbonTip(L("Margins"), nil, L("Set the margin sizes for the entire document.")),
                             validate: "setMarginsPreset:", menu: { [weak self] in self?.marginsMenu() })
        let orientation = button(.large, .menu, L("Orientation"), Icons.orientation, nil,
                                 tip: RibbonTip(L("Orientation"), nil, L("Give your pages a portrait or landscape layout.")),
                                 validate: "setPageOrientation:", menu: { [weak self] in self?.orientationMenu() })
        let size = button(.large, .menu, L("Size"), Icons.paperSize, nil,
                          tip: RibbonTip(L("Size"), nil, L("Choose a paper size for your document.")),
                          validate: "setPaperSize:", menu: { [weak self] in self?.paperSizeMenu() })
        let breaks = button(.small, .menu, L("Breaks"), Icons.breaks, nil,
                            tip: RibbonTip(L("Breaks"), nil, L("Add a page break.")),
                            validate: "insertPageBreak:", menu: { [weak self] in self?.breaksMenu() })
        let pageSetup = group(L("Page Setup"), icon: Icons.margins, hstack([margins, orientation, size, vstack([breaks])], spacing: 2),
                              launcher: (RibbonTip(L("Page Setup"), "⇧⌘P", L("Set the paper size, orientation and margins.")), { [weak self] in
                                  self?.perform("showPageSetup:")
                              }))

        indentStartField = RibbonSpinField(kind: .indent, title: L("Start:"), icon: Icons.indentField(start: true), tip: L("Indent from the start margin"))
        indentEndField = RibbonSpinField(kind: .indent, title: L("End:"), icon: Icons.indentField(start: false), tip: L("Indent from the end margin"))
        spaceBeforeField = RibbonSpinField(kind: .spacing, title: L("Before:"), icon: Icons.spacingField(before: true), tip: L("Space before the paragraph"))
        spaceAfterField = RibbonSpinField(kind: .spacing, title: L("After:"), icon: Icons.spacingField(before: false), tip: L("Space after the paragraph"))
        for (field, selector) in [(indentStartField!, "setStartIndentFromSender:"), (indentEndField!, "setEndIndentFromSender:"),
                                  (spaceBeforeField!, "setSpaceBeforeFromSender:"), (spaceAfterField!, "setSpaceAfterFromSender:")] {
            field.onCommit = { [weak self] points in self?.perform(selector, represented: NSNumber(value: Double(points))) }
            register(field, selector, represented: NSNumber(value: 0))
        }
        indentStartField.limit = { [weak self] in self?.indentLimit(other: self?.state.endIndent ?? 0) ?? RibbonSpinField.maxPoints }
        indentEndField.limit = { [weak self] in self?.indentLimit(other: self?.state.startIndent ?? 0) ?? RibbonSpinField.maxPoints }
        let indentTitle = max(indentStartField.titleWidth, indentEndField.titleWidth)
        indentStartField.alignTitle(width: indentTitle)
        indentEndField.alignTitle(width: indentTitle)
        let spacingTitle = max(spaceBeforeField.titleWidth, spaceAfterField.titleWidth)
        spaceBeforeField.alignTitle(width: spacingTitle)
        spaceAfterField.alignTitle(width: spacingTitle)
        let indentColumn = vstack([ribbonCaption(L("Indent")), indentStartField, indentEndField], spacing: 2)
        let spacingColumn = vstack([ribbonCaption(L("Spacing")), spaceBeforeField, spaceAfterField], spacing: 2)
        let paragraph = group(L("Paragraph"), icon: Icons.lineSpacing, hstack([indentColumn, spacingColumn], spacing: 16),
                              launcher: (RibbonTip(L("Paragraph Settings"), "⌥⌘M", L("Fine-tune indents, spacing, alignment and direction.")), { [weak self] in
                                  self?.perform("showParagraphDialog:")
                              }))

        let rtl = button(.small, .toggle, L("Right to Left"), Icons.direction(rtl: true), "makeParagraphsRightToLeft:",
                         tip: RibbonTip(L("Right-to-Left Text Direction"), "⌃⌘→", L("Make the paragraph flow from right to left (Hebrew).")))
        let ltr = button(.small, .toggle, L("Left to Right"), Icons.direction(rtl: false), "makeParagraphsLeftToRight:",
                         tip: RibbonTip(L("Left-to-Right Text Direction"), "⌃⌘←", L("Make the paragraph flow from left to right (English).")))
        directionButtons.append((rtl: rtl, ltr: ltr))
        let direction = group(L("Direction"), icon: Icons.direction(rtl: true), vstack([rtl, ltr]))

        tab.reductions = [(direction, .collapsed), (paragraph, .collapsed), (pageSetup, .collapsed)]
    }

    /// The largest start (end) indent beside the paragraph's other indent: as on the ruler, half
    /// an inch of the line (the table cell's, in a table) stays for text.
    func indentLimit(other: CGFloat) -> CGFloat {
        guard let tv = controller?.formattingTextView,
              let width = tv.lineWidth(ofParagraph: tv.paragraphRange(at: tv.selectedRange().location)) else {
            return RibbonSpinField.maxPoints
        }
        return max(0, width - other - 36)
    }

    private func formatLength(_ points: Double) -> String {
        let unit: MeasurementUnit = KtavSettings.shared.units == .inches ? .inches : .centimeters
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = 0
        let v = f.string(from: NSNumber(value: unit.fromPoints(points))) ?? String(unit.fromPoints(points))
        return "\u{2066}" + v + " " + (unit == .inches ? L("in") : L("cm")) + "\u{2069}"
    }

    func marginsMenu() -> NSMenu {
        let m = NSMenu()
        let presets: [(String, PageMargins)] = [("Normal margins", .normal), ("Narrow margins", .narrow),
                                                ("Moderate margins", .moderate), ("Wide margins", .wide)]
        for (i, (name, margins)) in presets.enumerated() {
            let detail = String(format: L("Top: %@   Bottom: %@"), formatLength(margins.top), formatLength(margins.bottom)) + "\n"
                + String(format: L("Left: %@   Right: %@"), formatLength(margins.left), formatLength(margins.right))
            m.addItem(menuItem(L(name), "setMarginsPreset:", tag: i, image: RibbonMenuImages.margins(margins),
                               attributedTitle: RibbonMenuImages.twoLineTitle(L(name), detail)))
        }
        m.addItem(.separator())
        m.addItem(menuItem(L("Custom Margins…"), "showPageSetup:"))
        return m
    }

    func orientationMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(menuItem(L("Portrait"), "setPageOrientation:", tag: 0, image: RibbonMenuImages.page(landscape: false)))
        m.addItem(menuItem(L("Landscape"), "setPageOrientation:", tag: 1, image: RibbonMenuImages.page(landscape: true)))
        return m
    }

    func paperSizeMenu() -> NSMenu {
        let m = NSMenu()
        for (i, paper) in PaperSize.allCases.enumerated() {
            let s = paper.portraitSize
            let detail = formatLength(s.width) + " × " + formatLength(s.height)
            m.addItem(menuItem(paper.displayName, "setPaperSize:", tag: i, image: RibbonMenuImages.page(landscape: false),
                               attributedTitle: RibbonMenuImages.twoLineTitle(paper.displayName, detail)))
        }
        m.addItem(.separator())
        m.addItem(menuItem(L("More Paper Sizes…"), "showPageSetup:"))
        return m
    }

    func breaksMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(menuItem(L("Page"), "insertPageBreak:",
                           attributedTitle: RibbonMenuImages.twoLineTitle(L("Page"), L("Mark the point at which one page ends and the next page begins."))))
        m.addItem(menuItem(L("Blank Page"), "insertBlankPage:",
                           attributedTitle: RibbonMenuImages.twoLineTitle(L("Blank Page"), L("Add a new blank page at the cursor position."))))
        return m
    }

    // MARK: - References

    func buildReferences(_ tab: RibbonTab) {
        let contents = button(.large, .push, L("Table of Contents"), .symbol("list.bullet.rectangle", "≣", accent: true), "insertOrUpdateContents:",
                              tip: RibbonTip(L("Table of Contents"), nil, L("Build a table of contents from your headings, or update the one in the document.")))
        let toc = group(L("Table of Contents"), icon: contents.icon, contents)

        let footnote = button(.large, .push, L("Footnote"), .text("ab¹", WordTheme.font(19)), "insertNote:", tag: 0,
                              tip: RibbonTip(L("Footnote"), nil, L("Add a note about the selected text, numbered 1, 2, 3.")))
        let endnote = button(.small, .push, L("Endnote"), .symbol("text.append", "ⁱ"), "insertNote:", tag: 1,
                             tip: RibbonTip(L("Endnote"), nil, L("Add a note that is collected at the end of the document.")))
        let show = button(.small, .push, L("Notes"), .symbol("sidebar.left", "☰", mirrors: true), "showNotes:",
                          tip: RibbonTip(L("Notes"), nil, L("List the document's notes beside the pages.")))
        let notes = group(L("Footnotes"), icon: footnote.icon, hstack([footnote, vstack([endnote, show])], spacing: 4))
        tab.reductions = [(notes, .collapsed), (toc, .collapsed)]
    }

    // MARK: - Review

    func buildReview(_ tab: RibbonTab) {
        let spelling = button(.large, .push, L("Spelling & Grammar"), .symbol("textformat.abc.dottedunderline", "abc", accent: true), "showGuessPanel:",
                              tip: RibbonTip(L("Spelling & Grammar"), "⌘:", L("Check the spelling and grammar of the text in your document.")))
        let check = button(.small, .push, L("Check Document"), .symbol("checkmark.circle", "✓", accent: true), "checkSpelling:",
                           tip: RibbonTip(L("Check Document"), "⌘;", L("Find the next misspelled word.")))
        let count = button(.small, .push, L("Word Count"), .symbol("number", "#"), "showWordCount:",
                           tip: RibbonTip(L("Word Count"), nil, L("Know the number of words, characters and paragraphs in your document.")))
        let proofing = group(L("Proofing"), icon: spelling.icon, hstack([spelling, vstack([check, count])], spacing: 4))
        proofing.compactButtons = [check, count]

        let read = button(.large, .push, L("Read Aloud"), .symbol("speaker.wave.2", "♪", accent: true), "startSpeaking:",
                          tip: RibbonTip(L("Read Aloud"), nil, L("Read the selected text out loud.")))
        let stop = button(.large, .push, L("Stop"), .symbol("speaker.slash", "■"), "stopSpeaking:",
                          tip: RibbonTip(L("Stop Reading"), nil, L("Stop reading aloud.")))
        let speech = group(L("Speech"), icon: read.icon, hstack([read, stop]))

        let addNote = button(.large, .push, L("Add Comment"), .symbol("plus.bubble", "✎", accent: true), "addComment:",
                             tip: RibbonTip(L("Add Comment"), nil, L("Comment on the selected text. Comments aren't saved in the document.")))
        let list = button(.large, .push, L("Comments"), .symbol("text.bubble", "❝"), "showComments:",
                          tip: RibbonTip(L("Comments"), nil, L("Read, resolve and find comments.")))
        let comments = group(L("Comments"), icon: list.icon, hstack([addNote, list]))

        let track = button(.large, .toggle, L("Track Changes"), .symbol("pencil.and.outline", "✎", accent: true), "startTracking:",
                           tip: RibbonTip(L("Track Changes"), nil, L("Remember the text as it is now, to review what changes from here.")),
                           stateFromValidation: true)
        let review = button(.large, .push, L("Review Changes…"), .symbol("checklist", "☑"), "reviewChanges:",
                            tip: RibbonTip(L("Review Changes…"), nil, L("Compare with the remembered text, then accept or reject all changes.")))
        let tracking = group(L("Tracked Changes"), icon: track.icon, hstack([track, review]))

        let compareButton = button(.large, .menu, L("Compare"), .symbol("doc.on.doc", "⧉", accent: true), nil,
                                   tip: RibbonTip(L("Compare"), nil, L("Compare the text with a checkpoint or with another document.")),
                                   validate: "compareDocument:", menu: { [weak self] in
                                       guard let self else { return nil }
                                       let m = NSMenu()
                                       m.addItem(self.menuItem(L("Create Text Checkpoint"), "checkpoint:"))
                                       m.addItem(self.menuItem(L("Compare Checkpoint"), "reviewHistory:"))
                                       m.addItem(self.menuItem(L("Compare Document…"), "compareDocument:"))
                                       m.addItem(.separator())
                                       m.addItem(self.menuItem(L("Save Review Separately…"), "saveReview:"))
                                       m.addItem(self.menuItem(L("Import Review…"), "loadReview:"))
                                       return m
                                   })
        let compare = group(L("Compare"), icon: compareButton.icon, compareButton)

        tab.reductions = [(proofing, .compact), (speech, .collapsed), (compare, .collapsed), (proofing, .collapsed),
                          (comments, .collapsed), (tracking, .collapsed)]
    }

    // MARK: - View

    func buildView(_ tab: RibbonTab) {
        let print = button(.large, .toggle, L("Print Layout"), .symbol("doc.richtext", "▤", accent: true), "setViewModePage:",
                           tip: RibbonTip(L("Print Layout"), "⌥⌘P", L("See how your document will look when it's printed.")),
                           stateFromValidation: true)
        let draft = button(.large, .toggle, L("Draft"), .symbol("doc.plaintext", "≡"), "setViewModeDraft:",
                           tip: RibbonTip(L("Draft"), "⌥⌘N", L("Switch to a view that shows just the text in your document.")),
                           stateFromValidation: true)
        let views = group(L("Views"), icon: print.icon, hstack([print, draft]))

        let ruler = checkbox(L("Ruler"), "toggleWordRuler:", tip: RibbonTip(L("Ruler"), "⌃⌘R", L("Show the ruler above the document.")).plainText)
        let marks = checkbox(L("Formatting Marks"), "toggleFormattingMarks:",
                             tip: RibbonTip(L("Formatting Marks"), "⌘8", L("Show paragraph marks and other hidden formatting symbols.")).plainText)
        let status = checkbox(L("Status Bar"), "toggleStatusBar:", tip: L("Show the status bar at the bottom of the window."))
        let sidebar = checkbox(L("Navigation Sidebar"), "toggleNavigation:",
                               tip: L("Show headings, search and notes beside the pages."))
        let show = group(L("Show"), icon: .symbol("eye", "◉"), hstack([vstack([ruler, marks, status], spacing: 3), sidebar], spacing: 8))

        let zoom = button(.large, .menu, L("Zoom"), .symbol("magnifyingglass", "⌕", accent: true), nil,
                          tip: RibbonTip(L("Zoom"), nil, L("Choose the zoom level of the document.")),
                          validate: "zoomActualSize:", menu: { [weak self] in self?.zoomMenu() })
        let actual = button(.large, .push, L("100%"), .symbol("1.magnifyingglass", "1:1"), "zoomActualSize:",
                            tip: RibbonTip(L("100%"), "⌘0", L("Zoom the document to 100%.")))
        let onePage = button(.small, .push, L("One Page"), .symbol("doc", "▯"), "zoomOnePage:",
                             tip: RibbonTip(L("One Page"), nil, L("Zoom the document so that an entire page fits in the window.")))
        let pageWidth = button(.small, .push, L("Page Width"), .symbol("arrow.left.and.right", "↔"), "zoomFitWidth:",
                               tip: RibbonTip(L("Page Width"), nil, L("Zoom the document so that the page is as wide as the window.")))
        let zoomGroup = group(L("Zoom"), icon: zoom.icon, hstack([zoom, actual, vstack([onePage, pageWidth])], spacing: 2))
        zoomGroup.compactButtons = [onePage, pageWidth]

        tab.reductions = [(zoomGroup, .compact), (show, .collapsed), (zoomGroup, .collapsed), (views, .collapsed)]
    }

    func zoomMenu() -> NSMenu {
        let m = NSMenu()
        for percent in [50, 75, 100, 150, 200] {
            m.addItem(menuItem("\(percent)%", "zoomToPercent:", tag: percent))
        }
        m.addItem(.separator())
        m.addItem(menuItem(L("Page Width"), "zoomFitWidth:"))
        m.addItem(menuItem(L("One Page"), "zoomOnePage:"))
        return m
    }

    // MARK: - Contextual: Table

    func buildTableTab(_ tab: RibbonTab) {
        let delete = button(.large, .menu, L("Delete"), Icons.deleteTable, nil,
                            tip: RibbonTip(L("Delete"), nil, L("Delete rows, columns or the entire table.")),
                            validate: "deleteTableRows:", menu: { [weak self] in
                                guard let self else { return nil }
                                let m = NSMenu()
                                m.addItem(self.menuItem(L("Delete Rows"), "deleteTableRows:"))
                                m.addItem(self.menuItem(L("Delete Columns"), "deleteTableColumns:"))
                                m.addItem(self.menuItem(L("Delete Table"), "deleteTable:"))
                                return m
                            })
        let above = button(.large, .push, L("Insert Above"), Icons.insertRowAbove, "insertTableRowAbove:",
                           tip: RibbonTip(L("Insert Rows Above"), nil, L("Add a new row directly above the current row.")))
        let below = button(.large, .push, L("Insert Below"), Icons.insertRowBelow, "insertTableRowBelow:",
                           tip: RibbonTip(L("Insert Rows Below"), nil, L("Add a new row directly below the current row.")))
        let left = button(.small, .push, L("Insert Left"), Icons.insertColumnLeft, "insertTableColumnLeft:",
                          tip: RibbonTip(L("Insert Columns to the Left"), nil, L("Add a new column directly to the left of the current column.")))
        let right = button(.small, .push, L("Insert Right"), Icons.insertColumnRight, "insertTableColumnRight:",
                           tip: RibbonTip(L("Insert Columns to the Right"), nil, L("Add a new column directly to the right of the current column.")))
        let rows = group(L("Rows & Columns"), icon: Icons.table, hstack([delete, above, below, vstack([left, right])], spacing: 2))

        let wider = button(.small, .push, L("Widen Column"), .symbol("arrow.left.and.right", "↔"), "widenTableColumn:",
                           tip: RibbonTip(L("Widen Column"), nil, L("Make the current column wider and its neighbor narrower.")))
        let narrower = button(.small, .push, L("Narrow Column"), .symbol("arrow.right.and.line.vertical.and.arrow.left", "⇥"), "narrowTableColumn:",
                              tip: RibbonTip(L("Narrow Column"), nil, L("Make the current column narrower and its neighbor wider.")))
        let distribute = button(.small, .push, L("Distribute Columns Evenly"), .symbol("rectangle.split.3x1", "▥"), "distributeTableColumns:",
                                tip: RibbonTip(L("Distribute Columns Evenly"), nil, L("Make all columns the same width.")))
        let widths = group(L("Cell Size"), icon: distribute.icon, vstack([wider, narrower, distribute]))

        let borders = button(.large, .toggle, L("Borders"), Icons.tableBorders, "toggleTableBorders:",
                             tip: RibbonTip(L("Borders"), nil, L("Show or hide the borders of the table.")), stateFromValidation: true)
        let properties = button(.large, .push, L("Properties"), .symbol("slider.horizontal.3", "⚙"), "orderFrontTablePanel:",
                                tip: RibbonTip(L("Table Properties"), nil, L("Change borders, colors and cell sizes of the table.")))
        let table = group(L("Table"), icon: Icons.tableBorders, hstack([borders, properties]))
        tab.reductions = [(widths, .collapsed), (table, .collapsed), (rows, .collapsed)]
    }

    // MARK: - Contextual: Header & Footer

    func buildHeaderFooterTab(_ tab: RibbonTab) {
        let hf = group(L("Header & Footer"), icon: Icons.header, hstack(headerFooterButtons()))

        let pageField = button(.small, .push, L("Page Number"), Icons.pageNumber, "insertPageNumberField:",
                               tip: RibbonTip(L("Insert Page Number"), nil, L("Insert the number of the current page.")))
        let countField = button(.small, .push, L("Page Count"), Icons.pageCount, "insertPageCountField:",
                                tip: RibbonTip(L("Insert Page Count"), nil, L("Insert the number of pages in the document.")))
        let date = button(.small, .push, L("Date"), .symbol("calendar", "31", accent: true), "insertDate:",
                          tip: RibbonTip(L("Insert Date"), nil, L("Insert today's date.")))
        let picture = button(.large, .push, L("Pictures"), .symbol("photo", "▣", accent: true), "insertImageFromFile:",
                             tip: RibbonTip(L("Insert Pictures"), nil, L("Insert pictures from your computer.")))
        let insert = group(L("Insert"), icon: Icons.pageNumber, hstack([vstack([pageField, countField, date]), picture], spacing: 4))
        insert.compactButtons = [pageField, countField, date]

        let different = checkbox(L("Different First Page"), "toggleDifferentFirstPage:",
                                 tip: L("Use a different header and footer on the first page."))
        let options = group(L("Options"), icon: .symbol("checkmark.square", "☑"), vstack([different]))

        let close = button(.large, .push, L("Close Header and Footer"), Icons.closeHeaderFooter, "closeHeaderFooter:",
                           tip: RibbonTip(L("Close Header and Footer"), nil, L("Go back to editing the body of the document.")))
        let closeGroup = group(L("Close"), icon: Icons.closeHeaderFooter, close)

        tab.reductions = [(insert, .compact), (options, .collapsed), (insert, .collapsed), (hf, .collapsed), (closeGroup, .collapsed)]
    }
}

// MARK: - Font lists

/// Font menu data: families, recently used fonts and titles drawn in each font's own face.
enum FontMenus {
    private static let recentKey = "KtavRecentFonts"

    static var recent: [String] { UserDefaults.standard.stringArray(forKey: recentKey) ?? [] }

    static func noteRecent(_ family: String) {
        var list = recent.filter { $0.caseInsensitiveCompare(family) != .orderedSame }
        list.insert(family, at: 0)
        UserDefaults.standard.set(Array(list.prefix(8)), forKey: recentKey)
    }

    private static var familiesCache: [String]?
    static var families: [String] {
        if let f = familiesCache { return f }
        let f = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        familiesCache = f
        return f
    }

    private static var titleCache: [String: NSAttributedString] = [:]

    /// The family name in its own face (symbol fonts and fonts that can't draw their name use the menu font).
    static func title(_ family: String) -> NSAttributedString {
        if let t = titleCache[family] { return t }
        var font = NSFont.menuFont(ofSize: 13)
        if let f = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 14),
           (f.fontDescriptor.symbolicTraits.rawValue & 0xF000_0000) != (12 << 28), canDraw(family, with: f) {
            font = f
        }
        let t = NSAttributedString(string: family, attributes: [.font: font])
        titleCache[family] = t
        return t
    }

    private static func canDraw(_ s: String, with font: NSFont) -> Bool {
        let chars = Array(s.utf16)
        guard !chars.isEmpty else { return false }
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        return CTFontGetGlyphsForCharacters(font as CTFont, chars, &glyphs, chars.count)
    }

    /// The first family starting with `prefix` (recently used fonts first).
    static func completion(for prefix: String) -> String? {
        let p = prefix.lowercased()
        guard !p.isEmpty else { return nil }
        return recent.first { $0.lowercased().hasPrefix(p) } ?? families.first { $0.lowercased().hasPrefix(p) }
    }

    /// The installed family matching `name` (case-insensitively), or `name` itself.
    static func resolve(_ name: String) -> String {
        if families.contains(name) { return name }
        return families.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
    }
}
