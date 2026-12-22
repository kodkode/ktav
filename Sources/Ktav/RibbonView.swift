import AppKit
import KtavCore

/// A compact, Word-like ribbon: persistent tabs and contextual table tools, each with a row of
/// controls. Every control routes through `DocumentWindowController.ribbonAction(_:)`, carrying
/// the selector to perform in its `identifier`.
final class RibbonView: NSView {
    private weak var controller: DocumentWindowController?
    private let tabs: NSSegmentedControl
    private var compactHidden: [NSView] = []
    private var overflow: NSPopUpButton!
    private var compact: Bool?
    private var extraHidden: [NSView] = []
    private var overflowEntries: [(NSView, NSMenuItem)] = []
    private var rows: [NSStackView] = []

    // Controls that reflect the current selection
    private let stylePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let sizeBox = NSComboBox()
    private var boldButton: NSButton!
    private var italicButton: NSButton!
    private var underlineButton: NSButton!
    private var strikeButton: NSButton!
    private var alignButtons: [NSButton] = []
    private var rtlButton: NSButton!
    private var ltrButton: NSButton!
    private var listButtons: [NSButton] = []
    private let paperPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let orientationPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let modeControl = NSSegmentedControl()
    private let zoomLabel = NSTextField(labelWithString: "100%")
    private var fontMenuBuilt = false

    private static let selectedTabKey = "KtavRibbonTab"

