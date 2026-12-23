import AppKit
import KtavCore

/// A ribbon tab: its groups, the order in which they shrink when the window is narrow, and the
/// controls validated against the responder chain while the tab is shown.
final class RibbonTab {
    let title: String
    let contextual: Bool
    var isAvailable: Bool
    var groups: [RibbonGroup] = []
    /// Applied in order while the groups don't fit: (group, smaller mode).
    var reductions: [(RibbonGroup, RibbonGroup.Mode)] = []
    var validated: [RibbonView.Validated] = []

    init(title: String, contextual: Bool = false) {
        self.title = title
        self.contextual = contextual
        isAvailable = !contextual
    }
}

/// The Word ribbon: a tab row on the title-bar band and the body with the selected tab's groups.
/// Controls send the selectors of the action contract through
/// `DocumentWindowController.ribbonAction(_:)` (the selector is the control's identifier; tag and
/// represented object travel on an NSMenuItem).
final class RibbonView: NSView {
    struct Validated {
        weak var view: NSView?
        let selector: Selector
        let tag: Int
        let represented: Any?
        let stateFromValidation: Bool
    }

    weak var controller: DocumentWindowController?
    let tabBar = RibbonTabBar()
    let body = RibbonBody()

    private(set) var tabs: [RibbonTab] = []
    var homeTab: RibbonTab!, insertTab: RibbonTab!, layoutTab: RibbonTab!, referencesTab: RibbonTab!, reviewTab: RibbonTab!, viewTab: RibbonTab!
    var tableTab: RibbonTab!, headerFooterTab: RibbonTab!
    private(set) var selectedTab: RibbonTab!
    private var lastNormalTab: RibbonTab!
    /// The tab whose controls are being created (controls register for validation in it).
    var buildingTab: RibbonTab?

    private(set) var isCollapsed = false
    private(set) var isPeeking = false
    private var heightConstraint: NSLayoutConstraint!
    private var peekMonitor: Any?
    /// Called when the space the ribbon reserves above the document changes (collapse/expand).
    var onReservedHeightChange: (() -> Void)?

    var state = FormattingState()

    // Controls that reflect the selection (created by the tab builders in RibbonTabs.swift).
    var fontBox: RibbonComboField!
    var sizeBox: RibbonComboField!
    var boldButton: RibbonButton!
    var italicButton: RibbonButton!
    var underlineButton: RibbonButton!
    var strikeButton: RibbonButton!
    var subscriptButton: RibbonButton!
    var superscriptButton: RibbonButton!
    var highlightButton: RibbonButton!
    var fontColorButton: RibbonButton!
    var bulletsButton: RibbonButton!
    var numberingButton: RibbonButton!
    var alignButtons: [RibbonButton] = []
    var directionButtons: [(rtl: RibbonButton, ltr: RibbonButton)] = []
    var gallery: StyleGalleryView!
    var indentStartField: RibbonSpinField!
    var indentEndField: RibbonSpinField!
    var spaceBeforeField: RibbonSpinField!
    var spaceAfterField: RibbonSpinField!

    /// Last colours used (shown on the split buttons' colour bars, shared by all windows).
    static var lastFontColor: NSColor? = WordTheme.rgb(0xFF0000)
    static var lastHighlight: NSColor? = WordTheme.rgb(0xFFFF00)

    private static let selectedTabKey = "KtavRibbonTab"
    private static let collapsedKey = "KtavRibbonCollapsed"

