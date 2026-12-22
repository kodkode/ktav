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

final class DocumentWindowController: NSWindowController, NSWindowDelegate, PagedTextEngineDelegate {

    let engine: PagedTextEngine
    let scrollView = NSScrollView()
    lazy var navigation = NavigationSidebar(controller: self)
    private(set) var ribbon: RibbonView!
    private(set) var statusBar: StatusBarView!
    private var statsTask: Task<Void, Never>?

    static let zoomSteps: [CGFloat] = [0.5, 0.67, 0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    var ktavDocument: KtavDocument? { document as? KtavDocument }
    var settings: KtavSettings { .shared }

    init(document: KtavDocument) {
        engine = PagedTextEngine(textStorage: document.textStorage, geometry: document.geometry,
                                 headerFooter: document.headerFooter, bodyFontFamily: document.bodyFontFamily,
                                 bodyFontSize: document.bodyFontSize, interactive: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 900, height: 480)
        window.tabbingMode = .automatic
        super.init(window: window)
        window.delegate = self
        shouldCascadeWindows = true
        buildLayout()
        engine.delegate = self
        if let screen = NSScreen.main {
            let vis = screen.visibleFrame
            let h = min(vis.height - 40, 1000)
            window.setContentSize(NSSize(width: min(vis.width - 80, 1180), height: h))
            window.center()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: - Layout

    private func buildLayout() {
        guard let window else { return }
        ribbon = RibbonView(controller: self)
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
        scrollView.hasHorizontalRuler = true
        scrollView.rulersVisible = settings.showRuler
        scrollView.borderType = .noBorder

        let separator = NSBox()
        separator.boxType = .separator

        let body = NSStackView(views: [navigation, scrollView])
        body.orientation = .horizontal
        body.alignment = .height
        body.spacing = 0
        body.detachesHiddenViews = true
        let stack = NSStackView(views: [ribbon, separator, body, statusBar])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fill
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in [ribbon!, separator, body, statusBar!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            ribbon.widthAnchor.constraint(equalTo: stack.widthAnchor),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            body.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 30),
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(magnificationChanged(_:)),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)
        // Smart zoom (two-finger double tap) changes the magnification without a live-magnify
        // notification; the clip view's bounds change in every case.
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipBoundsChanged(_:)),
                                               name: NSView.boundsDidChangeNotification, object: clip)
        window.initialFirstResponder = engine.textViews.first
    }

    override func windowDidLoad() {
        super.windowDidLoad()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refreshAll()
    }

