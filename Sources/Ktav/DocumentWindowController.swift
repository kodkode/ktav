import AppKit
import KtavCore

/// Keeps the pages horizontally centred when the window is wider than the page.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        if let doc = documentView, rect.width > doc.frame.width {
            rect.origin.x = (doc.frame.width - rect.width) / 2
        }
        return rect
    }
}

/// The document window, laid out like Microsoft Word:
///
/// * a transparent, full-size title bar whose toolbar (unified compact) holds the Quick Access
///   Toolbar, the centred title and the search box (`TitleBarController`);
/// * `ChromeBandView` painting the Word-blue band behind the title bar and the tab row;
/// * the ribbon (tab row + body), the ruler, the pages (scroll view) and the status bar.
final class DocumentWindowController: NSWindowController, NSWindowDelegate, PagedTextEngineDelegate {

    let engine: PagedTextEngine
    let scrollView = NSScrollView()
    private(set) var ribbon: RibbonView!
    private(set) var statusBar: StatusBarView!
    private(set) var ruler: RulerView!
    private(set) var titleBar: TitleBarController!
    /// Headings, search and notes beside the pages (View ▸ Navigation Sidebar).
    private(set) lazy var navigation = NavigationSidebar(controller: self)
    private var band: ChromeBandView!
    private var documentTop: NSLayoutConstraint!
    private var statsWorkItem: DispatchWorkItem?
    /// Incremented for every statistics run: a result that arrives after a newer run started is dropped.
    private var statsGeneration = 0
    private var refreshScheduled = false