    init(controller: DocumentWindowController) {
        self.controller = controller
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: RibbonMetrics.tabRowHeight + RibbonMetrics.bodyHeight))
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        if let m = peekMonitor { NSEvent.removeMonitor(m) }
    }

    /// Height reserved above the document: the tab row, plus the body unless collapsed.
    var reservedHeight: CGFloat { RibbonMetrics.tabRowHeight + (isCollapsed ? 0 : RibbonMetrics.bodyHeight) }

    // MARK: Building

    private func build() {
        for v in [body, tabBar] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        heightConstraint = heightAnchor.constraint(equalToConstant: RibbonMetrics.tabRowHeight + RibbonMetrics.bodyHeight)
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: RibbonMetrics.tabRowHeight),
            body.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.heightAnchor.constraint(equalToConstant: RibbonMetrics.bodyHeight),
            heightConstraint,
        ])

        homeTab = makeTab(L("Home")) { buildHome($0) }
        insertTab = makeTab(L("Insert")) { buildInsert($0) }
        layoutTab = makeTab(L("Layout")) { buildLayout($0) }
        referencesTab = makeTab(L("References")) { buildReferences($0) }
        reviewTab = makeTab(L("Review")) { buildReview($0) }
        viewTab = makeTab(L("View")) { buildView($0) }
        tableTab = makeTab(L("Table"), contextual: true) { buildTableTab($0) }
        headerFooterTab = makeTab(L("Header & Footer"), contextual: true) { buildHeaderFooterTab($0) }
        for tab in tabs {
            for g in tab.groups {
                g.ribbon = self
                g.isHidden = true
                body.addSubview(g)
            }
        }
        body.ribbon = self

        tabBar.onSelect = { [weak self] i in self?.tabClicked(i) }
        tabBar.onDoubleClick = { [weak self] _ in self?.toggleCollapsed() }
        tabBar.onToggleCollapse = { [weak self] in self?.toggleCollapsed() }

        let normal = tabs.filter { !$0.contextual }
        let saved = UserDefaults.standard.integer(forKey: Self.selectedTabKey)
        lastNormalTab = normal.indices.contains(saved) ? normal[saved] : homeTab
        isCollapsed = UserDefaults.standard.bool(forKey: Self.collapsedKey)
        select(lastNormalTab, remember: false)
        applyHeight()
    }

    private func makeTab(_ title: String, contextual: Bool = false, _ builder: (RibbonTab) -> Void) -> RibbonTab {
        let tab = RibbonTab(title: title, contextual: contextual)
        buildingTab = tab
        builder(tab)
        buildingTab = nil
        tabs.append(tab)
        return tab
    }

    // MARK: Tabs

    var visibleTabs: [RibbonTab] { tabs.filter { !$0.contextual || $0.isAvailable } }

    private func reloadTabBar() {
        let visible = visibleTabs
        tabBar.items = visible.map { RibbonTabBar.Item(title: $0.title, contextual: $0.contextual) }
        tabBar.selectedIndex = visible.firstIndex { $0 === selectedTab } ?? 0
        tabBar.showsSelection = !isCollapsed || isPeeking
        tabBar.isCollapsed = isCollapsed
        tabBar.needsDisplay = true
    }

    func select(_ tab: RibbonTab, remember: Bool = true) {
        if selectedTab !== tab {
            RibbonPopover.close()
            selectedTab = tab
            body.tab = tab
        }
        if !tab.contextual {
            lastNormalTab = tab
            if remember, let i = tabs.filter({ !$0.contextual }).firstIndex(where: { $0 === tab }) {
                UserDefaults.standard.set(i, forKey: Self.selectedTabKey)
            }
        }
        reloadTabBar()
        validate(tab)
    }

    private func tabClicked(_ index: Int) {
        let visible = visibleTabs
        guard visible.indices.contains(index) else { return }
        let tab = visible[index]
        if isCollapsed {
            if isPeeking && tab === selectedTab { endPeek(); return }
            select(tab)
            startPeek()
        } else {
            select(tab)
        }
    }

    /// Shows the contextual tabs that apply. As in Word, the Header & Footer tab is selected when
    /// header/footer editing begins, while the Table tab only appears when the caret enters a
    /// table (it is selected after Insert Table, `selectTableTab()`), so moving through a document
    /// with tables doesn't keep switching the ribbon away from Home.
    private func updateContextualTabs(inTable: Bool, editingHeaderFooter: Bool) {
        var changed = false
        for (tab, on) in [(tableTab!, inTable), (headerFooterTab!, editingHeaderFooter)] where tab.isAvailable != on {
            tab.isAvailable = on
            changed = true
            if on {
                if tab === headerFooterTab { select(tab, remember: false) }
            } else if selectedTab === tab {
                select(lastNormalTab, remember: false)
            }
        }
        if changed { reloadTabBar() }
    }

    /// Selects the Table tab when the caret is in a table (after Insert Table).
    func selectTableTab() {
        guard tableTab.isAvailable, selectedTab !== tableTab else { return }
        select(tableTab, remember: false)
    }

    // MARK: Collapse / peek

    @objc func toggleCollapsed() {
        isCollapsed.toggle()
        UserDefaults.standard.set(isCollapsed, forKey: Self.collapsedKey)
        endPeek(applying: false)
        applyHeight()
        onReservedHeightChange?()
    }

    private func applyHeight() {
        let showBody = !isCollapsed || isPeeking
        if !showBody, !body.isHidden, let window, let focused = window.firstResponder as? NSView,
           focused.isDescendant(of: body) {
            // A ribbon box (its field editor is a subview of the box) is about to be hidden: give
            // the keyboard back to the document instead of leaving it in a hidden box.
            controller?.focusEditor()
        }
        body.isHidden = !showBody
        heightConstraint.constant = RibbonMetrics.tabRowHeight + (showBody ? RibbonMetrics.bodyHeight : 0)
        reloadTabBar()
    }

    /// A collapsed ribbon opens over the document when a tab is clicked, until the next click
    /// outside it, a command, or Esc.
    private func startPeek() {
        guard !isPeeking else { return }
        isPeeking = true
        applyHeight()
        peekMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                // Esc in this window (the monitor sees every window's keys: Esc in another
                // window or a sheet belongs to them).
                if event.keyCode == 53, event.window === self.window { self.endPeek(); return nil }
                return event
            }
            if event.window === self.window, !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                self.endPeek()
            }
            return event
        }
    }

    func endPeek(applying: Bool = true) {
        if let m = peekMonitor { NSEvent.removeMonitor(m) }
        peekMonitor = nil
        guard isPeeking else { return }
        isPeeking = false
        if applying { applyHeight() }
    }

    // MARK: Theme

    func themeChanged() {
        setNeedsDisplayRecursively()
    }

    // MARK: Routing helpers

    /// Sends `selector` with a tag / represented object (carried by an NSMenuItem, the contract's
    /// sender convention).
    func perform(_ selector: String, tag: Int = 0, represented: Any? = nil) {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(selector)
        item.tag = tag
        item.representedObject = represented
        controller?.ribbonAction(item)
    }

    /// A ribbon menu item sending `selector` through the ribbon routing.
    func menuItem(_ title: String, _ selector: String, tag: Int = 0, represented: Any? = nil,
                  image: NSImage? = nil, attributedTitle: NSAttributedString? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(DocumentWindowController.ribbonAction(_:)), keyEquivalent: "")
        item.target = controller
        item.identifier = NSUserInterfaceItemIdentifier(selector)
        item.tag = tag
        item.representedObject = represented
        item.image = image
        if let attributedTitle { item.attributedTitle = attributedTitle }
        return item
    }

    /// A menu item running a closure.
    func actionItem(_ title: String, image: NSImage? = nil, checked: Bool = false, _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, handler: handler)
        item.image = image
        item.state = checked ? .on : .off
        return item
    }

    func register(_ view: NSView, _ selector: String, tag: Int = 0, represented: Any? = nil, stateFromValidation: Bool = false) {
        buildingTab?.validated.append(Validated(view: view, selector: Selector(selector), tag: tag, represented: represented,
                                                stateFromValidation: stateFromValidation))
    }

    /// Creates a routed ribbon button and registers it for validation.
    @discardableResult
    func button(_ size: RibbonButton.Size, _ behavior: RibbonButton.Behavior = .push, _ label: String, _ icon: RibbonIcon,
                _ selector: String?, tag: Int = 0, represented: Any? = nil, tip: RibbonTip,
                validate: String? = nil, stateFromValidation: Bool = false,
                menu: (() -> NSMenu?)? = nil, dropdown: ((RibbonButton) -> Void)? = nil) -> RibbonButton {
        let b = RibbonButton(size: size, behavior: behavior, label: label, icon: icon)
        b.tag = tag
        b.representedObject = represented
        b.tip = tip
        b.menuProvider = menu
        b.dropdown = dropdown
        if let selector {
            b.identifier = NSUserInterfaceItemIdentifier(selector)
            b.target = controller
            b.action = #selector(DocumentWindowController.ribbonAction(_:))
        }
        if let v = validate ?? selector {
            register(b, v, tag: tag, represented: represented, stateFromValidation: stateFromValidation)
        }
        return b
    }

    /// A ribbon checkbox (View ▸ Show, Header & Footer ▸ Options).
    func checkbox(_ title: String, _ selector: String, tip: String) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: controller, action: #selector(DocumentWindowController.ribbonAction(_:)))
        b.identifier = NSUserInterfaceItemIdentifier(selector)
        b.font = RibbonMetrics.smallLabelFont
        b.controlSize = .small
        b.toolTip = tip
        b.translatesAutoresizingMaskIntoConstraints = false
        register(b, selector, stateFromValidation: true)
        return b
    }

    func group(_ title: String, icon: RibbonIcon, _ content: NSView, launcher: (RibbonTip, () -> Void)? = nil) -> RibbonGroup {
        let g = RibbonGroup(title: title, content: content, collapsedIcon: icon)
        g.launcher = launcher
        buildingTab?.groups.append(g)
        return g
    }

    func hstack(_ views: [NSView], spacing: CGFloat = 2) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = spacing
        s.distribution = .fill
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }

    func vstack(_ views: [NSView], spacing: CGFloat = 2) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        s.distribution = .fill
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }

    // MARK: State

    func update(with s: FormattingState, document: KtavDocument?, mode: EditorViewMode, zoom: CGFloat) {
        state = s
        updateContextualTabs(inTable: s.inTable, editingHeaderFooter: controller?.engine.isEditingHeaderFooter ?? false)

        fontBox.setValueIfIdle(s.fontFamily)
        sizeBox.setValueIfIdle(Self.sizeText(s.fontSize))
        boldButton.isOn = s.bold
        italicButton.isOn = s.italic
        underlineButton.isOn = s.underline
        strikeButton.isOn = s.strikethrough
        subscriptButton.isOn = s.subscript
        superscriptButton.isOn = s.superscript
        // The last colours used are shared by all windows: show what a click applies here too.
        if !RibbonColors.sameColor(highlightButton.barColor, Self.lastHighlight) { highlightButton.barColor = Self.lastHighlight }
        if !RibbonColors.sameColor(fontColorButton.barColor, Self.lastFontColor ?? .black) {
            fontColorButton.barColor = Self.lastFontColor ?? .black
        }

        // Alignment buttons show the visual alignment ("natural" = the paragraph's start edge).
        var visual = s.alignment
        if visual == .natural { visual = s.resolvedDirection == .rightToLeft ? .right : .left }
        let order: [NSTextAlignment] = [.left, .center, .right, .justified]
        for (i, b) in alignButtons.enumerated() { b.isOn = order[i] == visual }
        for pair in directionButtons {
            pair.rtl.isOn = s.resolvedDirection == .rightToLeft
            pair.ltr.isOn = s.resolvedDirection == .leftToRight
        }
        bulletsButton.isOn = s.listKind == .bullet
        // Lit for any numbered list, Hebrew letters included (as in Word); a click then removes
        // the numbering (`toggleNumbering(_:)`).
        numberingButton.isOn = s.listKind == .decimal || s.listKind == .hebrew

        let galleryCount = gallery.galleryStyles.count
        gallery.update(styles: document?.styles ?? [], current: s.styleId)
        // The gallery's flexible width depends on its number of styles (RibbonBody.layout).
        if gallery.galleryStyles.count != galleryCount { body.needsLayout = true }

        indentStartField.setPoints(s.startIndent)
        indentEndField.setPoints(s.endIndent)
        spaceBeforeField.setPoints(s.spaceBefore)
        spaceAfterField.setPoints(s.spaceAfter)

        validate(selectedTab)
    }

    func updateZoom(_ zoom: CGFloat) {
        // The zoom level is shown in the status bar.
    }

    static func sizeText(_ size: CGFloat) -> String {
        size.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(size)) : String(format: "%.1f", Double(size))
    }

    /// Enables the tab's controls from the responder chain's validation (as menu items are).
    func validate(_ tab: RibbonTab?) {
        // Not before the window controller has finished building the window.
        guard let tab, let controller, window != nil, controller.ribbon === self else { return }
        for v in tab.validated {
            guard let view = v.view else { continue }
            let (enabled, itemState) = controller.validateRibbonAction(v.selector, tag: v.tag, represented: v.represented)
            switch view {
            case let b as RibbonButton:
                b.isEnabled = enabled
                if v.stateFromValidation { b.isOn = itemState == .on }
            case let c as NSButton:
                c.isEnabled = enabled
                if v.stateFromValidation { c.state = itemState }
            case let f as RibbonComboField:
                f.isEnabled = enabled
            case let f as RibbonSpinField:
                f.isEnabled = enabled
            case let g as StyleGalleryView:
                g.isEnabled = enabled
            default:
                break
            }
        }
    }
}