    func windowWillClose(_ notification: Notification) {
        statsTask?.cancel()
        NotificationCenter.default.removeObserver(self)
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
                self.refreshAll()
            }
        }
    }

    // MARK: - Engine delegate

    func engineDidChangePageCount(_ engine: PagedTextEngine) { refreshStatus() }

    func engineSelectionDidChange(_ engine: PagedTextEngine) {
        refreshFormatting()
        refreshStatus()
    }

    func engineTextDidChange(_ engine: PagedTextEngine) {
        scheduleStats()
        navigation.scheduleReload()
        refreshFormatting()
        refreshStatus()
    }

    // MARK: - Refreshing UI

    func refreshAll() {
        refreshFormatting()
        refreshStatus()
        scheduleStats(delay: 0)
        navigation.scheduleReload()
    }

    func refreshFormatting() {
        guard let tv = engine.activeTextView else { return }
        ribbon.update(with: tv.formattingState(), document: ktavDocument, mode: engine.mode, zoom: scrollView.magnification)
    }

    func refreshStatus() {
        guard let tv = engine.activeTextView else { return }
        statusBar.updatePosition(page: engine.currentPageIndex() + 1, pages: engine.pageCount,
                                 direction: tv.resolvedParagraphDirection, explicit: tv.currentParagraphStyle.baseWritingDirection)
        statusBar.updateZoom(scrollView.magnification)
    }

    func scheduleStats(delay: TimeInterval = 0.4) {
        statsTask?.cancel()
        statsTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            // Read TextKit only on the main thread. The asynchronous counter receives
            // a value snapshot and never holds the window or the live text storage.
            guard !Task.isCancelled, let snapshot = self?.engine.textStorage.string else { return }
            guard let stats = await DocumentStats.computeInBackground(snapshot), !Task.isCancelled else { return }
            self?.statusBar.updateStats(stats)
        }
    }

    // MARK: - Ribbon routing

    /// Ribbon controls carry the selector name in their identifier. We make sure the editor has
    /// focus (a ribbon combo box may hold it) and then send the action down the responder chain.
    @objc func ribbonAction(_ sender: Any?) {
        guard let id = (sender as? NSUserInterfaceItemIdentification)?.identifier?.rawValue, !id.isEmpty else { return }
        focusEditor()
        NSApp.sendAction(Selector(id), to: nil, from: sender)
        refreshFormatting()
    }

    func focusEditor() {
        guard let window else { return }
        if !(window.firstResponder is EditorTextView), let tv = engine.activeTextView {
            window.makeFirstResponder(tv)
        }
    }

    @objc func fontSizeChanged(_ sender: NSComboBox) {
        let value = CGFloat(sender.doubleValue)
        focusEditor()
        engine.activeTextView?.applyFontSize(value)
        refreshFormatting()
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
    }

    func setZoom(_ z: CGFloat) {
        let zoom = max(scrollView.minMagnification, min(scrollView.maxMagnification, z))
        let visible = scrollView.contentView.bounds
        scrollView.setMagnification(zoom, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
        refreshStatus()
        ribbon.updateZoom(zoom)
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

    @objc func zoomFitWidth(_ sender: Any?) {
        let available = scrollView.contentSize.width - 8
        setZoom(available / max(1, engine.canvas.frame.width))
    }

    @objc func zoomSliderChanged(_ sender: NSSlider) {
        setZoom(CGFloat(sender.doubleValue) / 100)
    }

    @objc func magnificationChanged(_ note: Notification) {
        refreshStatus()
        ribbon.updateZoom(scrollView.magnification)
        shownZoom = scrollView.magnification
    }

    private var shownZoom: CGFloat = 1

    @objc func clipBoundsChanged(_ note: Notification) {
        let zoom = scrollView.magnification
        guard abs(zoom - shownZoom) > 0.001 else { return }
        shownZoom = zoom
        statusBar.updateZoom(zoom)
        ribbon.updateZoom(zoom)
    }

    @objc func toggleRibbon(_ sender: Any?) {
        ribbon.isHidden.toggle()
    }

    @objc func toggleStatusBar(_ sender: Any?) {
        statusBar.isHidden.toggle()
    }

    @objc func toggleFormattingMarks(_ sender: Any?) {
        let lm = engine.layoutManager
        lm.showsInvisibleCharacters.toggle()
        lm.showsControlCharacters = lm.showsInvisibleCharacters
        lm.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: engine.textStorage.length))
        for tv in engine.textViews { tv.needsDisplay = true }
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
        doc.setGeometry(doc.geometry.with(paper: PaperSize.allCases[tag]), actionName: L("Page Size"))
        refreshFormatting()
    }

    @objc func setPageOrientation(_ sender: Any?) {
        guard let doc = ktavDocument else { return }
        let o: PageOrientation = EditorTextView.tag(of: sender) == 1 ? .landscape : .portrait
        doc.setGeometry(doc.geometry.with(orientation: o), actionName: L("Orientation"))
        refreshFormatting()
    }

    @objc func setMarginsPreset(_ sender: Any?) {
        guard let doc = ktavDocument else { return }
        let presets: [PageMargins] = [.normal, .narrow, .moderate, .wide]
        let tag = EditorTextView.tag(of: sender)
        guard tag >= 0, tag < presets.count else { return }
        var g = doc.geometry
        g.margins = presets[tag]
        doc.setGeometry(g, actionName: L("Margins"))
        refreshFormatting()
    }

    // MARK: - Insert / tools

    @objc func showInsertTable(_ sender: Any?) {
        guard let window else { return }
        InsertTableSheet { [weak self] rows, columns in
            guard let self else { return }
            self.focusEditor()
            self.engine.activeTextView?.insertTable(rows: rows, columns: columns)
        }.present(on: window)
    }

    @objc func showWordCount(_ sender: Any?) {
        guard let window, let tv = engine.activeTextView else { return }
        let sel = tv.selectedRange()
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
            let s = DocumentStats.compute((engine.textStorage.string as NSString).substring(with: sel))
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

    @objc func toggleNavigation(_ sender: Any?) {
        if navigation.isHidden { navigation.open(.headings) }
        else { focusEditor(); navigation.isHidden = true }
    }

    @objc func searchDocument(_ sender: Any?) { navigation.open(.search) }
    @objc func showNotes(_ sender: Any?) { navigation.open(.notes) }

    @objc func insertNote(_ sender: Any?) {
        focusEditor()
        navigation.open(.notes)
        engine.activeTextView?.showNote(EditorTextView.tag(of: sender) == 0 ? .footnote : .endnote)
    }

    // MARK: - Menu validation

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if window?.attachedSheet != nil { return false }   // nothing may change behind an open sheet
        switch item.action {
        case #selector(startTracking(_:)):
            item.state = ktavDocument?.reviewBase == nil ? .off : .on
            return item.state == .off
        case #selector(reviewChanges(_:)): return ktavDocument?.reviewBase != nil
        case #selector(addComment(_:)): return (engine.activeTextView?.selectedRange().length ?? 0) > 0
        case #selector(showComments(_:)): return ktavDocument?.review.comments.isEmpty == false
        case #selector(reviewHistory(_:)): return ktavDocument?.review.revisions.isEmpty == false
        case #selector(toggleNavigation(_:)): item.state = navigation.isHidden ? .off : .on
        case #selector(setViewModePage(_:)): item.state = engine.mode == .page ? .on : .off
        case #selector(setViewModeDraft(_:)): item.state = engine.mode == .draft ? .on : .off
        case #selector(toggleRibbon(_:)): item.state = ribbon.isHidden ? .off : .on
        case #selector(toggleStatusBar(_:)): item.state = statusBar.isHidden ? .off : .on
        case #selector(toggleFormattingMarks(_:)): item.state = engine.layoutManager.showsInvisibleCharacters ? .on : .off
        case #selector(setPaperSize(_:)):
            if let doc = ktavDocument { item.state = doc.geometry.paper == PaperSize.allCases[item.tag] ? .on : .off }
        case #selector(setPageOrientation(_:)):
            if let doc = ktavDocument { item.state = (doc.geometry.orientation == .landscape ? 1 : 0) == item.tag ? .on : .off }
        case #selector(setMarginsPreset(_:)):
            if let doc = ktavDocument {
                let presets: [PageMargins] = [.normal, .narrow, .moderate, .wide]
                item.state = item.tag < presets.count && presets[item.tag] == doc.geometry.margins ? .on : .off
            }
        default: break
        }
        return true
    }
}
