import AppKit
import KtavCore

enum EditorViewMode: Int {
    case page = 0     // Word's "Print Layout": real pages with margins, headers and footers
    case draft = 1    // one continuous column
}

protocol PagedTextEngineDelegate: AnyObject {
    func engineDidChangePageCount(_ engine: PagedTextEngine)
    func engineSelectionDidChange(_ engine: PagedTextEngine)
    func engineTextDidChange(_ engine: PagedTextEngine)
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

    // Clicking the gray area or a page margin puts the caret in the nearest page.
    override func mouseDown(with event: NSEvent) {
        guard let e = engine, e.interactive else { return super.mouseDown(with: event) }
        let p = convert(event.locationInWindow, from: nil)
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
    let layoutManager = NSLayoutManager()
    let canvas = PageCanvasView()
    let interactive: Bool
    weak var delegate: PagedTextEngineDelegate?

    private(set) var textViews: [EditorTextView] = []
    private(set) var mode: EditorViewMode = .page

    var geometry: PageGeometry { didSet { if geometry != oldValue { rebuild() } } }
    var headerFooter: HeaderFooterSettings { didSet { canvas.needsDisplay = true } }
    /// Font of the document's body text, used for headers and footers.
    var bodyFontFamily: String { didSet { canvas.needsDisplay = true } }
    var bodyFontSize: Double { didSet { canvas.needsDisplay = true } }

    private var isRebuilding = false
    private var isPaginating = false
    private(set) var paginationComplete = false
    private var detached = false
    private var trimScheduled = false
    private var pageNotificationScheduled = false
    private var shrinkScheduled = false

    var pageGap: CGFloat { interactive ? 28 : 0 }

    init(textStorage: NSTextStorage, geometry: PageGeometry, headerFooter: HeaderFooterSettings,
         bodyFontFamily: String, bodyFontSize: Double, interactive: Bool) {
        self.textStorage = textStorage
        self.geometry = geometry
        self.headerFooter = headerFooter
        self.bodyFontFamily = bodyFontFamily
        self.bodyFontSize = bodyFontSize
        self.interactive = interactive
        super.init()
        layoutManager.delegate = self
        layoutManager.allowsNonContiguousLayout = false
        layoutManager.usesFontLeading = true
        textStorage.addLayoutManager(layoutManager)
        canvas.engine = self
        if !interactive { canvas.appearance = NSAppearance(named: .aqua) }
        rebuild()
    }

    /// Detach from the shared text storage (call when the window closes).
    func detach() {
        guard !detached else { return }
        detached = true
        delegate = nil
        layoutManager.delegate = nil
        NotificationCenter.default.removeObserver(self)
        textStorage.removeLayoutManager(layoutManager)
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
        let container = NSTextContainer(size: size)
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
        tv.usesRuler = interactive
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
        if textStorage.length == 0 { tv.typingAttributes = TextDefaults.typingAttributes() }
        return tv
    }

    @discardableResult
    private func addPage() -> EditorTextView {
        let index = layoutManager.textContainers.count
        let container = makeContainer(size: contentSize)
        layoutManager.addTextContainer(container)
        let tv = makeTextView(container: container, frame: textRect(forPage: index),
                              configureShared: layoutManager.textContainers.count == 1)
        canvas.addSubview(tv)
        textViews.append(tv)
        if !isPaginating { updateCanvasSize() }
        return tv
    }

    private func removeLastPage() {
        guard textViews.count > 1 else { return }
        let tv = textViews.removeLast()
        let hadFocus = tv.window?.firstResponder === tv
        tv.removeFromSuperview()
        layoutManager.removeTextContainer(at: layoutManager.textContainers.count - 1)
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
    /// The new first page is added before the old containers are removed, so the text views'
    /// shared state (selection, typing attributes, Edit-menu settings, find bar) survives — the
    /// technique TextEdit uses when switching to Wrap to Page.
    func rebuild() {
        let window = canvas.window
        let hadFocus = textViews.contains { window?.firstResponder === $0 }
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)

        isRebuilding = true
        let oldViews = textViews
        textViews = []
        let r = textRect(forPage: 0)
        let size = mode == .page ? contentSize : NSSize(width: r.width, height: CGFloat.greatestFiniteMagnitude)
        let container = makeContainer(size: size)
        layoutManager.addTextContainer(container)
        let first = makeTextView(container: container, frame: r, configureShared: oldViews.isEmpty)
        if mode == .draft {
            first.isVerticallyResizable = true
            first.minSize = r.size
            first.maxSize = NSSize(width: r.width, height: CGFloat.greatestFiniteMagnitude)
            first.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(draftFrameChanged(_:)),
                                                   name: NSView.frameDidChangeNotification, object: first)
        }
        canvas.addSubview(first)
        textViews = [first]
        for tv in oldViews { tv.removeFromSuperview() }
        while layoutManager.textContainers.count > 1 {
            layoutManager.removeTextContainer(at: 0)
        }
        isRebuilding = false
        updateCanvasSize()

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
        notifyPageCountChanged()
    }