/// An NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run(_:)), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run(_ sender: Any?) { handler() }
}

// MARK: - Tab row

/// The tabs on the Word-blue band. The selected tab is a light tab joined to the ribbon
/// (Colorful) or underlined (Light Gray / dark). Contextual tabs follow the normal ones.
final class RibbonTabBar: NSView {
    struct Item {
        let title: String
        let contextual: Bool
    }

    var items: [Item] = [] { didSet { needsDisplay = true; updateAccessibility() } }
    var selectedIndex = 0 { didSet { needsDisplay = true } }
    var showsSelection = true { didSet { needsDisplay = true } }
    var isCollapsed = false { didSet { needsDisplay = true } }
    var onSelect: ((Int) -> Void)?
    var onDoubleClick: ((Int) -> Void)?
    var onToggleCollapse: (() -> Void)?

    private enum Hot: Equatable { case tab(Int), chevron }
    private var hot: Hot? { didSet { if oldValue != hot { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel(L("Ribbon Tabs"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    private func titleWidth(_ s: String) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: WordTheme.tabFont]).width)
    }

    /// Tab rects in LTR coordinates.
    private var tabRects: [NSRect] {
        var x: CGFloat = 8
        var rects: [NSRect] = []
        for (i, item) in items.enumerated() {
            if item.contextual && (i == 0 || !items[i - 1].contextual) { x += 8 }
            let w = titleWidth(item.title) + 24
            rects.append(NSRect(x: x, y: 3, width: w, height: bounds.height - 3))
            x += w + 2
        }
        return rects
    }

    private var chevronRect: NSRect {
        mirrored(NSRect(x: bounds.width - 34, y: 4, width: 26, height: bounds.height - 7))
    }

    override func draw(_ dirtyRect: NSRect) {
        WordTheme.band.setFill()
        bounds.fill()
        let appearance = effectiveAppearance
        let filled = WordTheme.selectedTabIsFilled(appearance)
        let rects = tabRects.map(mirrored)
        for (i, item) in items.enumerated() {
            let r = rects[i]
            let selected = showsSelection && i == selectedIndex
            if selected && filled {
                let path = NSBezierPath()
                let rr = NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height + 1)
                path.appendRoundedRect(rr, xRadius: 3, yRadius: 3)
                WordTheme.selectedTabFill.setFill()
                path.fill()
                NSRect(x: r.minX, y: r.maxY - 4, width: r.width, height: 5).fill()   // square bottom corners
            } else if hot == .tab(i) {
                WordTheme.bandHover.setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: 0, dy: 1).offsetBy(dx: 0, dy: -1), xRadius: 3, yRadius: 3).fill()
            }
            if item.contextual {
                // Contextual tabs carry a coloured strip, like Word's tool tabs.
                WordTheme.contextualAccent.setFill()
                NSRect(x: r.minX + 1, y: 0, width: r.width - 2, height: 3).fill()
            }
            let color: NSColor
            if selected {
                color = filled ? WordTheme.selectedTabText : (item.contextual ? WordTheme.contextualTabText : WordTheme.selectedTabText)
            } else {
                color = item.contextual ? WordTheme.contextualTabText : WordTheme.bandText
            }
            let s = NSAttributedString(string: item.title, attributes: [.font: WordTheme.tabFont, .foregroundColor: color])
            let size = s.size()
            let textY = r.minY + (r.height - size.height) / 2 - 1
            s.draw(at: NSPoint(x: r.midX - size.width / 2, y: textY))
            if selected && !filled {
                WordTheme.tabUnderline.setFill()
                NSRect(x: r.midX - size.width / 2, y: r.maxY - 3, width: size.width, height: 2).fill()
            }
        }
        // Collapse / expand chevron at the trailing end.
        let c = chevronRect
        if hot == .chevron {
            WordTheme.bandHover.setFill()
            NSBezierPath(roundedRect: c, xRadius: 3, yRadius: 3).fill()
        }
        let ink = WordTheme.resolved(WordTheme.bandText)
        let p = NSBezierPath()
        let m = NSPoint(x: c.midX, y: c.midY)
        if isCollapsed {
            p.move(to: NSPoint(x: m.x - 4.5, y: m.y - 2))
            p.line(to: NSPoint(x: m.x, y: m.y + 2.5))
            p.line(to: NSPoint(x: m.x + 4.5, y: m.y - 2))
        } else {
            p.move(to: NSPoint(x: m.x - 4.5, y: m.y + 2))
            p.line(to: NSPoint(x: m.x, y: m.y - 2.5))
            p.line(to: NSPoint(x: m.x + 4.5, y: m.y + 2))
        }
        p.lineWidth = 1.4
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        ink.setStroke()
        p.stroke()
    }

    private func hit(_ p: NSPoint) -> Hot? {
        if chevronRect.contains(p) { return .chevron }
        for (i, r) in tabRects.enumerated() where mirrored(r).contains(p) { return .tab(i) }
        return nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) { hot = hit(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hot = nil }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch hit(p) {
        case .chevron?:
            onToggleCollapse?()
        case let .tab(i)?:
            if event.clickCount == 2 { onDoubleClick?(i) } else { onSelect?(i) }
        case nil:
            // The empty band behaves like the title bar: drag to move, double-click to zoom.
            if event.clickCount == 2 {
                Self.performTitleBarDoubleClick(window)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The system's title-bar double-click action (System Settings ▸ Desktop & Dock).
    static func performTitleBarDoubleClick(_ window: NSWindow?) {
        guard let window else { return }
        let action = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"] as? String
        switch action {
        case "Minimize": window.performMiniaturize(nil)
        case "None": break
        default: window.performZoom(nil)
        }
    }

    // MARK: Accessibility

    private var tabElements: [NSAccessibilityElement] = []

    private func updateAccessibility() {
        tabElements = items.enumerated().map { i, item in
            let e = RibbonTabElement(bar: self, index: i)
            e.setAccessibilityLabel(item.title)
            e.setAccessibilityRole(.radioButton)
            e.setAccessibilityParent(self)
            return e
        }
        setAccessibilityChildren(tabElements)
    }

    fileprivate func accessibilityFrame(ofTab i: Int) -> NSRect {
        let rects = tabRects
        guard rects.indices.contains(i), let window else { return .zero }
        return window.convertToScreen(convert(mirrored(rects[i]), to: nil))
    }

    fileprivate func pressTab(_ i: Int) { onSelect?(i) }
}

private final class RibbonTabElement: NSAccessibilityElement {
    weak var bar: RibbonTabBar?
    let index: Int

    init(bar: RibbonTabBar, index: Int) {
        self.bar = bar
        self.index = index
        super.init()
    }

    override func accessibilityFrame() -> NSRect { bar?.accessibilityFrame(ofTab: index) ?? .zero }
    override func accessibilityValue() -> Any? { NSNumber(value: bar?.selectedIndex == index) }
    override func accessibilityPerformPress() -> Bool {
        bar?.pressTab(index)
        return true
    }
}

// MARK: - Ribbon body

/// The ribbon body: lays the selected tab's groups out from the leading edge and shrinks them in
/// the tab's reduction order when the window is narrow (labels hidden, then groups collapsed into
/// a single dropdown button); the Styles gallery takes any extra width.
final class RibbonBody: NSView {
    weak var ribbon: RibbonView?
    var tab: RibbonTab? {
        didSet {
            guard tab !== oldValue else { return }
            oldValue?.groups.forEach { $0.isHidden = true }
            tab?.groups.forEach { $0.isHidden = false }
            needsLayout = true
            needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    private var inset: CGFloat { WordTheme.ribbonUsesCard ? 12 : 4 }

    override func draw(_ dirtyRect: NSRect) {
        if WordTheme.ribbonUsesCard {
            WordTheme.band.setFill()
            bounds.fill()
            let card = NSRect(x: 6, y: 0, width: bounds.width - 12, height: bounds.height - 5)
            let path = NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            WordTheme.ribbonCard.setFill()
            path.fill()
            WordTheme.ribbonBorder.setStroke()
            path.lineWidth = 1
            path.stroke()
        } else {
            WordTheme.ribbonBackground.setFill()
            bounds.fill()
            WordTheme.ribbonBorder.setFill()
            NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        }
    }

    override func layout() {
        super.layout()
        guard let tab else { return }
        let groups = tab.groups
        guard !groups.isEmpty else { return }
        let available = bounds.width - 2 * inset - (WordTheme.ribbonUsesCard ? 0 : 0)
        var modes = groups.map { _ in RibbonGroup.Mode.full }
        func width(_ i: Int) -> CGFloat { groups[i].width(for: modes[i]) }
        var total = groups.indices.reduce(CGFloat(0)) { $0 + width($1) }
        for (group, mode) in tab.reductions where total > available {
            guard let i = groups.firstIndex(where: { $0 === group }), mode.rawValue > modes[i].rawValue else { continue }
            let before = width(i)
            modes[i] = mode
            total += width(i) - before
        }
        var extra = max(0, available - total)
        var x = inset
        let height = bounds.height - (WordTheme.ribbonUsesCard ? 5 : 1)
        for (i, g) in groups.enumerated() {
            g.setMode(modes[i])
            var w = width(i)
            if modes[i] != .collapsed, let flex = g.flexible {
                let add = min(extra, max(0, flex.maxWidth - flex.minWidth))
                extra -= add
                g.setFlexibleWidth(flex.minWidth + add)
                w += add
            }
            let r = NSRect(x: x, y: 0, width: w, height: height)
            g.frame = isRTLLayout ? NSRect(x: bounds.width - r.maxX, y: 0, width: w, height: height) : r
            x += w
        }
    }
}

// MARK: - Group

/// A ribbon group: controls, a centred label underneath, a separator line on the trailing side
/// and an optional dialog launcher (↘) in the bottom trailing corner.
final class RibbonGroup: NSView, NSViewToolTipOwner {
    enum Mode: Int { case full, compact, collapsed }

    let title: String
    let content: NSView
    let collapsedIcon: RibbonIcon
    var launcher: (RibbonTip, () -> Void)? { didSet { widthCache.removeAll() } }
    /// Small buttons whose labels are hidden in the compact mode.
    var compactButtons: [RibbonButton] = [] { didSet { widthCache.removeAll() } }
    /// The Styles gallery: takes the ribbon's extra width.
    var flexible: StyleGalleryView? {
        didSet {
            guard let flexible else { return }
            flexibleWidth = flexible.widthAnchor.constraint(equalToConstant: flexible.minWidth)
            flexibleWidth?.isActive = true
            widthCache.removeAll()
        }
    }
    /// Replaces the collapsed group's popover (Styles opens its menu instead).
    var collapsedDropdown: ((RibbonButton) -> Void)?
    weak var ribbon: RibbonView?

    private(set) var mode: Mode = .full
    private var widthCache: [Mode: CGFloat] = [:]
    private var flexibleWidth: NSLayoutConstraint?
    private var collapsedButton: RibbonButton?
    private var launcherHover = false { didSet { if oldValue != launcherHover { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    static let padding: CGFloat = 5

    init(title: String, content: NSView, collapsedIcon: RibbonIcon) {
        self.title = title
        self.content = content
        self.collapsedIcon = collapsedIcon
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: RibbonMetrics.bodyHeight))
        attachContent()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func pin(_ v: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.padding),
            v.centerYAnchor.constraint(equalTo: topAnchor, constant: RibbonMetrics.contentTop + RibbonMetrics.contentHeight / 2),
        ])
    }

    private func attachContent() {
        guard content.superview !== self else { return }
        content.removeFromSuperview()
        addSubview(content)
        pin(content)
    }

    private var labelWidth: CGFloat {
        ceil((title as NSString).size(withAttributes: [.font: WordTheme.groupLabelFont]).width) + (launcher != nil ? 32 : 10)
    }

    private func applyLabels(_ show: Bool) {
        for b in compactButtons { b.showsLabel = show }
    }

    private func makeCollapsedButton() -> RibbonButton {
        if let b = collapsedButton { return b }
        let b = RibbonButton(size: .large, behavior: .menu, label: title, icon: collapsedIcon)
        b.tip = RibbonTip(title)
        b.dropdown = { [weak self] button in self?.openCollapsed(from: button) }
        b.isHidden = true
        addSubview(b)
        pin(b)
        collapsedButton = b
        return b
    }

    /// Width of the group in `mode` (content or collapsed button, label, padding, separator).
    func width(for m: Mode) -> CGFloat {
        if let w = widthCache[m] { return w }
        let w: CGFloat
        switch m {
        case .collapsed:
            w = makeCollapsedButton().intrinsicContentSize.width + 2 * Self.padding + 1
        case .full, .compact:
            let contentWidth: CGFloat
            if let flexible {
                contentWidth = flexible.minWidth
            } else {
                applyLabels(m == .full)
                contentWidth = ceil(content.fittingSize.width)
                applyLabels(mode == .full)
            }
            w = max(contentWidth, labelWidth) + 2 * Self.padding + 1
        }
        widthCache[m] = w
        return w
    }

    func invalidateWidths() { widthCache.removeAll() }

    func setMode(_ m: Mode) {
        guard m != mode else { return }
        if mode == .collapsed { RibbonPopover.close() }
        mode = m
        attachContent()
        applyLabels(m == .full)
        content.isHidden = m == .collapsed
        if m == .collapsed {
            makeCollapsedButton().isHidden = false
        } else {
            collapsedButton?.isHidden = true
        }
        needsDisplay = true
        updateToolTips()
    }

    func setFlexibleWidth(_ w: CGFloat) {
        if let c = flexibleWidth, abs(c.constant - w) > 0.5 { c.constant = w }
    }

    /// A collapsed group shows its controls in a popover.
    private func openCollapsed(from button: RibbonButton) {
        if let custom = collapsedDropdown {
            custom(button)
            return
        }
        content.removeFromSuperview()
        content.isHidden = false
        applyLabels(true)
        let host = CollapsedGroupHost(title: title, content: content)
        RibbonPopover.show(host, relativeTo: button) { [weak self] in
            guard let self else { return }
            self.attachContent()
            self.content.isHidden = self.mode == .collapsed
            self.applyLabels(self.mode == .full)
        }
        ribbon?.validate(ribbon?.selectedTab)
    }

    // MARK: Drawing

    private var launcherRect: NSRect {
        mirrored(NSRect(x: bounds.width - 1 - 15, y: RibbonMetrics.contentTop + RibbonMetrics.contentHeight + 2, width: 13, height: 13))
    }

    override func draw(_ dirtyRect: NSRect) {
        // Separator on the trailing side.
        WordTheme.groupSeparator.setFill()
        mirrored(NSRect(x: bounds.width - 1, y: 5, width: 1, height: bounds.height - 10)).fill()
        guard mode != .collapsed else { return }
        let s = NSAttributedString(string: title, attributes: [.font: WordTheme.groupLabelFont, .foregroundColor: WordTheme.groupLabel])
        let size = s.size()
        let labelTop = RibbonMetrics.contentTop + RibbonMetrics.contentHeight + 1
        let area = mirrored(NSRect(x: 0, y: labelTop, width: bounds.width - 1, height: bounds.height - labelTop))
        s.draw(at: NSPoint(x: area.midX - size.width / 2, y: labelTop + (area.height - size.height) / 2))
        if launcher != nil {
            let r = launcherRect
            if launcherHover {
                WordTheme.hover.setFill()
                NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
            }
            drawLauncherGlyph(in: r.insetBy(dx: 3, dy: 3))
        }
    }

    /// Word's dialog launcher: a corner bracket with a diagonal arrow pointing to it.
    private func drawLauncherGlyph(in r: NSRect) {
        let ink = WordTheme.resolved(WordTheme.groupLabel)
        let rtl = isRTLLayout
        let p = NSBezierPath()
        p.lineWidth = 1
        let cornerX = rtl ? r.minX : r.maxX
        let farX = rtl ? r.maxX : r.minX
        p.move(to: NSPoint(x: farX, y: r.maxY))
        p.line(to: NSPoint(x: cornerX, y: r.maxY))
        p.line(to: NSPoint(x: cornerX, y: r.minY))
        let tip = NSPoint(x: rtl ? r.minX + 1.5 : r.maxX - 1.5, y: r.maxY - 1.5)
        p.move(to: NSPoint(x: rtl ? r.maxX - 1 : r.minX + 1, y: r.minY + 1))
        p.line(to: tip)
        p.move(to: tip)
        p.line(to: NSPoint(x: tip.x + (rtl ? 3.2 : -3.2), y: tip.y))
        p.move(to: tip)
        p.line(to: NSPoint(x: tip.x, y: tip.y - 3.2))
        ink.setStroke()
        p.stroke()
    }

    // MARK: Launcher interaction

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
        updateToolTips()
    }

    private func updateToolTips() {
        removeAllToolTips()
        if launcher != nil && mode != .collapsed { addToolTip(launcherRect, owner: self, userData: nil) }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        launcher?.0.plainText ?? ""
    }

    override func mouseMoved(with event: NSEvent) {
        launcherHover = launcher != nil && mode != .collapsed && launcherRect.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) { launcherHover = false }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let launcher, mode != .collapsed, launcherRect.contains(p) {
            launcher.1()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateToolTips()
    }
}

/// Popover content of a collapsed group: the group's controls and its label.
private final class CollapsedGroupHost: NSView {
    private let title: String

    init(title: String, content: NSView) {
        self.title = title
        let fit = content.fittingSize
        let labelW = ceil((title as NSString).size(withAttributes: [.font: WordTheme.groupLabelFont]).width)
        let size = NSSize(width: max(fit.width, labelW) + 16, height: fit.height + 8 + 20)
        super.init(frame: NSRect(origin: .zero, size: size))
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 6),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        WordTheme.ribbonBackground.setFill()
        bounds.fill()
        let s = NSAttributedString(string: title, attributes: [.font: WordTheme.groupLabelFont, .foregroundColor: WordTheme.groupLabel])
        let size = s.size()
        s.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: bounds.height - 18))
    }
}