    static let zoomSteps: [CGFloat] = [0.5, 0.67, 0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
    private static let statusBarKey = "KtavShowStatusBar"

    var ktavDocument: KtavDocument? { document as? KtavDocument }
    var settings: KtavSettings { .shared }

    init(document: KtavDocument) {
        engine = PagedTextEngine(textStorage: document.textStorage, geometry: document.geometry,
                                 headerFooter: document.headerFooter, bodyFontFamily: document.bodyFontFamily,
                                 bodyFontSize: document.bodyFontSize, interactive: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 900, height: 480)
        window.tabbingMode = .automatic
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        super.init(window: window)
        window.delegate = self
        shouldCascadeWindows = true
        buildLayout()
        engine.delegate = self
        if let screen = NSScreen.main {
            let vis = screen.visibleFrame
            let h = min(vis.height - 40, 1000)
            window.setContentSize(NSSize(width: max(900, min(vis.width - 80, 1180)), height: h))
            window.center()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: - Layout

    private func buildLayout() {
        guard let window else { return }
        titleBar = TitleBarController(controller: self)
        window.toolbar = titleBar.toolbar
        band = ChromeBandView()
        ribbon = RibbonView(controller: self)
        ruler = RulerView(controller: self)
        statusBar = StatusBarView(controller: self)

        let clip = CenteringClipView()
        clip.drawsBackground = true
        clip.backgroundColor = PagedTextEngine.canvasColor
        scrollView.contentView = clip
        scrollView.documentView = engine.canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = PagedTextEngine.canvasColor
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.25
        scrollView.maxMagnification = 4
        scrollView.findBarPosition = .aboveContent
        // The Word ruler (RulerView) replaces AppKit's ruler.
        scrollView.hasHorizontalRuler = false
        scrollView.hasVerticalRuler = false
        scrollView.rulersVisible = false
        scrollView.borderType = .noBorder

        ruler.isHidden = !settings.showRuler
        let defaults = UserDefaults.standard
        statusBar.isHidden = defaults.object(forKey: Self.statusBarKey) != nil && !defaults.bool(forKey: Self.statusBarKey)

        // The ruler belongs to the pages, so the sidebar stands beside both (as Word's pane does).
        let pages = NSStackView(views: [ruler, scrollView])
        let middle = NSStackView(views: [navigation, pages])
        middle.orientation = .horizontal
        middle.alignment = .height
        let lower = NSStackView(views: [middle, statusBar])
        for stack in [pages, lower] { stack.orientation = .vertical }
        for stack in [pages, middle, lower] {
            stack.spacing = 0
            stack.distribution = .fill
            stack.detachesHiddenViews = true
        }
        lower.translatesAutoresizingMaskIntoConstraints = false
        for v in [ruler!, scrollView, statusBar!, band!, ribbon!, navigation, pages, middle] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let content = NSView()
        content.addSubview(lower)
        content.addSubview(band)
        content.addSubview(ribbon)   // on top: a collapsed ribbon opens over the document
        window.contentView = content

        let ribbonTop: NSLayoutConstraint
        if let guide = window.contentLayoutGuide as? NSLayoutGuide {
            ribbonTop = ribbon.topAnchor.constraint(equalTo: guide.topAnchor)
        } else {
            ribbonTop = ribbon.topAnchor.constraint(equalTo: content.topAnchor, constant: 38)
        }
        documentTop = lower.topAnchor.constraint(equalTo: ribbon.topAnchor, constant: ribbon.reservedHeight)
        NSLayoutConstraint.activate([
            band.topAnchor.constraint(equalTo: content.topAnchor),
            band.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            band.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            band.bottomAnchor.constraint(equalTo: ribbon.topAnchor, constant: RibbonMetrics.tabRowHeight),
            ribbonTop,
            ribbon.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            ribbon.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            documentTop,
            lower.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            lower.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            lower.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            middle.widthAnchor.constraint(equalTo: lower.widthAnchor),
            ruler.widthAnchor.constraint(equalTo: pages.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: pages.widthAnchor),
            statusBar.widthAnchor.constraint(equalTo: lower.widthAnchor),
            ruler.heightAnchor.constraint(equalToConstant: RulerView.height),
            statusBar.heightAnchor.constraint(equalToConstant: StatusBarView.height),
        ])
        ribbon.onReservedHeightChange = { [weak self] in
            guard let self else { return }
            self.documentTop.constant = self.ribbon.reservedHeight
        }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(magnificationChanged(_:)),
                       name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)
        // Smart zoom (two-finger double tap) changes the magnification without a live-magnify
        // notification; the clip view's bounds change in every case (and on scrolling).
        clip.postsBoundsChangedNotifications = true
        nc.addObserver(self, selector: #selector(clipBoundsChanged(_:)), name: NSView.boundsDidChangeNotification, object: clip)
        scrollView.postsFrameChangedNotifications = true
        nc.addObserver(self, selector: #selector(scrollFrameChanged(_:)), name: NSView.frameDidChangeNotification, object: scrollView)
        nc.addObserver(self, selector: #selector(themeChanged(_:)), name: WordTheme.didChangeNotification, object: nil)
        window.initialFirstResponder = engine.textViews.first
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refreshAll()
    }

    func windowDidResignKey(_ notification: Notification) {
        // A collapsed ribbon's peek closes when the user moves to another window (not when one of
        // the ribbon's own popovers takes the keyboard).
        if !RibbonPopover.isShown { ribbon.endPeek() }
    }

    func windowWillClose(_ notification: Notification) {
        statsWorkItem?.cancel()
        statsGeneration += 1
        navigation.cancelReload()
        NotificationCenter.default.removeObserver(self)
        ribbon.endPeek()
        RibbonPopover.close()
        RibbonToolTip.shared.cancel()
        engine.detach()
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (document as? NSDocument)?.undoManager
    }

    override var document: AnyObject? {
        didSet {
            guard document != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let tv = self.engine.textViews.first { self.window?.makeFirstResponder(tv) }
                self.updateTitle()
                self.refreshAll()
            }
        }
    }

    // MARK: - Title

    override func synchronizeWindowTitleWithDocumentName() {
        super.synchronizeWindowTitleWithDocumentName()
        updateTitle()
    }

    override func setDocumentEdited(_ dirtyFlag: Bool) {
        super.setDocumentEdited(dirtyFlag)
        updateTitle()
    }

    private func updateTitle() {
        guard titleBar != nil else { return }
        let doc = document as? NSDocument
        let name = doc?.displayName ?? window?.title ?? ""
        titleBar.setTitle(name, edited: doc?.isDocumentEdited ?? false, saved: doc?.fileURL != nil)
        titleBar.refresh()
    }

    // MARK: - Engine delegate

    func engineDidChangePageCount(_ engine: PagedTextEngine) {
        refreshStatus()
        ruler?.needsDisplay = true
    }

    func engineSelectionDidChange(_ engine: PagedTextEngine) {
        // Moving from a header to a footer while editing swaps the editor without an
        // editing-changed notification: its layout manager takes the formatting-marks setting too.
        if engine.isEditingHeaderFooter { syncFormattingMarks() }
        scheduleRefresh()
    }

    func engineTextDidChange(_ engine: PagedTextEngine) {
        scheduleStats()
        navigation.scheduleReload()
        scheduleRefresh()
    }

    func engineHeaderFooterEditingChanged(_ engine: PagedTextEngine) {
        syncFormattingMarks()
        refreshAll()
    }

    // MARK: - Refreshing UI

    func refreshAll() {
        refreshFormatting()
        refreshStatus()
        scheduleStats(delay: 0)
        navigation.scheduleReload()
    }

    /// Selection changes arrive in bursts (typing, dragging): refresh once per run-loop turn.
    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshFormatting()
            self.refreshStatus()
        }
    }

    /// The text view whose formatting the ribbon shows (a header/footer editor when it has focus).
    var formattingTextView: EditorTextView? {
        (window?.firstResponder as? EditorTextView) ?? engine.activeTextView
    }

    /// The body text view with the body's selection (all pages share one layout manager and one
    /// selection), never the header/footer editor.
    var bodyTextView: EditorTextView? {
        if let fr = window?.firstResponder as? EditorTextView, engine.textViews.contains(where: { $0 === fr }) { return fr }
        return engine.textViews.first
    }

    /// Commands that work on the body text (search, the find bar) leave header/footer editing
    /// first, as their ranges are body ranges. The body gets the focus only when the header/footer
    /// editor had it (a search typed in the title-bar box keeps the box focused).
    func leaveHeaderFooterEditingForBodyCommand() {
        guard engine.isEditingHeaderFooter else { return }
        let editorHadFocus = engine.headerFooterEditorView.map { window?.firstResponder === $0 } ?? false
        engine.endHeaderFooterEditing(focusBody: editorHadFocus)
    }

    func refreshFormatting() {
        guard let ribbon, let tv = formattingTextView else { return }
        let s = tv.formattingState()
        ribbon.update(with: s, document: ktavDocument, mode: engine.mode, zoom: scrollView.magnification)
        ruler.update(state: s, pageIndex: engine.currentPageIndex())
        titleBar.refresh()
    }

    func refreshStatus() {
        guard let statusBar, let tv = engine.activeTextView else { return }
        statusBar.updatePosition(page: engine.currentPageIndex() + 1, pages: engine.pageCount,
                                 direction: tv.resolvedParagraphDirection, explicit: tv.currentParagraphStyle.baseWritingDirection)
        statusBar.updateZoom(scrollView.magnification)
        statusBar.updateMode(engine.mode)
    }

    /// Word and character counts for the status bar. Counting walks the whole document, so it runs
    /// on a background queue over a snapshot of the text (long documents would otherwise freeze
    /// the window after every pause in typing and every time it becomes key).
    func scheduleStats(delay: TimeInterval = 0.4) {
        statsWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.statsGeneration += 1
            let generation = self.statsGeneration
            // Bridging the text storage's mutable backing string to a Swift String copies it: an
            // immutable snapshot that later edits on the main thread don't touch.
            let text: String = self.engine.textStorage.string
            DispatchQueue.global(qos: .utility).async {
                let stats = DocumentStats.compute(text)
                DispatchQueue.main.async { [weak self] in
                    guard let self, generation == self.statsGeneration else { return }
                    self.statusBar.updateStats(stats)
                }
            }
        }
        statsWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    @objc private func themeChanged(_ note: Notification) {
        band.needsDisplay = true
        ribbon.themeChanged()
        ribbon.body.needsLayout = true
        statusBar.themeChanged()
        titleBar.themeChanged()
        ruler.needsDisplay = true
    }

    // MARK: - Ribbon routing

    /// Ribbon controls carry the selector name in their identifier (tag and represented object on
    /// the control or menu item). We make sure the editor has focus (a ribbon box may hold it) and
    /// send the action to the responder that handles it, as the menu bar would.
    @objc func ribbonAction(_ sender: Any?) {
        guard let id = (sender as? NSUserInterfaceItemIdentification)?.identifier?.rawValue, !id.isEmpty else { return }
        var item: Any? = sender
        if let b = sender as? RibbonButton {
            // Editor actions read the tag / represented object from menu items (contract).
            let mi = NSMenuItem(title: b.label, action: nil, keyEquivalent: "")
            mi.identifier = b.identifier
            mi.tag = b.tag
            mi.representedObject = b.representedObject
            item = mi
        }
        focusEditor()
        let selector = Selector(id)
        NSApp.sendAction(selector, to: resolveTarget(selector), from: item)
        ribbon.endPeek()
        refreshFormatting()
    }

    /// Gives the keyboard focus back to the document (from a ribbon box or the search field). A
    /// document text view that has focus (the body, or a header/footer being edited) keeps it.
    func focusEditor() {
        guard let window else { return }
        if let tv = window.firstResponder as? NSTextView, !tv.isFieldEditor, tv.isEditable { return }
        if let tv = engine.activeTextView { window.makeFirstResponder(tv) }
    }

    /// The object that handles `selector`, searched as if the document had the focus: the
    /// responder chain from the editor, then the window, this controller, the document and the app.
    func resolveTarget(_ selector: Selector) -> AnyObject? {
        var start: NSResponder? = engine.activeTextView
        if let tv = window?.firstResponder as? NSTextView, !tv.isFieldEditor { start = tv }
        var r = start
        while let responder = r {
            if responder.responds(to: selector) { return responder }
            r = responder.nextResponder
        }
        if let window, window.responds(to: selector) { return window }
        if responds(to: selector) { return self }
        if let doc = document as? NSObject, doc.responds(to: selector) { return doc }
        if NSApp.responds(to: selector) { return NSApp }
        if let delegate = NSApp.delegate as? NSObject, delegate.responds(to: selector) { return delegate }
        if NSDocumentController.shared.responds(to: selector) { return NSDocumentController.shared }
        return nil
    }

    /// Enabled state (and checkmark state) of a ribbon control, from the validation of the
    /// object that would handle its action.
    func validateRibbonAction(_ selector: Selector, tag: Int, represented: Any?) -> (Bool, NSControl.StateValue) {
        if window?.attachedSheet != nil { return (false, .off) }
        guard let target = resolveTarget(selector) else { return (false, .off) }
        let probe = NSMenuItem(title: "", action: selector, keyEquivalent: "")
        probe.tag = tag
        probe.representedObject = represented
        let enabled = Self.validate(target, probe)
        var state = probe.state
        // A paragraph without a paragraph style has the document's default style, whose id isn't
        // "Normal" in files from a localized Word (Hebrew Word: "a"): check that style's items.
        if selector == Self.applyStyleSelector, state != .on, let id = represented as? String, id != "Normal",
           let normal = ktavDocument?.styles.normal, normal.id == id,
           let tv = target as? EditorTextView, tv.formattingState().styleId == nil {
            state = .on
        }
        return (enabled, state)
    }

    // MARK: - Styles

    static let applyStyleSelector = Selector(("applyStyleFromSender:"))
    private static let builtInStyles = WordStyles.builtIn(bodyFont: "Calibri", bodySize: 11)

    /// Format ▸ Styles (⇧⌘N, ⌥⌘1–3) lists Word's built-in styles by id ("Normal", "Heading1"…),
    /// but a file from a localized Word has them under other ids (Hebrew Word: Normal "a",
    /// heading 1 "1"). Returns the document's own style for `id`, so ⌥⌘1 applies the heading the
    /// file defines instead of adding a second, unrelated "Heading1" style to it.
    func documentStyleId(forBuiltIn id: String) -> String {
        let resolved = WordStyles.legacyIds[id] ?? id
        guard let styles = ktavDocument?.styles, !styles.isEmpty, styles.style(id: resolved) == nil else { return resolved }
        if resolved == "Normal", let normal = styles.normal { return normal.id }
        if resolved.hasPrefix("Heading"), let level = Int(resolved.dropFirst("Heading".count)),
           let heading = styles.heading(level) {
            return heading.id
        }
        if let builtIn = Self.builtInStyles.style(id: resolved) {
            let name = builtIn.name.lowercased()
            if let match = styles.first(where: { $0.kind == builtIn.kind && $0.name.lowercased() == name }) { return match.id }
        }
        return resolved
    }

    /// Format ▸ Styles items: the represented object is a built-in style id.
    @objc func applyBuiltInStyleFromSender(_ sender: Any?) {
        guard let id = (sender as? NSMenuItem)?.representedObject as? String else { return }
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(NSStringFromSelector(Self.applyStyleSelector))
        item.representedObject = documentStyleId(forBuiltIn: id)
        ribbonAction(item)
    }

    /// Calls `validateMenuItem:` (or `validateUserInterfaceItem:`) when the target implements it.
    static func validate(_ target: AnyObject, _ item: NSMenuItem) -> Bool {
        guard let object = target as? NSObject else { return true }
        for name in ["validateMenuItem:", "validateUserInterfaceItem:"] {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector) else { continue }
            typealias Validate = @convention(c) (AnyObject, Selector, AnyObject) -> ObjCBool
            let imp = object.method(for: selector)
            return unsafeBitCast(imp, to: Validate.self)(object, selector, item).boolValue
        }
        return true
    }

    @objc func fontSizeChanged(_ sender: NSComboBox) {
        let value = CGFloat(sender.doubleValue)
        focusEditor()
        engine.activeTextView?.applyFontSize(value)
        refreshFormatting()
    }

    // MARK: - Search

    @objc func focusSearchField(_ sender: Any?) {
        if let toolbar = window?.toolbar, toolbar.isVisible, titleBar.searchBox.window != nil {
            titleBar.searchBox.focus()
        } else {
            // The find bar searches the body (the header/footer editor has no find bar).
            leaveHeaderFooterEditingForBodyCommand()
            focusEditor()
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.tag = NSTextFinder.Action.showFindInterface.rawValue
            bodyTextView?.performTextFinderAction(item)
        }
    }

    @objc func findNextMatch(_ sender: Any?) { findAgain(backwards: false) }
    @objc func findPreviousMatch(_ sender: Any?) { findAgain(backwards: true) }

    /// ⌘G / ⇧⌘G: the find bar's search when it is open, otherwise the search box's text (or the
    /// find pasteboard's).
    private func findAgain(backwards: Bool) {
        if scrollView.isFindBarVisible {
            leaveHeaderFooterEditingForBodyCommand()
            guard let tv = bodyTextView else { return }
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.tag = (backwards ? NSTextFinder.Action.previousMatch : NSTextFinder.Action.nextMatch).rawValue
            tv.performTextFinderAction(item)
            return
        }
        var query = titleBar.searchBox.field.stringValue
        if query.isEmpty { query = NSPasteboard(name: .find).string(forType: .string) ?? "" }
        guard !query.isEmpty else { focusSearchField(nil); return }
        findInDocument(query, backwards: backwards)
    }

    /// Selects the next (previous) occurrence of `query` after (before) the selection, wrapping
    /// around; case- and niqqud-insensitive. Shares the string with the system find pasteboard.
    /// Searches the body: a header/footer being edited is closed first (its editor has its own
    /// text, so body ranges must never be applied to it).
    func findInDocument(_ query: String, backwards: Bool) {
        guard !query.isEmpty else { return }
        leaveHeaderFooterEditingForBodyCommand()
        guard let tv = bodyTextView else { return }
        let pb = NSPasteboard(name: .find)
        pb.clearContents()
        pb.setString(query, forType: .string)

        let text = engine.textStorage.mutableString
        let selection = tv.selectedRange()
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var found: NSRange
        if backwards {
            found = text.range(of: query, options: options.union(.backwards),
                               range: NSRange(location: 0, length: min(selection.location, text.length)))
            if found.location == NSNotFound {
                found = text.range(of: query, options: options.union(.backwards), range: NSRange(location: 0, length: text.length))
            }
        } else {
            let start = min(NSMaxRange(selection), text.length)
            found = text.range(of: query, options: options, range: NSRange(location: start, length: text.length - start))
            if found.location == NSNotFound {
                found = text.range(of: query, options: options, range: NSRange(location: 0, length: text.length))
            }
        }
        guard found.location != NSNotFound else { NSSound.beep(); return }
        revealInBody(found)
    }

    /// Selects a range of the body text and scrolls the page it is on into view.
    func revealInBody(_ found: NSRange) {
        leaveHeaderFooterEditingForBodyCommand()
        guard let tv = bodyTextView, NSMaxRange(found) <= engine.textStorage.length else { return }
        tv.setSelectedRange(found)
        guard found.length > 0 else { return }
        let lm = engine.layoutManager
        let glyph = lm.glyphIndexForCharacter(at: found.location)
        let container = lm.textContainer(forGlyphAt: glyph, effectiveRange: nil)
        let shown = engine.textViews.first { $0.textContainer === container } ?? tv
        shown.scrollRangeToVisible(found)
        shown.showFindIndicator(for: found)
        refreshFormatting()
        refreshStatus()
    }

    // MARK: - View

    @objc func setViewModePage(_ sender: Any?) { setMode(.page) }
    @objc func setViewModeDraft(_ sender: Any?) { setMode(.draft) }

    @objc func setViewModeFromSender(_ sender: Any?) {
        if let seg = sender as? NSSegmentedControl { setMode(seg.selectedSegment == 1 ? .draft : .page) }
    }

    func setMode(_ mode: EditorViewMode) {
        engine.setMode(mode)
        refreshAll()
        ruler.needsDisplay = true
    }

    func setZoom(_ z: CGFloat) {
        let zoom = max(scrollView.minMagnification, min(scrollView.maxMagnification, z))
        let visible = scrollView.contentView.bounds
        scrollView.setMagnification(zoom, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
        shownZoom = zoom
        refreshStatus()
        ribbon.updateZoom(zoom)
        ruler.needsDisplay = true
    }

    @objc func zoomIn(_ sender: Any?) {
        let cur = scrollView.magnification
        setZoom(Self.zoomSteps.first { $0 > cur + 0.001 } ?? cur * 1.25)
    }

    @objc func zoomOut(_ sender: Any?) {
        let cur = scrollView.magnification
        setZoom(Self.zoomSteps.last { $0 < cur - 0.001 } ?? cur / 1.25)
    }

    @objc func zoomActualSize(_ sender: Any?) { setZoom(1) }

    @objc func zoomToPercent(_ sender: Any?) {
        let percent = EditorTextView.tag(of: sender)
        guard percent > 0 else { return }
        setZoom(CGFloat(percent) / 100)
    }

    @objc func zoomFitWidth(_ sender: Any?) {
        let available = scrollView.contentSize.width - 8
        setZoom(available / max(1, engine.canvas.frame.width))
    }

    /// Fits one whole page in the window and shows the page with the insertion point.
    @objc func zoomOnePage(_ sender: Any?) {
        let available = scrollView.contentSize
        let page = engine.pageSize
        let gap = engine.pageGap
        let zoom = min((available.width - 16) / max(1, page.width + gap), (available.height - 16) / max(1, page.height + gap))
        setZoom(zoom)
        let pageRect = engine.pageRect(engine.currentPageIndex())
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: max(0, pageRect.minY - gap / 2)))
        scrollView.reflectScrolledClipView(clip)
        ruler.needsDisplay = true
    }

