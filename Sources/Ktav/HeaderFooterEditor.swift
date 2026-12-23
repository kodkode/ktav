import AppKit
import KtavCore

/// Which renderer draws a header/footer: per slot, or per slot and page index when the slot has
/// page-number fields (`page` nil = every page).
struct HeaderFooterRenderKey: Hashable {
    var slot: HeaderFooterSlot
    var page: Int?
}

/// Lays out and draws one header/footer slot for one page, with page-number fields replaced.
/// Uses its own layout manager, so tables, images, tabs and right-to-left paragraphs draw exactly
/// as in the body.
final class HeaderFooterRenderer {
    let storage = NSTextStorage()
    let layoutManager: NSLayoutManager
    let container: NSTextContainer
    private var version = -1
    private var page = -1
    private var pages = -1
    private var width: CGFloat = -1
    private var hasFields = false

    init(layoutManager: NSLayoutManager) {
        self.layoutManager = layoutManager
        container = NSTextContainer(size: NSSize(width: 400, height: 1_000_000))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        layoutManager.allowsNonContiguousLayout = false
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
    }

    private var pageFormat: DocNumberFormat?

    var isEmpty: Bool { storage.length == 0 }

    func prepare(source: NSTextStorage, version v: Int, page p: Int, pages n: Int, width w: CGFloat,
                 pageFormat f: DocNumberFormat? = nil) {
        let sameSource = v == version && abs(w - width) < 0.01
        if sameSource && (!hasFields || (p == page && n == pages && f == pageFormat)) { return }
        if v != version { hasFields = HeaderFooterFields.containsFields(source) }
        if abs(w - width) >= 0.01 { container.size = NSSize(width: max(10, w), height: 1_000_000) }
        let text: NSAttributedString = hasFields
            ? HeaderFooterFields.substituting(source, page: p, pages: n, pageFormat: f) : source
        storage.setAttributedString(text)
        version = v
        page = p
        pages = n
        width = w
        pageFormat = f
    }

    var usedHeight: CGFloat {
        guard !isEmpty else { return 0 }
        layoutManager.ensureLayout(for: container)
        return ceil(layoutManager.usedRect(for: container).maxY)
    }

    func draw(at origin: NSPoint) {
        guard !isEmpty else { return }
        let glyphs = layoutManager.glyphRange(for: container)
        guard glyphs.length > 0 else { return }
        layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)
    }
}

/// Covers the pages while a header or footer is edited: dims the body (Word shows it at reduced
/// contrast) and takes the clicks — double-click the body to return to it, click another page's
/// header or footer to edit that one.
final class HeaderFooterShieldView: NSView {
    weak var engine: PagedTextEngine?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        engine?.drawBodyVeil(dirtyRect)
    }

    override func mouseDown(with event: NSEvent) {
        guard let e = engine else { return }
        e.headerFooterModeMouseDown(event, at: e.canvas.convert(event.locationInWindow, from: nil))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .arrow)
    }
}

// MARK: - Headers and footers on the pages

extension PagedTextEngine {

    static let headerFooterAccent = NSColor(srgbRed: 0.33, green: 0.52, blue: 0.83, alpha: 1)