    private func scheduleTrim() {
        guard !trimScheduled else { return }
        trimScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.detached else { return }
            self.trimScheduled = false
            self.trimTrailingPages()
        }
    }

    /// Removes empty pages at the end, once layout has reached the end of the text.
    private func trimTrailingPages() {
        guard mode == .page, !isRebuilding, !isPaginating, interactive, !detached else { return }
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

    /// Drive each container explicitly. TextKit can finish a container at a manual
    /// break without asking the delegate for another one, even with text remaining.
    func paginateFully() {
        guard mode == .page, !detached, !isPaginating else { return }
        isPaginating = true
        paginationComplete = false
        defer {
            isPaginating = false
            updateCanvasSize()
        }
        let total = layoutManager.numberOfGlyphs
        var covered = 0
        var index = 0
        repeat {
            // Keep the existing print limit, but report incomplete output instead
            // of silently exporting a truncated document.
            guard index < 20_000 else { return }
            if index == textViews.count { addPage() }
            let container = layoutManager.textContainers[index]
            let range = layoutManager.glyphRange(for: container)
            guard range.location == covered, range.length > 0 || total == 0 else { return }
            // An oversized first line can receive a glyph range but extend below
            // the container. Allow fractional alignment rounding at the page edge.
            guard layoutManager.usedRect(for: container).maxY <= container.size.height + 0.5 else { return }
            covered = NSMaxRange(range)
            index += 1
        } while covered < total
        setPageCount(pagesNeeded(lastUsedIndex: index - 1))
        paginationComplete = true
    }

    private func notifyPageCountChanged() {
        guard interactive, !pageNotificationScheduled else { return }
        pageNotificationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.detached else { return }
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
            guard let self, !self.detached else { return }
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

    // MARK: Queries

    var activeTextView: EditorTextView? {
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
        guard mode == .page, let tv = textViews.first else { return 0 }
        let lm = layoutManager
        let location = tv.selectedRange().location
        if location >= textStorage.length {
            if textStorage.length > 0, textStorage.mutableString.character(at: textStorage.length - 1) == 0x0C {
                return pageCount - 1
            }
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

    static let canvasColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.115, green: 0.125, blue: 0.145, alpha: 1)
            : NSColor(srgbRed: 0.89, green: 0.905, blue: 0.925, alpha: 1)
    }

    /// Restrict drawing work to the visible vertical slice, including partial pages.
    func pagesIntersecting(_ rect: NSRect) -> Range<Int> {
        let visible = rect.intersection(canvas.bounds)
        guard !visible.isEmpty else { return 0..<0 }
        let stride = pageSize.height + pageGap
        let first = max(0, Int(floor((visible.minY - pageGap) / stride)))
        let end = min(pageCount, Int(ceil((visible.maxY - pageGap) / stride)))
        return first..<max(first, end)
    }

    func drawCanvas(_ dirtyRect: NSRect) {
        let toScreen = NSGraphicsContext.currentContextDrawingToScreen()
        if toScreen && interactive {
            Self.canvasColor.setFill()
            dirtyRect.fill()
        }
        switch mode {
        case .draft:
            let sheet = NSRect(x: pageRect(0).minX, y: pageGap, width: pageSize.width,
                               height: max(pageSize.height, canvas.bounds.height - 2 * pageGap))
            drawSheet(sheet, shadow: toScreen && interactive)
        case .page:
            for i in pagesIntersecting(dirtyRect) {
                let pr = pageRect(i)
                guard pr.intersects(dirtyRect) else { continue }
                drawSheet(pr, shadow: toScreen && interactive)
                drawHeaderFooter(pageIndex: i, pageRect: pr)
            }
        }
    }

    private func drawSheet(_ rect: NSRect, shadow: Bool) {
        NSGraphicsContext.saveGraphicsState()
        if shadow {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.28)
            s.shadowBlurRadius = 6
            s.shadowOffset = NSSize(width: 0, height: -2)
            s.set()
        }
        NSColor.white.setFill()
        rect.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawHeaderFooter(pageIndex: Int, pageRect pr: NSRect) {
        let hf = headerFooter
        guard !hf.isEmpty else { return }
        let font = TextDefaults.resolvedFont(family: bodyFontFamily, size: CGFloat(max(8, bodyFontSize - 2)))
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let x = pr.minX + CGFloat(geometry.margins.left)
        let width = contentSize.width
        let headerY = pr.minY + max(8, CGFloat(geometry.margins.top) / 2 - lineHeight / 2)
        let footerY = pr.maxY - max(8 + lineHeight, CGFloat(geometry.margins.bottom) / 2 + lineHeight / 2)
        let alignments: [NSTextAlignment] = [.left, .center, .right]

        for (isHeader, y) in [(true, headerY), (false, footerY)] {
            let slots = hf.slots(header: isHeader, pageIndex: pageIndex, pageCount: pageCount)
            for (i, text) in slots.enumerated() where !text.isEmpty {
                let ps = NSMutableParagraphStyle()
                ps.alignment = alignments[i]
                ps.baseWritingDirection = BidiDetector.firstStrongDirection(text) == .rightToLeft ? .rightToLeft : .leftToRight
                ps.lineBreakMode = .byTruncatingTail
                let attributed = NSAttributedString(string: text, attributes: [
                    .font: font, .foregroundColor: NSColor(calibratedWhite: 0.3, alpha: 1), .paragraphStyle: ps,
                ])
                attributed.draw(in: NSRect(x: x, y: y, width: width, height: lineHeight + 2))
            }
        }
    }

    // MARK: NSLayoutManagerDelegate

    /// TextEdit's pagination: add a page when layout fills the last page (or text is laid out
    /// nowhere); drop unused pages once layout reaches the end of the text.
    func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?,
                       atEnd layoutFinishedFlag: Bool) {
        guard mode == .page, !isRebuilding, !isPaginating, interactive, !detached else { return }
        let containers = layoutManager.textContainers
        guard let last = containers.last else { return }
        if !layoutFinishedFlag || textContainer == nil {
            guard textContainer == nil || textContainer === last else { return }
            // `last` is already laid out here, so asking for its glyphs is free. An empty last page
            // that still can't take the next glyph means that glyph is taller than a page.
            if layoutManager.glyphRange(for: last).length > 0 {
                addPage()
                // TextKit can request a spare container immediately after a break
                // without sending a final callback for the preceding page.
                scheduleTrim()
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

    // MARK: NSTextViewDelegate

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
}
