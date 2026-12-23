import AppKit
import CoreText
import KtavCore

enum EditorViewMode: Int {
    case page = 0     // Word's "Print Layout": real pages with margins, headers and footers
    case draft = 1    // one continuous column
}

protocol PagedTextEngineDelegate: AnyObject {
    func engineDidChangePageCount(_ engine: PagedTextEngine)
    func engineSelectionDidChange(_ engine: PagedTextEngine)
    func engineTextDidChange(_ engine: PagedTextEngine)
    /// Header/footer editing began or ended (see `PagedTextEngine.isEditingHeaderFooter`).
    func engineHeaderFooterEditingChanged(_ engine: PagedTextEngine)
}

extension PagedTextEngineDelegate {
    func engineHeaderFooterEditingChanged(_ engine: PagedTextEngine) {}
}

/// The scrollable canvas: gray background with white pages. Text views (one per page) are
/// subviews positioned inside each page's margins.
final class PageCanvasView: NSView {
    weak var engine: PagedTextEngine?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { engine?.interactive ?? false }

    override func draw(_ dirtyRect: NSRect) {
        engine?.drawCanvas(dirtyRect)
    }

    // Printing: one printed page per laid-out page.
    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        guard let e = engine else { return false }
        range.pointee = NSRange(location: 1, length: e.pageCount)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        engine?.pageRect(page - 1) ?? .zero
    }

    // Clicking the gray area or a page margin puts the caret in the nearest page. Double-clicking
    // the top or bottom margin of a page edits its header or footer (as in Word).
    override func mouseDown(with event: NSEvent) {
        guard let e = engine, e.interactive else { return super.mouseDown(with: event) }
        let p = convert(event.locationInWindow, from: nil)
        if e.isEditingHeaderFooter {
            e.headerFooterModeMouseDown(event, at: p)
            return
        }
        if event.clickCount == 2, let hit = e.headerFooterHit(at: p) {
            e.beginHeaderFooterEditing(hit.area, pageIndex: hit.pageIndex, clickPoint: p)
            return
        }
        if let tv = e.textView(nearestTo: p) {
            window?.makeFirstResponder(tv)
            tv.mouseDown(with: event)
        }
    }
}

/// Owns the layout manager, one text container per page and the text views showing them.
/// Shared by the editor window (interactive) and by printing / PDF export (non-interactive).
///
/// Pagination follows Apple's TextEdit: pages are added from the layout manager's
/// "did complete layout" callback while layout runs (in the background for long documents), so
/// typing never forces the whole document to be laid out again.
final class PagedTextEngine: NSObject, NSLayoutManagerDelegate, NSTextViewDelegate {
    let textStorage: NSTextStorage
    let layoutManager: NSLayoutManager = KtavLayoutManager()
    let canvas = PageCanvasView()
    let interactive: Bool
    weak var delegate: PagedTextEngineDelegate?

    private(set) var textViews: [EditorTextView] = []
    private(set) var mode: EditorViewMode = .page

    var geometry: PageGeometry {
        didSet {
            guard geometry != oldValue else { return }
            endHeaderFooterEditing()
            headerFooterVersion += 1
            rebuild()
        }
    }
    /// Font of the document's body text (fallback for header/footer text).
    var bodyFontFamily: String { didSet { canvas.needsDisplay = true } }
    var bodyFontSize: Double { didSet { canvas.needsDisplay = true } }

    /// Rich headers and footers drawn on every page: the document's live content in a window, a
    /// snapshot when printing.
    var headerFooterContent: HeaderFooterContent? {
        didSet {
            guard headerFooterContent !== oldValue else { return }
            if isEditingHeaderFooter { endHeaderFooterEditing(content: oldValue) }
            observeHeaderFooterStorages(old: oldValue)
            headerFooterVersion += 1
            canvas.needsDisplay = true
        }
    }

    private var isRebuilding = false
    /// Set by `detach()`: work scheduled before it must not touch the text or the window any more.
    private var isDetached = false
    /// The last `paginateFully()` placed all of the text inside its pages. False: some of it is on
    /// no page or runs off the bottom of one, so printing would lose it.
    private(set) var paginationComplete = false
    /// Text whose tables may have rows to split or join (see `TableRowSplitter`).
    private var rowSplitDirty: NSRange?
    private var rowSplitScheduled = false
    private var isSplittingRows = false
    private var trimScheduled = false
    private var pageNotificationScheduled = false
    private var shrinkScheduled = false

    // Header/footer drawing and in-place editing (see HeaderFooterEditor.swift).
    var headerFooterVersion = 0
    var headerFooterRenderers: [HeaderFooterRenderKey: HeaderFooterRenderer] = [:]
    /// Whether a slot holds page-number fields, as of a header/footer version.
    var headerFooterFieldSlots: [HeaderFooterSlot: (version: Int, hasFields: Bool)] = [:]
    /// Formatting marks shown/hidden (hidden text appears while they are shown).
    private var formattingMarksObservation: NSKeyValueObservation?
    /// Hidden text carries a dotted underline (a temporary attribute) while marks are shown.
    private var hiddenTextMarked = false
    /// The slot and page being edited in place, nil when the body is edited.
    var headerFooterEditing: (slot: HeaderFooterSlot, pageIndex: Int)?
    /// The text view editing the header/footer (a subview of the canvas while editing).
    var headerFooterEditorView: EditorTextView?
    /// Covers the body while a header/footer is edited: dims it and catches clicks.
    lazy var headerFooterShield: HeaderFooterShieldView = {
        let v = HeaderFooterShieldView(frame: canvas.bounds)
        v.engine = self
        v.autoresizingMask = [.width, .height]
        return v
    }()
    var headerFooterLayoutScheduled = false

    /// Word's Print Layout: 20–24 pt between pages.
    var pageGap: CGFloat { interactive ? 22 : 0 }

    /// True while the user edits a header or footer in place (double-click in the header area).
    var isEditingHeaderFooter: Bool { headerFooterEditing != nil }