    @objc func zoomSliderChanged(_ sender: NSSlider) {
        setZoom(CGFloat(sender.doubleValue) / 100)
    }

    @objc func magnificationChanged(_ note: Notification) {
        refreshStatus()
        ribbon.updateZoom(scrollView.magnification)
        shownZoom = scrollView.magnification
        ruler.needsDisplay = true
    }

    private var shownZoom: CGFloat = 1

    @objc func clipBoundsChanged(_ note: Notification) {
        ruler.needsDisplay = true   // the ruler follows scrolling and zooming
        let zoom = scrollView.magnification
        guard abs(zoom - shownZoom) > 0.001 else { return }
        shownZoom = zoom
        statusBar.updateZoom(zoom)
        ribbon.updateZoom(zoom)
    }

    @objc private func scrollFrameChanged(_ note: Notification) {
        ruler.needsDisplay = true
    }

    /// Collapses or expands the ribbon (the tabs stay visible), like double-clicking a tab.
    @objc func toggleRibbon(_ sender: Any?) {
        ribbon.toggleCollapsed()
    }

    @objc func toggleStatusBar(_ sender: Any?) {
        statusBar.isHidden.toggle()
        UserDefaults.standard.set(!statusBar.isHidden, forKey: Self.statusBarKey)
        refreshFormatting()
    }