    func observeHeaderFooterStorages(old: HeaderFooterContent?) {
        let nc = NotificationCenter.default
        if let old {
            for s in old.allStorages {
                nc.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: s)
            }
        }
        guard let content = headerFooterContent else { return }
        for s in content.allStorages {
            nc.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: s)
            nc.addObserver(self, selector: #selector(headerFooterStorageDidChange(_:)),
                           name: NSTextStorage.didProcessEditingNotification, object: s)
        }
    }

    /// Any header/footer text changed (typing, undo, remove, insert page number…).
    @objc func headerFooterStorageDidChange(_ note: Notification) {
        headerFooterVersion += 1
        if let e = headerFooterEditing, let s = note.object as? NSTextStorage, let content = headerFooterContent,
           s === content.storage(e.slot) {
            // Typing in the header being edited: redraw that strip of the visible pages. Layout
            // managers hear about the edit after this notification, so size the editor later.
            scheduleHeaderFooterEditorLayout()
            invalidateHeaderFooterStrips(e.slot.area)
        } else {
            canvas.setNeedsDisplay(canvas.visibleRect)
        }
    }

    /// The header (or footer) band of every visible page.
    private func invalidateHeaderFooterStrips(_ area: HeaderFooterArea) {
        let visible = canvas.visibleRect
        guard !visible.isEmpty, mode == .page else { return }
        let o = headerFooterContent?.options ?? HeaderFooterOptions()
        var height = headerFooterEditorView?.frame.height ?? 0
        for (key, r) in headerFooterRenderers where key.slot.area == area && !r.isEmpty {
            height = max(height, r.usedHeight)
        }
        let margin = CGFloat(area == .header ? geometry.margins.top : geometry.margins.bottom)
        let distance = CGFloat(area == .header ? o.headerDistance : o.footerDistance)
        let extent = min(pageSize.height, max(margin, distance + height) + 40)
        for i in pageIndexes(in: visible) {
            let pr = pageRect(i)
            let strip = area == .header
                ? NSRect(x: pr.minX - 8, y: pr.minY, width: pr.width + 16, height: extent)
                : NSRect(x: pr.minX - 8, y: pr.maxY - extent, width: pr.width + 16, height: extent)
            canvas.setNeedsDisplay(strip)
        }
    }

    /// Section options changed (different first page, distances, page numbering).
    func headerFooterOptionsDidChange() {
        headerFooterVersion += 1
        canvas.needsDisplay = true
        guard let e = headerFooterEditing, let content = headerFooterContent else { return }
        let slot = content.slot(for: e.slot.area, pageIndex: e.pageIndex)
        if slot != e.slot {
            beginHeaderFooterEditing(e.slot.area, pageIndex: e.pageIndex)
        } else {
            layoutHeaderFooterEditor()
        }
    }

    /// The renderer of a slot: one for the whole document, or — when the slot holds page-number
    /// fields, whose text differs per page — one per page, so redrawing pages doesn't lay the
    /// header out again for every page. Per-page renderers of pages far from `visible` are dropped.
    private func renderer(for slot: HeaderFooterSlot, source: NSTextStorage, page: Int, visible: Range<Int>) -> HeaderFooterRenderer {
        if headerFooterFieldSlots[slot]?.version != headerFooterVersion {
            headerFooterFieldSlots[slot] = (headerFooterVersion, HeaderFooterFields.containsFields(source))
        }
        let perPage = headerFooterFieldSlots[slot]?.hasFields ?? false
        let key = HeaderFooterRenderKey(slot: slot, page: perPage ? page : nil)
        if let r = headerFooterRenderers[key] { return r }
        if perPage && headerFooterRenderers.count > 24 {
            let low = visible.lowerBound - 2, high = visible.upperBound + 2
            for k in headerFooterRenderers.keys {
                if let p = k.page, p < low || p > high { headerFooterRenderers.removeValue(forKey: k) }
            }
        }
        let r = HeaderFooterRenderer(layoutManager: makeAuxiliaryLayoutManager())
        headerFooterRenderers[key] = r
        return r
    }

    /// The box of a header (from the header distance down) or footer (ending at the footer
    /// distance from the bottom) of `height` on a page.
    func headerFooterRect(_ area: HeaderFooterArea, pageRect pr: NSRect, height: CGFloat) -> NSRect {
        let o = headerFooterContent?.options ?? HeaderFooterOptions()
        let x = pr.minX + CGFloat(geometry.margins.left)
        let w = contentSize.width
        let limit = geometry.height / 2
        switch area {
        case .header:
            let d = CGFloat(max(0, min(o.headerDistance, limit)))
            return NSRect(x: x, y: pr.minY + d, width: w, height: height)
        case .footer:
            let d = CGFloat(max(0, min(o.footerDistance, limit)))
            return NSRect(x: x, y: pr.maxY - d - height, width: w, height: height)
        }
    }

    func drawHeadersAndFooters(pageIndex i: Int, pageRect pr: NSRect, dirtyRect: NSRect, onScreen: Bool) {
        guard let content = headerFooterContent else { return }
        let editing = headerFooterEditing
        let dimmed = onScreen && editing == nil
        let pageNumber = content.options.firstPageNumber + i
        let pages = pageCount
        let visible = interactive ? pageIndexes(in: canvas.visibleRect) : i..<(i + 1)
        for area in HeaderFooterArea.allCases {
            let slot = content.slot(for: area, pageIndex: i)
            var box: NSRect?
            if let e = editing, e.slot == slot, e.pageIndex == i, let tv = headerFooterEditorView {
                box = tv.frame   // the editing text view draws this one
            } else {
                let source = content.storage(slot)
                if source.length > 0 {
                    let r = renderer(for: slot, source: source, page: i, visible: visible)
                    r.prepare(source: source, version: headerFooterVersion, page: pageNumber, pages: pages,
                              width: contentSize.width, pageFormat: content.options.pageNumberFormat)
                    let rect = headerFooterRect(area, pageRect: pr, height: r.usedHeight)
                    box = rect
                    if rect.insetBy(dx: -6, dy: -6).intersects(dirtyRect) {
                        draw(r, in: rect, pageRect: pr, dimmed: dimmed)
                    }
                }
            }
            if onScreen && editing != nil {
                drawHeaderFooterChrome(area: area, slot: slot, pageRect: pr, contentBox: box)
            }
        }
    }

    private func draw(_ r: HeaderFooterRenderer, in rect: NSRect, pageRect: NSRect, dimmed: Bool) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: pageRect).addClip()
        if dimmed, let ctx = NSGraphicsContext.current?.cgContext {
            // Word shows headers and footers at reduced contrast while the body is edited.
            ctx.setAlpha(0.45)
            ctx.beginTransparencyLayer(in: rect.insetBy(dx: -6, dy: -6), auxiliaryInfo: nil)
            r.draw(at: rect.origin)
            ctx.endTransparencyLayer()
        } else {
            r.draw(at: rect.origin)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    func headerFooterLabel(for slot: HeaderFooterSlot) -> String {
        let o = headerFooterContent?.options ?? HeaderFooterOptions()
        let header = slot.area == .header
        switch slot.kind {
        case .first: return header ? L("First Page Header") : L("First Page Footer")
        case .even: return header ? L("Even Page Header") : L("Even Page Footer")
        case .primary:
            if o.evenAndOddHeaders { return header ? L("Odd Page Header") : L("Odd Page Footer") }
            return header ? L("Header") : L("Footer")
        }
    }

    /// The dashed boundary under the header / above the footer with its name tab (editing only).
    private func drawHeaderFooterChrome(area: HeaderFooterArea, slot: HeaderFooterSlot, pageRect pr: NSRect, contentBox: NSRect?) {
        let top = pr.minY + CGFloat(geometry.margins.top)
        let bottom = pr.maxY - CGFloat(geometry.margins.bottom)
        let y: CGFloat
        switch area {
        case .header: y = floor(max(top, (contentBox?.maxY ?? top) + 2)) + 0.5
        case .footer: y = floor(min(bottom, (contentBox?.minY ?? bottom) - 2)) + 0.5
        }
        NSGraphicsContext.saveGraphicsState()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: pr.minX, y: y))
        line.line(to: NSPoint(x: pr.maxX, y: y))
        line.lineWidth = 0.75
        let dash: [CGFloat] = [4, 3]
        line.setLineDash(dash, count: dash.count, phase: 0)
        Self.headerFooterAccent.setStroke()
        line.stroke()

        let label = headerFooterLabel(for: slot) as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10),
            .foregroundColor: NSColor(calibratedWhite: 0.2, alpha: 1),
        ]
        let ts = label.size(withAttributes: attrs)
        let w = ceil(ts.width) + 12, h = ceil(ts.height) + 4
        let rtlUI = NSApp.userInterfaceLayoutDirection == .rightToLeft
        let x = rtlUI ? pr.maxX - w - 10 : pr.minX + 10
        let tab = area == .header ? NSRect(x: x, y: y, width: w, height: h) : NSRect(x: x, y: y - h, width: w, height: h)
        let path = NSBezierPath(roundedRect: tab, xRadius: 2, yRadius: 2)
        NSColor(srgbRed: 0.89, green: 0.93, blue: 0.99, alpha: 1).setFill()
        path.fill()
        path.lineWidth = 0.5
        Self.headerFooterAccent.setStroke()
        path.stroke()
        label.draw(at: NSPoint(x: tab.minX + 6, y: tab.minY + 2), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// While a header/footer is edited: the body is veiled so it looks dimmed.
    func drawBodyVeil(_ dirtyRect: NSRect) {
        guard mode == .page, isEditingHeaderFooter else { return }
        NSColor.white.withAlphaComponent(0.55).setFill()
        for i in pageIndexes(in: dirtyRect) {
            let r = textRect(forPage: i).intersection(dirtyRect)
            if !r.isEmpty { r.fill(using: .sourceOver) }
        }
    }

    // MARK: Hit testing

    /// The header or footer area (between the page edge and the margin) under a canvas point.
    func headerFooterHit(at p: NSPoint) -> (area: HeaderFooterArea, pageIndex: Int)? {
        guard interactive, mode == .page, pageCount > 0, headerFooterContent != nil else { return nil }
        let step = pageSize.height + pageGap
        guard step > 0, p.y.isFinite else { return nil }
        let index = max(0, min(pageCount - 1, Int(floor((p.y - pageGap / 2) / step))))
        let pr = pageRect(index)
        guard pr.contains(p) else { return nil }
        if p.y < pr.minY + CGFloat(geometry.margins.top) { return (.header, index) }
        if p.y > pr.maxY - CGFloat(geometry.margins.bottom) { return (.footer, index) }
        return nil
    }

    /// A click on the canvas (or the shield) while a header/footer is edited.
    func headerFooterModeMouseDown(_ event: NSEvent, at p: NSPoint) {
        if let hit = headerFooterHit(at: p) {
            beginHeaderFooterEditing(hit.area, pageIndex: hit.pageIndex, clickPoint: p)
            return
        }
        if event.clickCount >= 2 { endHeaderFooterEditing(placeCaretAt: p) }
    }

    // MARK: Editing in place

    /// Starts editing the header or footer of a page (Word: double-click the header area, or
    /// Insert ▸ Header ▸ Edit Header). Creates empty content when there is none.
    func beginHeaderFooterEditing(_ area: HeaderFooterArea, pageIndex: Int, clickPoint: NSPoint? = nil) {
        guard interactive, mode == .page, let content = headerFooterContent, let window = canvas.window else { return }
        let index = max(0, min(pageCount - 1, pageIndex))
        let slot = content.slot(for: area, pageIndex: index)

        if let e = headerFooterEditing, e.slot == slot, let tv = headerFooterEditorView {
            // Same text, maybe another page: move the editor there.
            headerFooterEditing = (slot, index)
            layoutHeaderFooterEditor()
            if window.firstResponder !== tv { window.makeFirstResponder(tv) }
            if let p = clickPoint { placeHeaderFooterCaret(tv, at: p) }
            canvas.needsDisplay = true
            delegate?.engineSelectionDidChange(self)
            return
        }
        // Another window of the same document may be editing one.
        if let other = content.editingEngine, other !== self { other.endHeaderFooterEditing() }

        let wasEditing = isEditingHeaderFooter
        let previous = headerFooterEditorView
        let tv = content.editorTextView(for: slot, makeLayoutManager: { self.makeAuxiliaryLayoutManager() })
        content.textDelegate.engine = self
        content.editingEngine = self
        if let tc = tv.textContainer { tc.size = NSSize(width: contentSize.width, height: 1_000_000) }
        if (tv.textStorage?.length ?? 0) == 0 {
            tv.typingAttributes = content.defaultAttributes(area)
        }
        headerFooterEditing = (slot, index)
        headerFooterEditorView = tv

        let shield = headerFooterShield
        shield.frame = canvas.bounds
        if shield.superview !== canvas { canvas.addSubview(shield) }   // above the pages' text views
        canvas.addSubview(tv, positioned: .above, relativeTo: shield)
        layoutHeaderFooterEditor()
        window.makeFirstResponder(tv)
        if let old = previous, old !== tv {
            old.breakUndoCoalescing()
            old.removeFromSuperview()
        }
        if let p = clickPoint {
            placeHeaderFooterCaret(tv, at: p)
        } else {
            tv.setSelectedRange(NSRange(location: 0, length: 0))
        }
        if (tv.textStorage?.length ?? 0) == 0 {
            // A new header/footer starts in the Header/Footer style.
            tv.typingAttributes = content.defaultAttributes(area)
        }
        tv.scrollRangeToVisible(tv.selectedRange())
        shield.needsDisplay = true
        canvas.needsDisplay = true
        if wasEditing {
            delegate?.engineSelectionDidChange(self)
        } else {
            delegate?.engineHeaderFooterEditingChanged(self)
        }
    }

    private func placeHeaderFooterCaret(_ tv: NSTextView, at p: NSPoint) {
        let local = tv.convert(p, from: canvas)
        let clamped = NSPoint(x: max(0, min(tv.bounds.width - 1, local.x)), y: max(0, min(tv.bounds.height - 1, local.y)))
        let i = tv.characterIndexForInsertion(at: clamped)
        let length = tv.textStorage?.length ?? 0
        tv.setSelectedRange(NSRange(location: max(0, min(length, i)), length: 0))
    }

    /// Leaves header/footer editing (Esc, double-click the body, Close Header and Footer).
    func endHeaderFooterEditing(focusBody: Bool = true, placeCaretAt point: NSPoint? = nil) {
        endHeaderFooterEditing(content: headerFooterContent, focusBody: focusBody, placeCaretAt: point)
    }

    func endHeaderFooterEditing(content: HeaderFooterContent?, focusBody: Bool = true, placeCaretAt point: NSPoint? = nil) {
        guard let editing = headerFooterEditing else { return }
        let tv = headerFooterEditorView
        let window = canvas.window
        headerFooterEditing = nil
        headerFooterEditorView = nil
        tv?.breakUndoCoalescing()
        if focusBody, let window, !textViews.isEmpty {
            var body = textViews[max(0, min(textViews.count - 1, editing.pageIndex))]
            if let p = point, let near = textView(nearestTo: p) { body = near }
            window.makeFirstResponder(body)
            if let p = point {
                let local = body.convert(p, from: canvas)
                let i = body.characterIndexForInsertion(at: local)
                body.setSelectedRange(NSRange(location: max(0, min(textStorage.length, i)), length: 0))
            }
        } else if let tv, let window, window.firstResponder === tv {
            window.makeFirstResponder(nil)
        }
        tv?.removeFromSuperview()
        headerFooterShield.removeFromSuperview()
        if let c = content {
            if c.editingEngine === self { c.editingEngine = nil }
            if c.textDelegate.engine === self { c.textDelegate.engine = nil }
        }
        canvas.needsDisplay = true
        delegate?.engineHeaderFooterEditingChanged(self)
    }

    func scheduleHeaderFooterEditorLayout() {
        guard !headerFooterLayoutScheduled else { return }
        headerFooterLayoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.headerFooterLayoutScheduled = false
            self.layoutHeaderFooterEditor()
        }
    }

    /// Sizes the editing text view to its text and places it on its page.
    func layoutHeaderFooterEditor() {
        guard let e = headerFooterEditing, let tv = headerFooterEditorView,
              let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        if abs(tc.size.width - contentSize.width) > 0.5 { tc.size = NSSize(width: contentSize.width, height: 1_000_000) }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let h = min(max(ceil(used.maxY) + 1, 14), pageSize.height * 0.6)
        let pr = pageRect(max(0, min(pageCount - 1, e.pageIndex)))
        let rect = headerFooterRect(e.slot.area, pageRect: pr, height: h)
        if tv.frame != rect {
            tv.frame = rect
            canvas.needsDisplay = true
        }
    }

    func headerFooterEditorTextDidChange() {
        layoutHeaderFooterEditor()
        delegate?.engineSelectionDidChange(self)
    }

    func headerFooterEditorSelectionDidChange() {
        delegate?.engineSelectionDidChange(self)
    }

    /// Inserts a PAGE / NUMPAGES field at the insertion point of the header/footer being edited.
    @discardableResult
    func insertHeaderFooterField(_ field: String) -> Bool {
        guard let e = headerFooterEditing, let tv = headerFooterEditorView, let storage = tv.textStorage,
              let content = headerFooterContent else { return false }
        let sel = tv.selectedRange()
        let location = max(0, min(storage.length, sel.location))
        let range = NSRange(location: location, length: max(0, min(storage.length - location, sel.length)))
        var attrs = HeaderFooterFields.typingAttributesWithoutPlaceholders(tv.typingAttributes)
        attrs.removeValue(forKey: .attachment)
        attrs.removeValue(forKey: .link)
        attrs[.ktavField] = field
        let value = HeaderFooterFields.value(of: field, page: content.options.firstPageNumber + e.pageIndex, pages: pageCount,
                                             pageFormat: content.options.pageNumberFormat)
        guard tv.shouldChangeText(in: range, replacementString: value) else { return false }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: value, attributes: attrs))
        tv.didChangeText()
        tv.undoManager?.setActionName(HeaderFooterFields.isPageNumber(field) ? L("Insert Page Number") : L("Insert Page Count"))
        tv.setSelectedRange(NSRange(location: location + (value as NSString).length, length: 0))
        tv.typingAttributes = HeaderFooterFields.typingAttributesWithoutPlaceholders(attrs)
        return true
    }
}