    /// - Parameter headerFooter: simple settings shown until the document hands over its rich
    ///   content (`headerFooterContent`).
    init(textStorage: NSTextStorage, geometry: PageGeometry, headerFooter: HeaderFooterSettings = HeaderFooterSettings(),
         bodyFontFamily: String, bodyFontSize: Double, interactive: Bool) {
        self.textStorage = textStorage
        self.geometry = geometry
        self.bodyFontFamily = bodyFontFamily
        self.bodyFontSize = bodyFontSize
        self.interactive = interactive
        super.init()
        layoutManager.delegate = self
        layoutManager.allowsNonContiguousLayout = false
        layoutManager.usesFontLeading = true
        textStorage.addLayoutManager(layoutManager)
        NotificationCenter.default.addObserver(self, selector: #selector(storageDidProcessEditing(_:)),
                                               name: NSTextStorage.didProcessEditingNotification, object: textStorage)
        canvas.engine = self
        if !interactive { canvas.appearance = NSAppearance(named: .aqua) }
        if !headerFooter.isEmpty {
            let font = TextDefaults.resolvedFont(family: bodyFontFamily, size: CGFloat(max(6, bodyFontSize)))
            let content = HeaderFooterContent()
            let texts = HeaderFooterContent.legacyTexts(headerFooter, contentWidth: geometry.contentWidth) { _ in
                var a = TextDefaults.typingAttributes()
                a[.font] = font
                return a
            }
            content.replaceAll(texts: texts, options: HeaderFooterContent.legacyOptions(headerFooter))
            headerFooterContent = content
            observeHeaderFooterStorages(old: nil)
        }
        if interactive {
            formattingMarksObservation = layoutManager.observe(\.showsInvisibleCharacters, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue != change.newValue else { return }
                DispatchQueue.main.async {
                    guard let self, !self.isDetached else { return }
                    self.formattingMarksDidChange()
                }
            }
        }
        rebuild()
    }

    /// Detach from the shared text storage (call when the window closes).
    func detach() {
        guard !isDetached else { return }
        endHeaderFooterEditing(focusBody: false)
        isDetached = true
        delegate = nil
        layoutManager.delegate = nil
        formattingMarksObservation?.invalidate()
        formattingMarksObservation = nil
        NotificationCenter.default.removeObserver(self)
        textStorage.removeLayoutManager(layoutManager)
    }

    /// A layout manager of the same class as the body's (so list markers etc. draw the same way),
    /// showing formatting marks when the body does, and hiding hidden text the same way.
    func makeAuxiliaryLayoutManager() -> NSLayoutManager {
        let cls: AnyClass = type(of: layoutManager)
        let lm = (cls as? NSObject.Type).flatMap { $0.init() as? NSLayoutManager } ?? NSLayoutManager()
        lm.usesFontLeading = true
        lm.showsInvisibleCharacters = layoutManager.showsInvisibleCharacters
        lm.showsControlCharacters = layoutManager.showsControlCharacters
        lm.delegate = AuxiliaryGlyphDelegate.shared
        return lm
    }

    // MARK: Formatting marks and hidden text