    @objc func toggleWordRuler(_ sender: Any?) {
        ruler.isHidden.toggle()
        settings.showRuler = !ruler.isHidden
        refreshFormatting()
    }

    @objc func toggleFormattingMarks(_ sender: Any?) {
        let lm = engine.layoutManager
        lm.showsInvisibleCharacters.toggle()
        lm.showsControlCharacters = lm.showsInvisibleCharacters
        lm.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: engine.textStorage.length))
        for tv in engine.textViews { tv.needsDisplay = true }
        syncFormattingMarks()
        refreshFormatting()
    }

    /// Headers and footers (drawn on the pages, or edited in place) have their own layout
    /// managers: they show ¶ and tab marks when the body does, as in Word.
    private func syncFormattingMarks() {
        let shows = engine.layoutManager.showsInvisibleCharacters
        var changed = false
        func apply(_ lm: NSLayoutManager?) {
            guard let lm, lm.showsInvisibleCharacters != shows || lm.showsControlCharacters != shows else { return }
            lm.showsInvisibleCharacters = shows
            lm.showsControlCharacters = shows
            if let storage = lm.textStorage {
                lm.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: storage.length))
            }
            changed = true
        }
        for renderer in engine.headerFooterRenderers.values { apply(renderer.layoutManager) }
        if let editor = engine.headerFooterEditorView {
            apply(editor.layoutManager)
            editor.needsDisplay = true
        }
        if changed { engine.canvas.needsDisplay = true }
    }

    // MARK: - Layout (page setup)

    @objc func showPageSetup(_ sender: Any?) {
        guard let window, let doc = ktavDocument else { return }
        let sheet = PageSetupSheet(geometry: doc.geometry, units: settings.units) { [weak doc] geometry in
            doc?.setGeometry(geometry)
        }
        sheet.present(on: window)
    }

    @objc func showHeaderFooter(_ sender: Any?) {
        guard let window, let doc = ktavDocument else { return }
        let sheet = HeaderFooterSheet(settings: doc.headerFooter) { [weak doc] hf in
            doc?.setHeaderFooter(hf)
        }
        sheet.present(on: window)
    }

    @objc func setPaperSize(_ sender: Any?) {
        guard let doc = ktavDocument else { return }
        let tag = EditorTextView.tag(of: sender)
        guard tag >= 0, tag < PaperSize.allCases.count else { return }
        // Margins too wide for the new page are scaled down (the Page Setup sheet refuses them).
        doc.setGeometry(PageSetupSheet.fittingMargins(doc.geometry.with(paper: PaperSize.allCases[tag])), actionName: L("Page Size"))
        refreshFormatting()
    }

    @objc func setPageOrientation(_ sender: Any?) {
        guard let doc = ktavDocument else { return }
        let o: PageOrientation = EditorTextView.tag(of: sender) == 1 ? .landscape : .portrait
        doc.setGeometry(PageSetupSheet.fittingMargins(doc.geometry.with(orientation: o)), actionName: L("Orientation"))
        refreshFormatting()
    }

    static let marginPresets: [PageMargins] = [.normal, .narrow, .moderate, .wide]

    @objc func setMarginsPreset(_ sender: Any?) {
        guard let doc = ktavDocument else { return }
        let tag = EditorTextView.tag(of: sender)
        guard tag >= 0, tag < Self.marginPresets.count else { return }
        var g = doc.geometry
        g.margins = Self.marginPresets[tag]
        doc.setGeometry(PageSetupSheet.fittingMargins(g), actionName: L("Margins"))
        refreshFormatting()
    }

    // MARK: - Insert / tools

    @objc func showInsertTable(_ sender: Any?) {
        guard let window else { return }
        InsertTableSheet { [weak self] rows, columns in
            self?.insertTable(rows: rows, columns: columns)
        }.present(on: window)
    }

    /// Inserts a table at the insertion point and shows the Table tab (Word switches to it after
    /// Insert Table, but not when the caret merely enters a table).
    func insertTable(rows: Int, columns: Int) {
        focusEditor()
        engine.activeTextView?.insertTable(rows: rows, columns: columns)
        refreshFormatting()
        ribbon.selectTableTab()
    }

    @objc func showWordCount(_ sender: Any?) {
        guard let window, let tv = engine.activeTextView else { return }
        // The selection is counted in the text of the view that has it: a header/footer editor has
        // its own text, so its range must never be applied to the body's.
        let sel = tv.clamped(tv.selectedRange())
        let full = DocumentStats.compute(engine.textStorage.string)
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        func n(_ v: Int) -> String { nf.string(from: NSNumber(value: v)) ?? String(v) }

        var lines = [
            "\(L("Pages")): \(n(engine.pageCount))",
            "\(L("Words")): \(n(full.words))",
            "   \(L("Hebrew words")): \(n(full.hebrewWords))",
            "   \(L("English/Latin words")): \(n(full.latinWords))",
            "\(L("Characters (no spaces)")): \(n(full.charactersNoSpaces))",
            "\(L("Characters (with spaces)")): \(n(full.characters))",
            "\(L("Paragraphs")): \(n(full.paragraphs))",
        ]
        if sel.length > 0 {
            let s = DocumentStats.compute((tv.string as NSString).substring(with: sel))
            lines.append("")
            lines.append("\(L("Selection")): " + String.localizedStringWithFormat(L("%d words"), s.words) + L(", ")
                         + String.localizedStringWithFormat(L("%d characters"), s.characters))
        }
        let alert = NSAlert()
        alert.messageText = L("Word Count")
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: L("OK"))
        alert.beginSheetModal(for: window)
    }

    // MARK: - Navigation sidebar and notes

    @objc func toggleNavigation(_ sender: Any?) {
        if navigation.isHidden {
            navigation.open(.headings)
        } else {
            // A sidebar box may have the keyboard: hand it back before the pane disappears.
            if let view = window?.firstResponder as? NSView, view.isDescendant(of: navigation),
               let tv = engine.activeTextView {
                window?.makeFirstResponder(tv)
            }
            navigation.cancelReload()
            navigation.isHidden = true
            refreshFormatting()   // the ribbon's checkbox
        }
    }

    @objc func searchDocument(_ sender: Any?) { navigation.open(.search) }
    @objc func showNotes(_ sender: Any?) { navigation.open(.notes) }

    /// Insert ▸ Footnote (tag 0) / Endnote (tag 1). Notes belong to the body text.
    @objc func insertNote(_ sender: Any?) {
        leaveHeaderFooterEditingForBodyCommand()
        focusEditor()
        navigation.open(.notes)
        bodyTextView?.showNote(EditorTextView.tag(of: sender) == 0 ? .footnote : .endnote)
    }

    // MARK: - Menu validation

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if window?.attachedSheet != nil { return false }   // nothing may change behind an open sheet
        if let enabled = validateReviewItem(item) { return enabled }
        switch item.action {
        case #selector(toggleNavigation(_:)): item.state = navigation.isHidden ? .off : .on
        case #selector(ribbonAction(_:)):
            // Ribbon dropdown menus: validate the selector the item will send.
            guard let id = item.identifier?.rawValue, !id.isEmpty else { return false }
            let (enabled, state) = validateRibbonAction(Selector(id), tag: item.tag, represented: item.representedObject)
            item.state = state
            return enabled
        case #selector(applyBuiltInStyleFromSender(_:)):
            guard let id = item.representedObject as? String else { return false }
            let (enabled, state) = validateRibbonAction(Self.applyStyleSelector, tag: 0, represented: documentStyleId(forBuiltIn: id))
            item.state = state
            return enabled
        case #selector(setViewModePage(_:)): item.state = engine.mode == .page ? .on : .off
        case #selector(setViewModeDraft(_:)): item.state = engine.mode == .draft ? .on : .off
        case #selector(toggleRibbon(_:)): item.state = (ribbon?.isCollapsed ?? false) ? .off : .on
        case #selector(toggleStatusBar(_:)): item.state = (statusBar?.isHidden ?? false) ? .off : .on
        case #selector(toggleWordRuler(_:)): item.state = (ruler?.isHidden ?? false) ? .off : .on
        case #selector(toggleFormattingMarks(_:)): item.state = engine.layoutManager.showsInvisibleCharacters ? .on : .off
        case #selector(zoomToPercent(_:)):
            item.state = abs(scrollView.magnification * 100 - CGFloat(item.tag)) < 0.5 ? .on : .off
        case #selector(setPaperSize(_:)):
            if let doc = ktavDocument, PaperSize.allCases.indices.contains(item.tag) {
                item.state = doc.geometry.paper == PaperSize.allCases[item.tag] ? .on : .off
            }
        case #selector(setPageOrientation(_:)):
            if let doc = ktavDocument { item.state = (doc.geometry.orientation == .landscape ? 1 : 0) == item.tag ? .on : .off }
        case #selector(setMarginsPreset(_:)):
            if let doc = ktavDocument {
                item.state = Self.marginPresets.indices.contains(item.tag) && Self.marginPresets[item.tag] == doc.geometry.margins ? .on : .off
            }
        default: break
        }
        return true
    }
}