    init(controller: DocumentWindowController) {
        self.controller = controller
        tabs = NSSegmentedControl(labels: [L("Home"), L("Insert"), L("Layout"), L("Review"), L("View"), L("References")],
                                  trackingMode: .selectOne, target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 84))
        if isHebrewUI {
            userInterfaceLayoutDirection = .rightToLeft
            tabs.userInterfaceLayoutDirection = .rightToLeft
        }
        tabs.target = self
        tabs.action = #selector(tabChanged(_:))
        tabs.segmentStyle = .rounded
        tabs.font = .systemFont(ofSize: 13, weight: .medium)
        build()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 84) }

    // MARK: - Building

    private func build() {
        tabs.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabs)
        let tools = NSStackView(views: [
            button("rectangle.grid.2x2", "+", L("Template Gallery…"), "showTemplateGallery:"),
            button("sidebar.leading", "☰", L("Navigation Sidebar"), "toggleNavigation:"),
            button("magnifyingglass", "⌕", L("Find"), "searchDocument:")
        ])
        if isHebrewUI { tools.userInterfaceLayoutDirection = .rightToLeft }
        let pdf = button("square.and.arrow.up", "PDF", L("Export as PDF…"), "exportAsPDF:", label: "PDF")
        for view in [tools, pdf] as [NSView] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.centerYAnchor.constraint(equalTo: tabs.centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            tools.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            pdf.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            tabs.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            tabs.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])

        rows = [buildHomeRow(), buildInsertRow(), buildLayoutRow(), buildReviewRow(), buildViewRow(),
                buildReferencesRow(), buildTableRow()]
        for row in rows {
            row.translatesAutoresizingMaskIntoConstraints = false
            if isHebrewUI { row.userInterfaceLayoutDirection = .rightToLeft }
            row.orientation = .horizontal
            row.setClippingResistancePriority(.defaultLow, for: .horizontal)
            row.spacing = 4
            row.alignment = .centerY
            row.detachesHiddenViews = true
            row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor),
                row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                row.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 10),
                row.heightAnchor.constraint(equalToConstant: 32),
            ])
        }
        let saved = UserDefaults.standard.integer(forKey: Self.selectedTabKey)
        select(tab: (0..<tabs.segmentCount).contains(saved) ? saved : 0)
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        select(tab: sender.selectedSegment)
    }

    private func select(tab: Int) {
        tabs.selectedSegment = tab
        for (i, row) in rows.enumerated() { row.isHidden = i != tab }
        if tab < rows.count - 1 { UserDefaults.standard.set(tab, forKey: Self.selectedTabKey) }
    }

    // MARK: Control factories

    private func route(_ control: NSControl, _ selector: String) {
        control.identifier = NSUserInterfaceItemIdentifier(selector)
        control.target = controller
        control.action = #selector(DocumentWindowController.ribbonAction(_:))
    }

    private func button(_ symbol: String, _ fallback: String, _ tip: String, _ selector: String,
                        toggle: Bool = false, label: String? = nil, tag: Int = 0, shortcut: String? = nil) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        let b: NSButton
        if let label {
            b = image.map { NSButton(title: label, image: $0, target: nil, action: nil) } ?? NSButton(title: label, target: nil, action: nil)
            b.imagePosition = .imageLeading
        } else if let image {
            b = NSButton(image: image, target: nil, action: nil)
            b.widthAnchor.constraint(equalToConstant: 30).isActive = true
        } else {
            b = NSButton(title: fallback, target: nil, action: nil)
        }
        b.bezelStyle = .accessoryBarAction
        b.font = .systemFont(ofSize: 12, weight: .medium)
        if toggle { b.setButtonType(.pushOnPushOff) }
        b.toolTip = shortcut.map { "\(tip) (\($0))" } ?? tip
        b.tag = tag
        b.setAccessibilityLabel(tip)
        route(b, selector)
        return b
    }

    private func textButton(_ title: String, _ tip: String, _ selector: String, toggle: Bool = false,
                            shortcut: String? = nil) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.bezelStyle = .accessoryBarAction
        b.font = .systemFont(ofSize: 12, weight: .medium)
        if toggle { b.setButtonType(.pushOnPushOff) }
        b.toolTip = shortcut.map { "\(tip) (\($0))" } ?? tip
        b.setAccessibilityLabel(tip)
        route(b, selector)
        return b
    }

    /// "←¶" / "¶→" kept in this visual order in both interface directions (LRI … PDI isolate).
    static let rtlGlyph = "\u{2066}\u{2190}\u{00B6}\u{2069}"
    static let ltrGlyph = "\u{2066}\u{00B6}\u{2192}\u{2069}"

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 1).isActive = true
        box.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return box
    }

    /// A pull-down button whose items each send `selector` with a represented object.
    private func pullDown(symbol: String, fallback: String, tip: String,
                          items: [(title: String, image: NSImage?, represented: Any?, selector: String, tag: Int)]) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: true)
        p.bezelStyle = .texturedRounded
        p.toolTip = tip
        let head = NSMenuItem(title: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) == nil ? fallback : "",
                              action: nil, keyEquivalent: "")
        head.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        p.menu?.addItem(head)
        for it in items {
            if it.title == "-" { p.menu?.addItem(.separator()); continue }
            let mi = NSMenuItem(title: it.title, action: #selector(DocumentWindowController.ribbonAction(_:)), keyEquivalent: "")
            mi.target = controller
            mi.identifier = NSUserInterfaceItemIdentifier(it.selector)
            mi.representedObject = it.represented
            mi.image = it.image
            mi.tag = it.tag
            p.menu?.addItem(mi)
        }
        return p
    }

    // MARK: Rows

    private func buildHomeRow() -> NSStackView {
        // Styles
        for (i, s) in StyleCatalog.all.enumerated() {
            stylePopup.addItem(withTitle: L(s.name))
            stylePopup.lastItem?.representedObject = s.id
            stylePopup.lastItem?.tag = i
        }
        stylePopup.controlSize = .regular
        stylePopup.toolTip = L("Paragraph style")
        stylePopup.setAccessibilityLabel(L("Paragraph style"))
        route(stylePopup, "applyStyleFromSender:")
        stylePopup.widthAnchor.constraint(equalToConstant: 118).isActive = true

        // Font family (menu filled lazily on first open: building it is slow with many fonts)
        fontPopup.addItem(withTitle: KtavSettings.shared.defaultFontFamily)
        fontPopup.toolTip = L("Font")
        fontPopup.setAccessibilityLabel(L("Font"))
        route(fontPopup, "applyFontFamily:")
        fontPopup.widthAnchor.constraint(equalToConstant: 150).isActive = true
        NotificationCenter.default.addObserver(self, selector: #selector(fontMenuWillOpen(_:)),
                                               name: NSPopUpButton.willPopUpNotification, object: fontPopup)

        // Size
        sizeBox.addItems(withObjectValues: TextDefaults.fontSizes.map { $0.truncatingRemainder(dividingBy: 1) == 0 ? String(Int($0)) : String(Double($0)) })
        sizeBox.numberOfVisibleItems = 14
        sizeBox.completes = false
        sizeBox.toolTip = L("Font size")
        sizeBox.setAccessibilityLabel(L("Font size"))
        sizeBox.target = controller
        sizeBox.action = #selector(DocumentWindowController.fontSizeChanged(_:))
        sizeBox.widthAnchor.constraint(equalToConstant: 58).isActive = true

        // Paragraph direction: the most used control for Hebrew/English writers, kept near the start.
        rtlButton = textButton(Self.rtlGlyph, L("Right-to-left paragraph"), "makeParagraphsRightToLeft:",
                               toggle: true, shortcut: "⌃⌘→")
        ltrButton = textButton(Self.ltrGlyph, L("Left-to-right paragraph"), "makeParagraphsLeftToRight:",
                               toggle: true, shortcut: "⌃⌘←")

        boldButton = button("bold", "B", L("Bold"), "toggleBold:", toggle: true, shortcut: "⌘B")
        italicButton = button("italic", "I", L("Italic"), "toggleItalic:", toggle: true, shortcut: "⌘I")
        underlineButton = button("underline", "U", L("Underline"), "underline:", toggle: true, shortcut: "⌘U")
        strikeButton = button("strikethrough", "S", L("Strikethrough"), "toggleStrikethrough:", toggle: true, shortcut: "⇧⌘X")

        let colors: [(String, NSColor)] = [
            (L("Automatic (Black)"), .black), (L("Dark Red"), NSColor(hex: "C00000")!), (L("Red"), NSColor(hex: "FF0000")!),
            (L("Orange"), NSColor(hex: "ED7D31")!), (L("Green"), NSColor(hex: "00B050")!), (L("Blue"), NSColor(hex: "0070C0")!),
            (L("Dark Blue"), NSColor(hex: "1F3864")!), (L("Purple"), NSColor(hex: "7030A0")!), (L("Gray"), NSColor(hex: "7F7F7F")!),
        ]
        var colorItems = colors.map { (title: $0.0, image: Optional($0.1.swatch()), represented: Optional<Any>($0.1), selector: "applyTextColor:", tag: 0) }
        colorItems.append((title: "-", image: nil, represented: nil, selector: "", tag: 0))
        colorItems.append((title: L("More Colors…"), image: nil, represented: nil, selector: "orderFrontColorPanel:", tag: 0))
        let colorPull = pullDown(symbol: "paintbrush.pointed", fallback: "A", tip: L("Text color"), items: colorItems)

        let highlights: [(String, NSColor?)] = [
            (L("Yellow"), NSColor(hex: "FFFF00")), (L("Bright Green"), NSColor(hex: "00FF00")),
            (L("Turquoise"), NSColor(hex: "00FFFF")), (L("Pink"), NSColor(hex: "FF00FF")),
            (L("Light Gray"), NSColor(hex: "D9D9D9")), (L("No Highlight"), nil),
        ]
        let highlightItems = highlights.map { (title: $0.0, image: $0.1?.swatch(), represented: $0.1 as Any?, selector: "applyHighlight:", tag: 0) }
        let highlightPull = pullDown(symbol: "highlighter", fallback: "H", tip: L("Highlight color"), items: highlightItems)

        alignButtons = [
            button("text.alignleft", "⇤", L("Align left"), "alignLeft:", toggle: true, shortcut: "⌘{"),
            button("text.aligncenter", "≡", L("Center"), "alignCenter:", toggle: true, shortcut: "⌘|"),
            button("text.alignright", "⇥", L("Align right"), "alignRight:", toggle: true, shortcut: "⌘}"),
            button("text.justify", "☰", L("Justify"), "alignJustified:", toggle: true),
        ]
        // Left/center/right are physical positions, so this group keeps its order in the
        // mirrored Hebrew interface (as in Hebrew Word).
        let alignGroup = NSStackView(views: alignButtons)
        alignGroup.orientation = .horizontal
        alignGroup.spacing = 4
        alignGroup.userInterfaceLayoutDirection = .leftToRight

        listButtons = [
            button("list.bullet", "•", L("Bullets"), "toggleBulletList:", toggle: true, shortcut: "⌥⌘L"),
            button("list.number", "1.", L("Numbering"), "toggleNumberedList:", toggle: true),
            textButton("א.", L("Hebrew numbering (א, ב, ג)"), "toggleHebrewList:", toggle: true),
        ]

        let outdent = button("decrease.indent", "⇤", L("Decrease indent"), "decreaseIndent:", shortcut: "⌘[")
        let indent = button("increase.indent", "⇥", L("Increase indent"), "increaseIndent:", shortcut: "⌘]")

        let spacingItems = [("1.0", 100), ("1.15", 115), ("1.5", 150), ("2.0", 200), ("2.5", 250), ("3.0", 300)]
            .map { (title: $0.0, image: Optional<NSImage>.none, represented: Optional<Any>.none, selector: "setLineSpacing:", tag: $0.1) }
        let spacingPull = pullDown(symbol: "arrow.up.and.down.text.horizontal", fallback: "↕", tip: L("Line spacing"), items: spacingItems)

        let clear = button("eraser", "⌫", L("Clear formatting"), "clearFormatting:")

        let separators = (0..<6).map { _ in separator() }
        let views: [NSView] = [
            stylePopup, separators[0],
            fontPopup, sizeBox, separators[1],
            rtlButton, ltrButton, separators[2],
            boldButton, italicButton, underlineButton, strikeButton, colorPull, highlightPull, separators[3],
            alignGroup, separators[4],
            listButtons[0], listButtons[1], listButtons[2], outdent, indent, spacingPull, separators[5],
            clear,
        ]
        compactHidden = [stylePopup, separators[0], strikeButton!, highlightPull, listButtons[2],
                         outdent, indent, spacingPull, separators[5], clear]
        extraHidden = [stylePopup, separators[0], strikeButton!, highlightPull]
        overflow = pullDown(symbol: "ellipsis.circle", fallback: "…", tip: L("More Formatting"), items: [])
        overflow.setAccessibilityLabel(L("More Formatting"))
        for view in compactHidden {
            if let popup = view as? NSPopUpButton {
                let parent = NSMenuItem(title: popup.toolTip ?? "", action: nil, keyEquivalent: "")
                let menu = NSMenu(title: parent.title)
                for original in popup.itemArray.dropFirst(popup.pullsDown ? 1 : 0) {
                    let item = original.copy() as! NSMenuItem
                    if popup === stylePopup {
                        item.identifier = popup.identifier
                        item.action = popup.action
                        item.target = controller
                    }
                    menu.addItem(item)
                }
                parent.submenu = menu
                overflow.menu?.addItem(parent)
                overflowEntries.append((view, parent))
            } else if let control = view as? NSButton {
                let item = NSMenuItem(title: control.toolTip ?? control.title, action: control.action, keyEquivalent: "")
                item.identifier = control.identifier
                item.target = controller
                overflow.menu?.addItem(item)
                overflowEntries.append((view, item))
            }
        }
        return NSStackView(views: views + [overflow])
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        NSColor.controlBackgroundColor.withAlphaComponent(0.48).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 46).fill()
    }

    override func layout() {
        let narrow = bounds.width < 1180
        if compact != narrow {
            compact = narrow
            for view in compactHidden where !extraHidden.contains(view) { view.isHidden = narrow }
            overflow.isHidden = !narrow
            for row in rows[1...2] {
                for case let button as NSButton in row.arrangedSubviews where !(button is NSPopUpButton) && button.image != nil {
                    button.imagePosition = narrow ? .imageOnly : .imageLeading
                }
            }
        }
        for view in extraHidden where view.isHidden != (bounds.width < 1010) {
            view.isHidden = bounds.width < 1010
        }
        for (view, item) in overflowEntries where item.isHidden == view.isHidden {
            item.isHidden = !view.isHidden
        }
        super.layout()
    }

    private func buildReferencesRow() -> NSStackView {
        NSStackView(views: [
            button("list.bullet.rectangle", "≡", L("Insert or Update Table of Contents"), "insertOrUpdateContents:", label: L("Table of Contents")),
            separator(),
            button("text.badge.plus", "¹", L("Footnote"), "insertNote:", label: L("Footnote")),
            button("text.append", "i", L("Endnote"), "insertNote:", label: L("Endnote"), tag: 1),
            button("note.text", "✎", L("Notes"), "showNotes:", label: L("Notes"))
        ])
    }

    private func buildTableRow() -> NSStackView {
        let commands: [(String, String, EditorTextView.TableEdit)] = [
            ("rectangle.split.1x2", L("Insert Row Below"), .rowBelow),
            ("rectangle.split.2x1", L("Insert Column After"), .columnAfter),
            ("arrow.left.and.right", L("Widen Column"), .wider),
            ("arrow.right.and.left", L("Narrow Column"), .narrower),
            ("rectangle.split.3x1", L("Distribute Columns Evenly"), .distribute)
        ]
        return NSStackView(views: commands.map { symbol, title, action in
            button(symbol, title, title, "editTable:", label: title, tag: action.rawValue)
        })
    }

    private func updateTableTools() {
        let index = rows.count - 1
        guard let editor = controller?.engine.activeTextView, editor.currentCell != nil else {
            if tabs.selectedSegment == index { select(tab: 0) }
            if tabs.segmentCount > index { tabs.segmentCount = index }
            return
        }
        if tabs.segmentCount == index {
            tabs.segmentCount += 1
            tabs.setLabel(L("Table"), forSegment: index)
        }
        for case let button as NSButton in rows[index].arrangedSubviews {
            button.isEnabled = editor.canEditTable(tag: button.tag)
        }
    }

    @objc private func fontMenuWillOpen(_ note: Notification) {
        guard !fontMenuBuilt else { return }
        fontMenuBuilt = true
        let current = fontPopup.titleOfSelectedItem
        fontPopup.removeAllItems()
        let hebrew = TextDefaults.hebrewCapableFamilies
        let header = NSMenuItem(title: L("Fonts with Hebrew"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        fontPopup.menu?.addItem(header)
        for f in hebrew { addFontItem(f) }
        fontPopup.menu?.addItem(.separator())
        let header2 = NSMenuItem(title: L("All Fonts"), action: nil, keyEquivalent: "")
        header2.isEnabled = false
        fontPopup.menu?.addItem(header2)
        let hebrewSet = Set(hebrew)
        for f in NSFontManager.shared.availableFontFamilies.sorted() where !hebrewSet.contains(f) && !f.hasPrefix(".") {
            addFontItem(f)
        }
        if let current, let item = fontPopup.menu?.items.first(where: { $0.title == current && $0.isEnabled }) {
            fontPopup.select(item)
        }
    }

    private func addFontItem(_ family: String) {
        let item = NSMenuItem(title: family, action: nil, keyEquivalent: "")
        item.representedObject = family
        fontPopup.menu?.addItem(item)
    }

    private func buildInsertRow() -> NSStackView {
        let pageBreak = button("doc.badge.plus", L("Page Break"), L("Insert page break"), "insertPageBreak:", label: L("Page Break"), shortcut: "⌘↩")
        let table = button("tablecells", L("Table"), L("Insert table"), "showInsertTable:", label: L("Table"))
        let image = button("photo", L("Image"), L("Insert image from a file"), "insertImageFromFile:", label: L("Image"))
        let link = button("link", L("Link"), L("Insert link"), "insertLinkFromPanel:", label: L("Link"), shortcut: "⌘K")
        let date = button("calendar", L("Date"), L("Insert today's date"), "insertDate:", label: L("Date"))
        let hdate = button("calendar.badge.clock", L("Hebrew Date"), L("Insert today's Hebrew date"), "insertHebrewDate:", label: L("Hebrew Date"))
        let special = button("character.book.closed", L("Symbols"), L("Special characters & niqqud"), "showSpecialCharacters:", label: L("Niqqud & Symbols"))
        let emoji = button("face.smiling", L("Emoji"), L("Emoji & Symbols"), "orderFrontCharacterPalette:", label: L("Emoji"))
        let header = button("rectangle.topthird.inset.filled", L("Header & Footer"), L("Header, footer and page numbers"), "showHeaderFooter:", label: L("Header & Footer"))
        return NSStackView(views: [pageBreak, separator(), table, image, link, separator(), date, hdate, separator(), special, emoji, separator(), header])
    }

    private func buildLayoutRow() -> NSStackView {
        for (i, p) in PaperSize.allCases.enumerated() {
            paperPopup.addItem(withTitle: p.displayName)
            paperPopup.lastItem?.tag = i
        }
        paperPopup.toolTip = L("Page size")
        route(paperPopup, "setPaperSize:")

        orientationPopup.addItem(withTitle: L("Portrait"))
        orientationPopup.lastItem?.tag = 0
        orientationPopup.addItem(withTitle: L("Landscape"))
        orientationPopup.lastItem?.tag = 1
        orientationPopup.toolTip = L("Orientation")
        route(orientationPopup, "setPageOrientation:")

        let marginItems = ["Normal margins", "Narrow margins", "Moderate margins", "Wide margins"].enumerated().map {
            (title: L($0.element), image: Optional<NSImage>.none, represented: Optional<Any>.none, selector: "setMarginsPreset:", tag: $0.offset)
        }
        let margins = pullDown(symbol: "rectangle.dashed", fallback: L("Margins"), tip: L("Margins"), items: marginItems)

        let setup = button("doc.text", L("Page Setup…"), L("Page size, orientation and margins"), "showPageSetup:", label: L("Page Setup…"))
        let hf = button("rectangle.topthird.inset.filled", L("Header & Footer"), L("Header, footer and page numbers"), "showHeaderFooter:", label: L("Header & Footer…"))
        let pageBreak = button("doc.badge.plus", L("Page Break"), L("Insert page break"), "insertPageBreak:", label: L("Page Break"), shortcut: "⌘↩")
        let rtl = textButton(Self.rtlGlyph + " " + L("Right to Left"), L("Right-to-left paragraph"),
                             "makeParagraphsRightToLeft:", shortcut: "⌃⌘→")
        let ltr = textButton(Self.ltrGlyph + " " + L("Left to Right"), L("Left-to-right paragraph"),
                             "makeParagraphsLeftToRight:", shortcut: "⌃⌘←")
        return NSStackView(views: [paperPopup, orientationPopup, margins, separator(), setup, hf, separator(), pageBreak, separator(), rtl, ltr])
    }

    private func buildReviewRow() -> NSStackView {
        let spelling = button("textformat.abc.dottedunderline", L("Spelling"), L("Spelling and grammar"), "showGuessPanel:", label: L("Spelling"))
        let check = button("checkmark.circle", L("Check"), L("Check document now"), "checkSpelling:", label: L("Check Document"))
        let count = button("number", L("Word Count"), L("Word count"), "showWordCount:", label: L("Word Count"))
        let find = button("magnifyingglass", L("Find"), L("Find"), "performTextFinderAction:", label: L("Find"),
                          tag: NSTextFinder.Action.showFindInterface.rawValue, shortcut: "⌘F")
        let replace = button("arrow.left.arrow.right", L("Replace"), L("Find and replace"), "performTextFinderAction:",
                             label: L("Replace"), tag: NSTextFinder.Action.showReplaceInterface.rawValue, shortcut: "⌥⌘F")
        let speak = button("speaker.wave.2", L("Read Aloud"), L("Read the selection aloud"), "startSpeaking:", label: L("Read Aloud"))
        let stop = button("speaker.slash", L("Stop"), L("Stop reading"), "stopSpeaking:")
        return NSStackView(views: [spelling, check, separator(), count, separator(), find, replace, separator(), speak, stop])
    }

    private func buildViewRow() -> NSStackView {
        modeControl.segmentCount = 2
        modeControl.setLabel(L("Page Layout"), forSegment: 0)
        modeControl.setLabel(L("Draft"), forSegment: 1)
        modeControl.trackingMode = .selectOne
        modeControl.selectedSegment = 0
        route(modeControl, "setViewModeFromSender:")

        let zoomOut = button("minus.magnifyingglass", "−", L("Zoom out"), "zoomOut:", shortcut: "⌘<")
        let zoomIn = button("plus.magnifyingglass", "+", L("Zoom in"), "zoomIn:", shortcut: "⌘>")
        let actual = textButton("100%", L("Actual size"), "zoomActualSize:", shortcut: "⌘0")
        let fit = button("arrow.left.and.right", L("Fit Width"), L("Fit page width"), "zoomFitWidth:", label: L("Fit Width"))
        zoomLabel.alignment = .center
        zoomLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let ruler = button("ruler", L("Ruler"), L("Show or hide the ruler"), "toggleRuler:", label: L("Ruler"))
        let marks = button("paragraphsign", "¶", L("Show formatting marks"), "toggleFormattingMarks:", label: L("Formatting Marks"), shortcut: "⌘8")
        return NSStackView(views: [modeControl, separator(), zoomOut, zoomLabel, zoomIn, actual, fit, separator(), ruler, marks])
    }

    // MARK: - State

    func update(with s: FormattingState, document: KtavDocument?, mode: EditorViewMode, zoom: CGFloat) {
        updateTableTools()
        if let i = StyleCatalog.all.firstIndex(where: { $0.id == (s.styleId ?? "Normal") }) {
            stylePopup.selectItem(at: i)
        }
        if let item = fontPopup.menu?.items.first(where: { $0.title == s.fontFamily && $0.representedObject != nil }) ??
            fontPopup.menu?.items.first(where: { $0.title == s.fontFamily }) {
            fontPopup.select(item)
        } else {
            if !fontMenuBuilt { fontPopup.removeAllItems() }
            fontPopup.addItem(withTitle: s.fontFamily)
            fontPopup.lastItem?.representedObject = s.fontFamily
            fontPopup.select(fontPopup.lastItem)
        }
        if sizeBox.currentEditor() == nil {
            sizeBox.stringValue = s.fontSize.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(s.fontSize)) : String(format: "%.1f", Double(s.fontSize))
        }
        boldButton.state = s.bold ? .on : .off
        italicButton.state = s.italic ? .on : .off
        underlineButton.state = s.underline ? .on : .off
        strikeButton.state = s.strikethrough ? .on : .off

        // Alignment buttons show the visual alignment ("natural" = the paragraph's start edge).
        var visual = s.alignment
        if visual == .natural { visual = s.resolvedDirection == .rightToLeft ? .right : .left }
        let order: [NSTextAlignment] = [.left, .center, .right, .justified]
        for (i, b) in alignButtons.enumerated() { b.state = order[i] == visual ? .on : .off }

        rtlButton.state = s.resolvedDirection == .rightToLeft ? .on : .off
        ltrButton.state = s.resolvedDirection == .leftToRight ? .on : .off
        let kinds: [ListKind] = [.bullet, .decimal, .hebrew]
        for (i, b) in listButtons.enumerated() { b.state = s.listKind == kinds[i] ? .on : .off }

        if let doc = document {
            if let p = doc.geometry.paper, let i = PaperSize.allCases.firstIndex(of: p) {
                paperPopup.selectItem(at: i)
            } else {
                paperPopup.select(nil)   // a custom page size matches none of the presets
            }
            orientationPopup.selectItem(at: doc.geometry.orientation == .landscape ? 1 : 0)
        }
        modeControl.selectedSegment = mode.rawValue
        updateZoom(zoom)
    }

    func updateZoom(_ zoom: CGFloat) {
        zoomLabel.stringValue = "\(Int((zoom * 100).rounded()))%"
    }
}