    /// Hidden text has null glyphs unless formatting marks are shown: regenerate its glyphs (and
    /// those of the headers/footers) when they are switched, and mark it with a dotted underline
    /// while it shows. Costs one scan of the text per switch; nothing while typing.
    private func formattingMarksDidChange() {
        let shows = layoutManager.showsInvisibleCharacters
        let length = textStorage.length
        let full = NSRange(location: 0, length: length)
        let hidden = GlyphTransforms.hiddenRanges(in: textStorage)
        if hiddenTextMarked {
            layoutManager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: full)
            layoutManager.removeTemporaryAttribute(.underlineColor, forCharacterRange: full)
            hiddenTextMarked = false
        }
        for r in hidden {
            layoutManager.invalidateGlyphs(forCharacterRange: r, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: r, actualCharacterRange: nil)
            if shows {
                layoutManager.addTemporaryAttributes([
                    .underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                    .underlineColor: NSColor.gray,
                ], forCharacterRange: r)
                hiddenTextMarked = true
            }
        }
        if !hidden.isEmpty { for tv in textViews { tv.needsDisplay = true } }
        // Headers and footers: drawn renderers prepare again (new glyphs); editors regenerate.
        for r in headerFooterRenderers.values {
            r.layoutManager.showsInvisibleCharacters = shows
            r.layoutManager.showsControlCharacters = layoutManager.showsControlCharacters
        }
        headerFooterVersion += 1
        for tv in headerFooterContent?.allEditorTextViews ?? [] {
            guard let lm = tv.layoutManager, let storage = tv.textStorage else { continue }
            lm.showsInvisibleCharacters = shows
            lm.showsControlCharacters = layoutManager.showsControlCharacters
            let all = NSRange(location: 0, length: storage.length)
            lm.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
            lm.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
            tv.needsDisplay = true
        }
        canvas.needsDisplay = true
    }

    // MARK: Links to bookmarks

    /// The bookmark a link points to: `.ktavAnchor` at the clicked character, or a "#name" link.
    static func bookmarkName(link: Any, storage: NSTextStorage?, at index: Int) -> String? {
        if let storage, index >= 0, index < storage.length,
           let anchor = storage.attribute(.ktavAnchor, at: index, effectiveRange: nil) as? String, !anchor.isEmpty {
            return anchor
        }
        let s = (link as? String) ?? (link as? URL)?.absoluteString
        guard let s, s.hasPrefix("#"), s.count > 1 else { return nil }
        let name = String(s.dropFirst())
        return name.removingPercentEncoding ?? name
    }

    /// Scrolls to and selects the paragraph holding the bookmark `name` (a link inside the
    /// document, e.g. a table of contents entry). Returns true when the click was handled.
    @discardableResult
    func revealBookmark(_ name: String) -> Bool {
        let length = textStorage.length
        guard interactive, length > 0, let first = textViews.first else { return false }
        var target: Int?
        textStorage.enumerateAttribute(.ktavParagraphExtras, in: NSRange(location: 0, length: length), options: []) { v, r, stop in
            if let e = v as? KtavParagraphExtras, e.bookmarks.contains(name) {
                target = r.location
                stop.pointee = true
            }
        }
        guard let start = target, start < length else {
            NSSound.beep()   // no such bookmark (handled: "#name" is not a web address)
            return true
        }
        let ns = textStorage.mutableString
        let paragraph = ns.paragraphRange(for: NSRange(location: start, length: 0))
        var end = NSMaxRange(paragraph)
        while end > paragraph.location, KtavLayoutManager.isParagraphBreak(ns.character(at: end - 1)) { end -= 1 }
        let range = NSRange(location: paragraph.location, length: end - paragraph.location)
        // Scrolling the first view lays the text out up to there (adding pages as needed).
        first.setSelectedRange(range)
        first.scrollRangeToVisible(range)
        if mode == .page {
            let glyph = layoutManager.glyphIndexForCharacter(at: min(range.location, length - 1))
            if glyph < layoutManager.numberOfGlyphs,
               let c = layoutManager.textContainer(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true),
               let i = layoutManager.textContainers.firstIndex(where: { $0 === c }), i < textViews.count {
                textViews[i].window?.makeFirstResponder(textViews[i])
                textViews[i].scrollRangeToVisible(range)
            }
        } else {
            first.window?.makeFirstResponder(first)
        }
        delegate?.engineSelectionDidChange(self)
        return true
    }

    // MARK: Geometry

    var pageSize: NSSize { NSSize(width: geometry.width, height: geometry.height) }
    var contentSize: NSSize { NSSize(width: geometry.contentWidth, height: geometry.contentHeight) }
    var pageCount: Int { mode == .page ? max(1, textViews.count) : 1 }

    func pageRect(_ index: Int) -> NSRect {
        NSRect(x: pageGap, y: pageGap + CGFloat(index) * (pageSize.height + pageGap),
               width: pageSize.width, height: pageSize.height)
    }

    func textRect(forPage index: Int) -> NSRect {
        let p = pageRect(index)
        return NSRect(x: p.minX + CGFloat(geometry.margins.left), y: p.minY + CGFloat(geometry.margins.top),
                      width: contentSize.width, height: contentSize.height)
    }

    func updateCanvasSize() {
        var size = NSSize(width: pageSize.width + 2 * pageGap, height: 0)
        switch mode {
        case .page:
            size.height = CGFloat(pageCount) * (pageSize.height + pageGap) + pageGap
        case .draft:
            let textBottom = textViews.first?.frame.maxY ?? 0
            size.height = max(textBottom + CGFloat(geometry.margins.bottom) + pageGap, pageRect(0).maxY + pageGap)
        }
        if canvas.frame.size != size { canvas.setFrameSize(size) }
        canvas.needsDisplay = true
    }

    // MARK: Text views

    private func makeContainer(size: NSSize) -> NSTextContainer {
        let container = PageTextContainer(size: size)
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        return container
    }

    /// Text views sharing one layout manager also share editing state (selection, typing
    /// attributes, spell checking, smart quotes, delegate…). That state is configured only for the
    /// very first view, so new pages and view changes never reset choices made in the Edit menu.
    private func makeTextView(container: NSTextContainer, frame: NSRect, configureShared: Bool) -> EditorTextView {
        let tv = EditorTextView(frame: frame, textContainer: container)
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = false
        tv.autoresizingMask = []
        tv.textContainerInset = .zero
        tv.drawsBackground = false
        tv.appearance = NSAppearance(named: .aqua)   // the page is paper: always black on white
        guard configureShared else { return tv }

        let settings = KtavSettings.shared
        tv.isEditable = interactive
        tv.isSelectable = interactive
        tv.isRichText = true
        tv.importsGraphics = true
        tv.allowsImageEditing = true
        tv.allowsUndo = true
        tv.usesFontPanel = true
        tv.usesRuler = false   // Ktav draws its own Word-style ruler
        tv.usesFindBar = interactive
        tv.isIncrementalSearchingEnabled = true
        tv.isContinuousSpellCheckingEnabled = interactive && settings.spellCheck
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = settings.smartQuotes
        tv.isAutomaticDashSubstitutionEnabled = settings.smartQuotes
        tv.isAutomaticLinkDetectionEnabled = false
        tv.insertionPointColor = .black
        tv.defaultParagraphStyle = TextDefaults.paragraphStyle()
        tv.linkTextAttributes = [.foregroundColor: NSColor(srgbRed: 0.02, green: 0.39, blue: 0.76, alpha: 1),
                                 .underlineStyle: NSUnderlineStyle.single.rawValue,
                                 .cursor: NSCursor.pointingHand]
        tv.delegate = self
        if textStorage.length == 0 {
            tv.typingAttributes = TextDefaults.typingAttributes()
        } else {
            // The caret starts before the first character; AppKit only looks at the text when the
            // selection moves, so typing at once would come out in Helvetica 12.
            var first = HeaderFooterFields.typingAttributesWithoutPlaceholders(textStorage.attributes(at: 0, effectiveRange: nil))
            for key in [NSAttributedString.Key.attachment, .link] { first.removeValue(forKey: key) }
            tv.typingAttributes = first
        }
        return tv
    }

    /// The view is made, placed and listed before its container joins the layout manager (as in
    /// TextEdit): a view attached to the layout manager can lay text out synchronously (when it is
    /// configured or marked for display), which calls the layout delegate — and so `addPage` —
    /// again. Done the other way round, the nested pages were listed before this one, page views
    /// no longer matched their containers and their places, and trimming removed the wrong ones:
    /// most of a long pasted text vanished at the next keystroke.
    @discardableResult
    private func addPage() -> EditorTextView {
        let index = textViews.count
        let container = makeContainer(size: contentSize)
        let tv = makeTextView(container: container, frame: textRect(forPage: index), configureShared: index == 0)
        if isEditingHeaderFooter, headerFooterShield.superview === canvas {
            canvas.addSubview(tv, positioned: .below, relativeTo: headerFooterShield)
        } else {
            canvas.addSubview(tv)
        }
        textViews.append(tv)
        layoutManager.addTextContainer(container)
        updateCanvasSize()
        return tv
    }

    private func removeLastPage() {
        guard textViews.count > 1 else { return }
        let tv = textViews.removeLast()
        let hadFocus = tv.window?.firstResponder === tv
        layoutManager.removeTextContainer(at: layoutManager.textContainers.count - 1)
        tv.removeFromSuperview()
        if hadFocus, let last = textViews.last { last.window?.makeFirstResponder(last) }
        updateCanvasSize()
    }

    @objc private func draftFrameChanged(_ note: Notification) {
        updateCanvasSize()
    }

    func setMode(_ newMode: EditorViewMode) {
        guard newMode != mode else { return }
        mode = newMode
        rebuild()
    }

    /// Lays the document out again after a view-mode or page-geometry change.
    ///
    /// The first page's text view is kept and given the new container in place of its old one
    /// (the other pages go), so the views' shared state — selection, typing attributes, Edit-menu
    /// settings and the find bar, whose text finder points at that view without retaining it —
    /// survives. Making a new first view left the find bar pointing at a freed view: the app
    /// crashed when the window closed after Page → Draft → Page.
    func rebuild() {
        if isEditingHeaderFooter { endHeaderFooterEditing() }
        // The page size may have changed: every table row is checked again (before paginating
        // when printing).
        noteRowSplitting(NSRange(location: 0, length: textStorage.length))
        if !interactive { splitTallTableRows() }
        let window = canvas.window
        let hadFocus = textViews.contains { window?.firstResponder === $0 }
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)

        isRebuilding = true
        let oldViews = textViews
        let r = textRect(forPage: 0)
        let size = mode == .page ? contentSize : NSSize(width: r.width, height: CGFloat.greatestFiniteMagnitude)
        let container = makeContainer(size: size)
        let first: EditorTextView
        if let kept = oldViews.first {
            if hadFocus, window?.firstResponder !== kept { window?.makeFirstResponder(kept) }
            textViews = [kept]
            for tv in oldViews.dropFirst() { tv.removeFromSuperview() }
            while layoutManager.textContainers.count > 1 {
                layoutManager.removeTextContainer(at: layoutManager.textContainers.count - 1)
            }
            kept.replaceTextContainer(container)
            first = kept
        } else {
            layoutManager.addTextContainer(container)
            first = makeTextView(container: container, frame: r, configureShared: true)
            canvas.addSubview(first)
            textViews = [first]
        }
        first.isVerticallyResizable = mode == .draft
        first.postsFrameChangedNotifications = mode == .draft
        first.minSize = r.size
        first.maxSize = mode == .draft ? NSSize(width: r.width, height: CGFloat.greatestFiniteMagnitude) : r.size
        first.frame = r
        if mode == .draft {
            NotificationCenter.default.addObserver(self, selector: #selector(draftFrameChanged(_:)),
                                                   name: NSView.frameDidChangeNotification, object: first)
        }
        isRebuilding = false
        updateCanvasSize()
        // The new view laid text out while the delegate ignored callbacks: an overflow of the first
        // page reported then was lost.
        if mode == .page { addPageIfLastPageOverflows() }

        if !interactive {
            paginateFully()
        } else {
            if mode == .draft { first.sizeToFit() }
            if hadFocus { window?.makeFirstResponder(first) }
            window?.initialFirstResponder = first
            // Laying out up to the selection adds the pages it needs (via the layout delegate).
            first.scrollRangeToVisible(first.selectedRange())
        }
        notifyPageCountChanged()
    }

    // MARK: Pagination

    /// Pages needed when layout ends on page `lastUsedIndex`.
    private func pagesNeeded(lastUsedIndex index: Int) -> Int {
        var needed = index + 1
        let s = textStorage.mutableString
        let last: unichar = s.length > 0 ? s.character(at: s.length - 1) : 0
        if last == 0x0A || last == 0x0D || last == 0x2029 {
            // The empty line after a trailing paragraph break may sit on the next page — or fit
            // nowhere yet, when the last page is full.
            if let extra = layoutManager.extraLineFragmentTextContainer,
               let e = layoutManager.textContainers.firstIndex(where: { $0 === extra }) {
                needed = max(needed, e + 1)
            } else {
                needed = max(needed, index + 2)
            }
        } else if last == 0x0C {
            // A bare page break at the very end opens a new, empty page for the caret.
            needed = max(needed, index + 2)
        }
        return max(1, needed)
    }

    private func setPageCount(_ count: Int) {
        let n = max(1, count)
        guard n != textViews.count else { return }
        // Move the focus once, before removing the page that holds it.
        if n < textViews.count, let w = canvas.window, let fr = w.firstResponder as? EditorTextView,
           let i = textViews.firstIndex(where: { $0 === fr }), i >= n {
            w.makeFirstResponder(textViews[n - 1])
        }
        while textViews.count > n { removeLastPage() }
        while textViews.count < n { addPage() }
        // A header or footer edited on a page that is gone moves to the last page.
        if let e = headerFooterEditing, e.pageIndex >= n {
            headerFooterEditing = (e.slot, n - 1)
            layoutHeaderFooterEditor()
        }
        notifyPageCountChanged()
    }

    private func scheduleTrim() {
        guard !trimScheduled else { return }
        trimScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isDetached else { return }
            self.trimScheduled = false
            self.trimTrailingPages()
        }
    }

    /// Removes empty pages at the end, once layout has reached the end of the text.
    private func trimTrailingPages() {
        guard mode == .page, !isRebuilding else { return }
        let lm = layoutManager
        guard lm.firstUnlaidCharacterIndex() >= textStorage.length else { return }   // a later callback reschedules
        let total = lm.numberOfGlyphs
        var lastUsed = 0
        if total > 0 {
            guard let c = lm.textContainer(forGlyphAt: total - 1, effectiveRange: nil),
                  let i = lm.textContainers.firstIndex(where: { $0 === c }) else { return }
            lastUsed = i
        }
        let needed = pagesNeeded(lastUsedIndex: lastUsed)
        if needed < textViews.count { setPageCount(needed) }
    }

    /// Synchronous full pagination (used for printing and PDF export).
    func paginateFully() {
        paginationComplete = false
        guard mode == .page, !isDetached else { return }
        // Doesn't rely on the delegate: text laid out before (while it ignored callbacks) reports
        // no overflow again.
        var safety = 0
        while safety < 20_000, addPageIfLastPageOverflows() { safety += 1 }
        if !interactive { moveCutOffTableRows() }
        let lm = layoutManager
        let total = lm.numberOfGlyphs
        var lastUsed = 0
        if total > 0, let c = lm.textContainer(forGlyphAt: total - 1, effectiveRange: nil),
           let i = lm.textContainers.firstIndex(where: { $0 === c }) {
            lastUsed = i
        }
        setPageCount(pagesNeeded(lastUsedIndex: lastUsed))
        paginationComplete = allTextFitsPages()
    }

    /// Moves table rows whose last line is cut off (a line taller than its first character's font)
    /// to the next page, page by page. Only for printing: the limits would be out of date after an
    /// edit. Rows that start their page stay: they can't fit any page.
    private func moveCutOffTableRows() {
        let lm = layoutManager
        var i = 0
        while i < lm.textContainers.count, i < 20_000 {
            defer { i += 1 }
            guard let container = lm.textContainers[i] as? PageTextContainer else { continue }
            let glyphs = lm.glyphRange(for: container)
            guard glyphs.length > 0, let line = cutOffLine(glyphs, height: container.size.height),
                  let table = (textStorage.attribute(.paragraphStyle, at: line.character, effectiveRange: nil) as? NSParagraphStyle)?
                      .textBlocks.first as? NSTextTableBlock else { continue }
            let first = lm.characterIndexForGlyph(at: glyphs.location)
            let start = (textStorage.attribute(.paragraphStyle, at: first, effectiveRange: nil) as? NSParagraphStyle)?
                .textBlocks.first as? NSTextTableBlock
            if let start, start.table === table.table, start.startingRow == table.startingRow { continue }
            container.tableLimit = line.rect.minY
            lm.textContainerChangedGeometry(container)
            while addPageIfLastPageOverflows() {}
        }
    }

    /// Every glyph is on a page, in order, and none is cut off at a page's bottom.
    private func allTextFitsPages() -> Bool {
        let lm = layoutManager
        var covered = 0
        for container in lm.textContainers {
            let glyphs = lm.glyphRange(for: container)
            guard glyphs.length > 0 else { continue }
            guard glyphs.location == covered else { return false }
            if cutOffLine(glyphs, height: container.size.height) != nil { return false }
            covered = NSMaxRange(glyphs)
        }
        return covered == lm.numberOfGlyphs && lm.firstUnlaidCharacterIndex() >= textStorage.length
    }

    /// The first line of a page with glyphs that show below its bottom. TextKit places a line taller than the
    /// page on a page of its own (most of a large font's line is still visible: only what the
    /// glyphs really draw counts), and squeezes the end of a table row that can't be split into one
    /// line at the page's bottom, whose glyphs have no position and aren't shown.
    private func cutOffLine(_ glyphs: NSRange, height: CGFloat) -> (rect: NSRect, character: Int)? {
        let lm = layoutManager
        var cut: (rect: NSRect, character: Int)?
        lm.enumerateLineFragments(forGlyphRange: glyphs) { [textStorage] rect, _, _, range, stop in
            guard rect.maxY > height - 1 || rect.height < 1 else { return }
            for g in range.location..<NSMaxRange(range) {
                let c = lm.characterIndexForGlyph(at: g)
                guard c < textStorage.length else { continue }
                let property = lm.propertyForGlyph(at: g)
                let isAttachment = textStorage.attribute(.attachment, at: c, effectiveRange: nil) != nil
                guard isAttachment || property.isDisjoint(with: [.null, .controlCharacter, .elastic]) else { continue }
                var bottom = rect.minY + lm.location(forGlyphAt: g).y
                if !isAttachment, let font = textStorage.attribute(.font, at: c, effectiveRange: nil) as? NSFont {
                    bottom -= font.boundingRect(forCGGlyph: lm.cgGlyph(at: g)).minY
                }
                let squeezed = !isAttachment && lm.notShownAttribute(forGlyphAt: g) && lm.location(forGlyphAt: g) == .zero
                if rect.height < 1 || squeezed || bottom > height + 1 {
                    cut = (rect, c)
                    stop.pointee = true
                    return
                }
            }
        }
        return cut
    }

    /// Lays out the last page and adds a page when text is left over. Returns true when there are
    /// more pages to lay out (one was added here or by the layout delegate).
    @discardableResult
    private func addPageIfLastPageOverflows() -> Bool {
        let lm = layoutManager
        guard let last = lm.textContainers.last else { return false }
        let glyphs = lm.glyphRange(for: last)   // lays out through `last`; the delegate may add pages
        guard lm.textContainers.last === last else { return true }
        // An empty last page can't take what follows (taller than a page): adding pages won't help.
        guard glyphs.length > 0,
              NSMaxRange(lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)) < textStorage.length else { return false }
        addPage()
        notifyPageCountChanged()
        return true
    }

    private func notifyPageCountChanged() {
        guard interactive, !pageNotificationScheduled else { return }
        pageNotificationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isDetached else { return }
            self.pageNotificationScheduled = false
            self.delegate?.engineDidChangePageCount(self)
        }
    }

    // An object taller than a whole page (usually an image) can never be placed and would hide
    // everything after it: scale it down so it fits.
    private func scheduleShrinkOfUnplaceableContent() {
        guard !shrinkScheduled else { return }
        shrinkScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isDetached else { return }
            self.shrinkScheduled = false
            self.shrinkUnplaceableContent()
        }
    }

    private func shrinkUnplaceableContent() {
        guard mode == .page else { return }
        let lm = layoutManager
        var firstUnplaced = 0
        for c in lm.textContainers.reversed() {
            let r = lm.glyphRange(for: c)
            if r.length > 0 { firstUnplaced = NSMaxRange(r); break }
        }
        guard firstUnplaced < lm.numberOfGlyphs else { return }
        let ci = lm.characterIndexForGlyph(at: firstUnplaced)
        guard ci < textStorage.length,
              let attachment = textStorage.attribute(.attachment, at: ci, effectiveRange: nil) as? NSTextAttachment else { return }
        let ps = textStorage.attribute(.paragraphStyle, at: ci, effectiveRange: nil) as? NSParagraphStyle
        guard AttachmentSizing.fit(attachment, within: AttachmentSizing.maxSize(geometry: geometry, paragraphStyle: ps)) else { return }
        textStorage.beginEditing()
        textStorage.edited(.editedAttributes, range: NSRange(location: ci, length: 1), changeInLength: 0)
        textStorage.endEditing()
    }

    // MARK: Table rows taller than a page

    @objc private func storageDidProcessEditing(_ note: Notification) {
        guard !isSplittingRows else { return }
        // Undo and redo restore text that was split (or joined) as it should be.
        if let um = textViews.first?.undoManager, um.isUndoing || um.isRedoing { return }
        let edited = textStorage.editedRange
        guard edited.location != NSNotFound else { return }
        if var dirty = rowSplitDirty {
            let delta = textStorage.changeInLength
            if dirty.location >= edited.location + edited.length - delta {
                dirty.location += delta
            } else if NSMaxRange(dirty) > edited.location {
                dirty.length = max(0, dirty.length + delta)
            }
            rowSplitDirty = dirty
        }
        noteRowSplitting(edited)
    }

    /// Checks the table rows around `range` soon (after the current event, so in its undo group
    /// when possible).
    private func noteRowSplitting(_ range: NSRange) {
        rowSplitDirty = rowSplitDirty.map { NSUnionRange($0, range) } ?? range
        guard interactive, !rowSplitScheduled else { return }
        rowSplitScheduled = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            guard let self, !self.isDetached else { return }
            self.rowSplitScheduled = false
            self.splitTallTableRows()
        }
    }

    /// Splits the table rows taller than a page and joins parts that no longer need to be apart
    /// (see `TableRowSplitter`), around the text edited since the last check. Undoable while the
    /// document has undo history (never right after opening it).
    func splitTallTableRows() {
        guard let dirty = rowSplitDirty else { return }
        rowSplitDirty = nil
        let length = textStorage.length
        let start = min(max(0, dirty.location), length)
        let range = NSRange(location: start, length: min(max(0, dirty.length), length - start))
        let changes = TableRowSplitter.changes(in: textStorage, range: range, pageSize: contentSize,
                                               makeLayoutManager: makeAuxiliaryLayoutManager)
        guard !changes.isEmpty else { return }
        let tv = textViews.first
        let um = tv?.undoManager
        let undoable = interactive && (um?.canUndo == true || um?.canRedo == true)
        let selection = tv?.selectedRange()
        isSplittingRows = true
        defer { isSplittingRows = false }
        if undoable { tv?.breakUndoCoalescing() }
        for change in changes.reversed() {
            if undoable, let tv {
                guard tv.shouldChangeText(in: change.range, replacementString: change.replacement.string) else { continue }
                textStorage.replaceCharacters(in: change.range, with: change.replacement)
                tv.didChangeText()
            } else {
                textStorage.replaceCharacters(in: change.range, with: change.replacement)
            }
        }
        if undoable { tv?.breakUndoCoalescing() }
        if let tv, let selection {
            var start = selection.location
            var end = NSMaxRange(selection)
            for change in changes.reversed() {
                start = change.map(start)
                end = change.map(end)
            }
            let mapped = NSRange(location: min(start, textStorage.length), length: max(0, min(end, textStorage.length) - start))
            if mapped != tv.selectedRange() { tv.setSelectedRange(mapped) }
        }
    }

    // MARK: Queries

    var activeTextView: EditorTextView? {
        if let hf = headerFooterEditorView, isEditingHeaderFooter { return hf }
        if let fr = canvas.window?.firstResponder as? EditorTextView, textViews.contains(where: { $0 === fr }) { return fr }
        return textViews.first
    }

    func textView(nearestTo point: NSPoint) -> EditorTextView? {
        guard mode == .page else { return textViews.first }
        let index = Int((point.y - pageGap / 2) / (pageSize.height + pageGap))
        return textViews[max(0, min(textViews.count - 1, index))]
    }

    /// Index of the page holding the insertion point.
    func currentPageIndex() -> Int {
        if let e = headerFooterEditing { return max(0, min(pageCount - 1, e.pageIndex)) }
        guard mode == .page, let tv = textViews.first else { return 0 }
        let lm = layoutManager
        let location = tv.selectedRange().location
        if location >= textStorage.length {
            if let c = lm.extraLineFragmentTextContainer,
               let i = lm.textContainers.firstIndex(where: { $0 === c }) { return i }
            if textStorage.length == 0 { return 0 }
        }
        let charIndex = max(0, min(location, textStorage.length - 1))
        let glyph = lm.glyphIndexForCharacter(at: charIndex)
        if let c = lm.textContainer(forGlyphAt: glyph, effectiveRange: nil),
           let i = lm.textContainers.firstIndex(where: { $0 === c }) {
            return i
        }
        return 0
    }

    // MARK: Drawing

    /// The gray canvas around the pages (Word: light gray; dark in Dark Mode).
    static let canvasColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x1F / 255.0, green: 0x1F / 255.0, blue: 0x1F / 255.0, alpha: 1)
            : NSColor(srgbRed: 0xE6 / 255.0, green: 0xE6 / 255.0, blue: 0xE6 / 255.0, alpha: 1)
    }

    static let pageBorderColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.32, alpha: 1)
            : NSColor(calibratedWhite: 0.80, alpha: 1)
    }

    /// Pages whose rectangles (with the gap below them) `rect` touches; none outside the canvas.
    func pageIndexes(in rect: NSRect) -> Range<Int> {
        guard mode == .page, pageCount > 0 else { return 0..<0 }
        let step = pageSize.height + pageGap
        guard step > 0, rect.height.isFinite, rect.minY.isFinite else { return 0..<pageCount }
        let pages = CGFloat(pageCount)
        let first = Int(floor(max(0, min(pages, (rect.minY - pageGap) / step))))
        let end = Int(ceil(max(0, min(pages, (rect.maxY - pageGap) / step))))
        return first < end ? first..<end : 0..<0
    }

    func drawCanvas(_ dirtyRect: NSRect) {
        let toScreen = NSGraphicsContext.currentContextDrawingToScreen()
        let onScreen = toScreen && interactive
        if onScreen {
            Self.canvasColor.setFill()
            dirtyRect.fill()
        }
        switch mode {
        case .draft:
            let sheet = NSRect(x: pageRect(0).minX, y: pageGap, width: pageSize.width,
                               height: max(pageSize.height, canvas.bounds.height - 2 * pageGap))
            drawSheet(sheet, decorated: onScreen)
        case .page:
            for i in pageIndexes(in: dirtyRect.insetBy(dx: 0, dy: -8)) {
                let pr = pageRect(i)
                guard pr.intersects(dirtyRect.insetBy(dx: -8, dy: -8)) else { continue }
                drawSheet(pr, decorated: onScreen)
                drawHeadersAndFooters(pageIndex: i, pageRect: pr, dirtyRect: dirtyRect, onScreen: onScreen)
            }
        }
    }

    /// A white sheet; on screen with a thin border and a soft shadow (Word's Print Layout).
    private func drawSheet(_ rect: NSRect, decorated: Bool) {
        NSGraphicsContext.saveGraphicsState()
        if decorated {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.16)
            s.shadowBlurRadius = 5
            s.shadowOffset = NSSize(width: 0, height: -1.5)
            s.set()
        }
        NSColor.white.setFill()
        rect.fill()
        NSGraphicsContext.restoreGraphicsState()
        if decorated {
            Self.pageBorderColor.setStroke()
            let border = NSBezierPath(rect: rect.insetBy(dx: -0.25, dy: -0.25))
            border.lineWidth = 0.5
            border.stroke()
        }
    }

    // MARK: NSLayoutManagerDelegate

    /// TextEdit's pagination: add a page when layout fills the last page (or text is laid out
    /// nowhere); drop unused pages once layout reaches the end of the text.
    func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?,
                       atEnd layoutFinishedFlag: Bool) {
        guard mode == .page, !isRebuilding else { return }
        let containers = layoutManager.textContainers
        // A page is being added or removed (its view and container change one after the other).
        guard containers.count == textViews.count, let last = containers.last else { return }
        if !layoutFinishedFlag || textContainer == nil {
            guard textContainer == nil || textContainer === last else { return }
            // `last` is already laid out here, so asking for its glyphs is free. An empty last page
            // that still can't take the next glyph means that glyph is taller than a page.
            if layoutManager.glyphRange(for: last).length > 0 {
                addPage()
                notifyPageCountChanged()
            } else if textContainer == nil {
                scheduleShrinkOfUnplaceableContent()
            }
        } else if let tc = textContainer, let index = containers.firstIndex(where: { $0 === tc }) {
            let needed = pagesNeeded(lastUsedIndex: index)
            if needed > textViews.count {
                while textViews.count < needed { addPage() }
                notifyPageCountChanged()
            } else if needed < textViews.count {
                scheduleTrim()
            }
        }
    }

    /// Page breaks are stored as U+000C followed by a paragraph break ("\f\n"), so the text after
    /// the break starts a new paragraph. In Page Layout the paragraph break moves to the next page;
    /// in Draft it is an ordinary paragraph break. A bare U+000C (from imported files) breaks the
    /// page by itself.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        let s = textStorage.mutableString   // no copy (bridging .string would copy the document)
        guard charIndex < s.length else { return action }
        let c = s.character(at: charIndex)
        func isParagraphBreak(_ u: unichar) -> Bool { u == 0x0A || u == 0x0D || u == 0x2029 }
        if c == 0x0C {
            if charIndex + 1 < s.length, isParagraphBreak(s.character(at: charIndex + 1)) { return .zeroAdvancement }
            return mode == .page ? .containerBreak : .paragraphBreak
        }
        if isParagraphBreak(c), charIndex > 0, s.character(at: charIndex - 1) == 0x0C {
            return mode == .page ? .containerBreak : action
        }
        return action
    }

    /// Hidden text and all caps (see `GlyphTransforms`).
    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>, font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        GlyphTransforms.generate(layoutManager, glyphs: glyphs, properties: props, characterIndexes: charIndexes,
                                 font: aFont, glyphRange: glyphRange)
    }

    // MARK: NSTextViewDelegate

    /// Links to bookmarks (a table of contents…) select their target; web links open as usual.
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let name = Self.bookmarkName(link: link, storage: textView.textStorage, at: charIndex) { return revealBookmark(name) }
        guard let url = link as? URL ?? (link as? String).flatMap({ URL(string: $0) }), !Self.opensWithoutAsking(url) else { return false }
        // A document from somewhere else can link to an app or a file on this Mac.
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Open this link?")
        alert.informativeText = L("It doesn't lead to a website or an email address. Open it only if you trust this document.") + "\n\n" + url.absoluteString
        alert.addButton(withTitle: L("Cancel"))
        alert.addButton(withTitle: L("Open"))
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(url) }
        return true
    }

    /// Web and email links open on a click; anything else (file:, other apps' schemes) asks first.
    static func opensWithoutAsking(_ url: URL) -> Bool {
        ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        delegate?.engineSelectionDidChange(self)
    }

    /// ⌘B with only a caret, Ctrl+Shift on an empty paragraph… change only the typing attributes.
    func textViewDidChangeTypingAttributes(_ notification: Notification) {
        delegate?.engineSelectionDidChange(self)
    }

    func textDidChange(_ notification: Notification) {
        delegate?.engineTextDidChange(self)
    }

    /// Typing after a page-number field, a Word field, a footnote mark or a picture must not extend it.
    func textView(_ textView: NSTextView, shouldChangeTypingAttributes oldTypingAttributes: [String: Any] = [:],
                  toAttributes newTypingAttributes: [NSAttributedString.Key: Any] = [:]) -> [NSAttributedString.Key: Any] {
        HeaderFooterFields.typingAttributes(newTypingAttributes, in: textView)
    }
}

/// Glyph generation for Word character properties TextKit has no attribute for:
/// * hidden text (`KtavRunExtras.hidden`) gets null glyphs — not shown, not printed — unless the
///   layout manager shows formatting marks (Word shows hidden text with ¶ on);
/// * all caps (`KtavRunExtras.allCaps`) shows lower-case letters with their capital glyphs (the
///   text keeps its case, as in Word).
/// Runs only over the characters of each generated chunk; text without these properties costs
/// one attribute lookup per attribute run.
enum GlyphTransforms {

    static func generate(_ lm: NSLayoutManager, glyphs: UnsafePointer<CGGlyph>,
                         properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                         characterIndexes charIndexes: UnsafePointer<Int>, font: NSFont, glyphRange: NSRange) -> Int {
        let n = glyphRange.length
        guard n > 0, let storage = lm.textStorage else { return 0 }
        let length = storage.length
        let first = charIndexes[0], last = charIndexes[n - 1]
        guard first >= 0, last >= first, last < length else { return 0 }
        var runs: [(range: NSRange, hidden: Bool, caps: Bool)] = []
        storage.enumerateAttribute(.ktavRunExtras, in: NSRange(location: first, length: last - first + 1),
                                   options: []) { value, range, _ in
            if let e = value as? KtavRunExtras, e.hidden || e.allCaps { runs.append((range, e.hidden, e.allCaps)) }
        }
        guard !runs.isEmpty else { return 0 }
        let hide = !lm.showsInvisibleCharacters
        guard hide || runs.contains(where: { $0.caps }) else { return 0 }

        var newGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: n))
        var newProps = Array(UnsafeBufferPointer(start: props, count: n))
        let s = storage.mutableString
        let ctFont = font as CTFont
        var changed = false
        var ri = 0
        var previous = -1
        for i in 0..<n {
            let c = charIndexes[i]
            guard c >= 0, c < length else { continue }
            if c < previous { ri = 0 }   // character indexes normally only grow
            previous = c
            while ri < runs.count, NSMaxRange(runs[ri].range) <= c { ri += 1 }
            guard ri < runs.count, NSLocationInRange(c, runs[ri].range) else { continue }
            let run = runs[ri]
            let u = s.character(at: c)
            if run.hidden && hide {
                // Breaks stay: hidden text never joins paragraphs or pages.
                if !isBreak(u) {
                    newProps[i] = .null
                    changed = true
                }
                continue
            }
            guard run.caps, !(0xD800...0xDFFF).contains(u) else { continue }
            // Only a glyph that is exactly one character (no ligature, no decomposition).
            if i + 1 < n && (charIndexes[i + 1] == c || charIndexes[i + 1] > c + 1) { continue }
            if i > 0 && charIndexes[i - 1] == c { continue }
            guard let scalar = Unicode.Scalar(u), scalar.properties.isLowercase else { continue }
            let upper = Array(scalar.properties.uppercaseMapping.utf16)
            guard upper.count == 1 else { continue }
            var unit = upper[0]
            var glyph: CGGlyph = 0
            if CTFontGetGlyphsForCharacters(ctFont, &unit, &glyph, 1), glyph != 0 {
                newGlyphs[i] = glyph
                changed = true
            }
        }
        guard changed else { return 0 }
        newGlyphs.withUnsafeBufferPointer { g in
            newProps.withUnsafeBufferPointer { p in
                guard let gp = g.baseAddress, let pp = p.baseAddress else { return }
                lm.setGlyphs(gp, properties: pp, characterIndexes: charIndexes, font: font, forGlyphRange: glyphRange)
            }
        }
        return n
    }

    static func isBreak(_ u: unichar) -> Bool {
        u == 0x0A || u == 0x0D || u == 0x2029 || u == 0x2028 || u == 0x0C || u == 0x85
    }

    /// Ranges of hidden text (one scan of the text; used when formatting marks are switched).
    static func hiddenRanges(in storage: NSAttributedString) -> [NSRange] {
        var ranges: [NSRange] = []
        storage.enumerateAttribute(.ktavRunExtras, in: NSRange(location: 0, length: storage.length), options: []) { v, r, _ in
            guard (v as? KtavRunExtras)?.hidden == true else { return }
            if let last = ranges.last, NSMaxRange(last) == r.location {
                ranges[ranges.count - 1].length += r.length
            } else {
                ranges.append(r)
            }
        }
        return ranges
    }
}

/// Delegate of the layout managers of headers and footers (drawn or edited) and other auxiliary
/// text: hidden text and caps as in the body, and page breaks (which a header can't hold) take no
/// room instead of pushing the rest out of the single text container.
final class AuxiliaryGlyphDelegate: NSObject, NSLayoutManagerDelegate {
    static let shared = AuxiliaryGlyphDelegate()

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>, font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        GlyphTransforms.generate(layoutManager, glyphs: glyphs, properties: props, characterIndexes: charIndexes,
                                 font: aFont, glyphRange: glyphRange)
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let s = layoutManager.textStorage?.mutableString, charIndex < s.length,
              s.character(at: charIndex) == 0x0C else { return action }
        return .zeroAdvancement
    }
}
