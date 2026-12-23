import AppKit
import KtavCore

/// Word's horizontal ruler above the document: aligned with the page under the caret (following
/// scrolling and zoom), gray margins and a white text area, ticks counted from the margin in the
/// user's units, draggable indent markers and tab stops. In right-to-left paragraphs it measures
/// from the right margin and the markers mirror.
final class RulerView: NSView, NSViewToolTipOwner {
    weak var controller: DocumentWindowController?

    private var state = FormattingState()
    private var pageIndex = 0
    private var drag: Drag?
    private var guide: RulerGuideView?

    private enum Marker: Equatable { case firstLine, hanging, startBox, end, tab(Int), newTab }

    private struct Drag {
        var marker: Marker
        let originalStart: CGFloat
        let originalFirst: CGFloat
        var start: CGFloat
        var end: CGFloat
        var first: CGFloat           // relative to start; negative = hanging
        var tabs: [NSTextTab]
        var tabLocation: CGFloat
        var removing = false
        var moved = false
    }

    /// Positions in ruler coordinates and the scale from points.
    private struct Geometry {
        let pageMin: CGFloat, pageMax: CGFloat
        let textMin: CGFloat, textMax: CGFloat
        let k: CGFloat
        let rtl: Bool
        let textWidth: CGFloat       // points
        /// False in a table cell whose position isn't known (not laid out yet): the indent and tab
        /// markers are relative to the cell, so they are neither drawn nor draggable then.
        var showsIndents = true

        func x(fromStart v: CGFloat) -> CGFloat { rtl ? textMax - v * k : textMin + v * k }
        func x(fromEnd v: CGFloat) -> CGFloat { rtl ? textMin + v * k : textMax - v * k }
        func start(at x: CGFloat) -> CGFloat { (rtl ? textMax - x : x - textMin) / k }
        func end(at x: CGFloat) -> CGFloat { (rtl ? x - textMin : textMax - x) / k }
    }

    static let height: CGFloat = 22

    init(controller: DocumentWindowController) {
        self.controller = controller
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: Self.height))
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.ruler)
        setAccessibilityLabel(L("Ruler"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }

    func update(state: FormattingState, pageIndex: Int) {
        self.state = state
        self.pageIndex = pageIndex
        if drag == nil { needsDisplay = true }
    }

    // MARK: Geometry

    private var inches: Bool { KtavSettings.shared.units == .inches }
    private var unitPoints: CGFloat { inches ? 72 : 72 / 2.54 }
    /// Minor tick: 1/8 in or 0.25 cm.
    private var minorStep: CGFloat { inches ? 0.125 : 0.25 }

    private func geometry() -> Geometry? {
        guard let engine = controller?.engine, window != nil, engine.canvas.window != nil else { return nil }
        let i = max(0, min(pageIndex, engine.pageCount - 1))
        var textPoints = engine.textRect(forPage: i)
        let page = convert(engine.pageRect(i), from: engine.canvas)
        var text = convert(textPoints, from: engine.canvas)
        var showsIndents = true
        if state.inTable {
            // In a table cell the paragraph's indents and tabs are relative to the cell's content:
            // the ruler measures from the cell (as Word's does), not from the page margins.
            if let cell = tableCellContentRect() {
                text = cell.ruler
                textPoints = cell.points
            } else {
                showsIndents = false
            }
        }
        guard textPoints.width > 1, text.width > 1 else { return nil }
        var g = Geometry(pageMin: page.minX, pageMax: page.maxX, textMin: text.minX, textMax: text.maxX,
                         k: text.width / textPoints.width, rtl: state.resolvedDirection == .rightToLeft,
                         textWidth: textPoints.width)
        g.showsIndents = showsIndents
        return g
    }

    /// The content rect of the innermost text block (the table cell) holding the insertion point
    /// of the text view the ruler shows: in ruler coordinates and in points (text container
    /// coordinates). Nil when that part of the text isn't laid out.
    private func tableCellContentRect() -> (ruler: NSRect, points: NSRect)? {
        guard let tv = controller?.formattingTextView, let storage = tv.textStorage,
              let lm = tv.layoutManager, storage.length > 0 else { return nil }
        let location = max(0, min(tv.selectedRange().location, storage.length - 1))
        // The cell, not a paragraph border box after it (`[cell, box]`).
        guard let ps = storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle,
              let block = ps.textBlocks.last(where: { $0 is NSTextTableBlock }) else { return nil }
        let glyph = lm.glyphIndexForCharacter(at: location)
        // Drawing must not trigger layout: an unlaid-out cell has no position yet.
        guard glyph < lm.numberOfGlyphs,
              let container = lm.textContainer(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true),
              let view = container.textView else { return nil }
        // The layout rect is the area the block's glyphs are laid out in (inside padding and borders).
        let points = lm.layoutRect(for: block, at: glyph, effectiveRange: nil)
        guard points.width > 1, points.minX.isFinite, points.width.isFinite else { return nil }
        let origin = view.textContainerOrigin
        let ruler = convert(points.offsetBy(dx: origin.x, dy: origin.y), from: view)
        guard ruler.width > 1 else { return nil }
        return (ruler, points)
    }

    private var barRect: NSRect { NSRect(x: 0, y: 3, width: bounds.width, height: bounds.height - 6) }

    private var values: (start: CGFloat, end: CGFloat, first: CGFloat, tabs: [NSTextTab]) {
        if let d = drag { return (d.start, d.end, d.first, d.tabs) }
        return (state.startIndent, state.endIndent, state.firstLineIndent, state.tabStops)
    }

    private func snap(_ v: CGFloat) -> CGFloat {
        if NSEvent.modifierFlags.contains(.option) { return v }
        let step = minorStep * unitPoints
        return (v / step).rounded() * step
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        PagedTextEngine.canvasColor.setFill()
        bounds.fill()
        guard let g = geometry() else { return }
        let bar = NSRect(x: g.pageMin, y: barRect.minY, width: g.pageMax - g.pageMin, height: barRect.height)
        WordTheme.rulerMargin.setFill()
        bar.fill()
        WordTheme.rulerText.setFill()
        NSRect(x: g.textMin, y: bar.minY, width: g.textMax - g.textMin, height: bar.height).fill()
        WordTheme.rulerBorder.setStroke()
        let border = NSBezierPath(rect: bar.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        drawTicks(g, bar: bar)
        guard g.showsIndents else { return }
        let v = values
        drawDefaultTabs(g, bar: bar, start: v.start, end: v.end, tabs: v.tabs)
        for (i, t) in v.tabs.enumerated() {
            if let d = drag, d.removing, case .tab(let j) = d.marker, j == i { continue }
            let loc = (drag.flatMap { d -> CGFloat? in if case .tab(let j) = d.marker, j == i { return d.tabLocation }; return nil }) ?? t.location
            drawTab(at: g.x(fromStart: loc), kind: Self.tabKind(t, rtl: g.rtl), rtl: g.rtl, bar: bar)
        }
        if let d = drag, d.marker == .newTab, !d.removing {
            drawTab(at: g.x(fromStart: d.tabLocation), kind: 0, rtl: g.rtl, bar: bar)
        }
        drawMarkers(g, bar: bar, start: v.start, end: v.end, first: v.first)
    }

    private func drawTicks(_ g: Geometry, bar: NSRect) {
        let ink = WordTheme.resolved(WordTheme.rulerInk)
        let perUnit = Int((1 / minorStep).rounded())
        let stepPx = minorStep * unitPoints * g.k
        guard stepPx > 0.5 else { return }
        let origin = g.rtl ? g.textMax : g.textMin
        let dir: CGFloat = g.rtl ? -1 : 1
        let maxN = Int(ceil(max(abs(bar.maxX - origin), abs(origin - bar.minX)) / stepPx))
        let unitPx = stepPx * CGFloat(perUnit)
        let labelEvery = unitPx < 16 ? 2 : 1
        let font = NSFont.systemFont(ofSize: 9)
        ink.setFill()
        for n in -maxN...maxN where n != 0 {
            let x = origin + dir * CGFloat(n) * stepPx
            guard x > bar.minX + 2, x < bar.maxX - 2 else { continue }
            if n % perUnit == 0 {
                let number = abs(n) / perUnit
                guard number % labelEvery == 0 else { continue }
                let s = NSAttributedString(string: "\(number)", attributes: [.font: font, .foregroundColor: ink])
                let size = s.size()
                s.draw(at: NSPoint(x: x - size.width / 2, y: bar.midY - size.height / 2))
            } else if n % (perUnit / 2) == 0 {
                NSRect(x: x - 0.5, y: bar.midY - 3, width: 1, height: 6).fill()
            } else if stepPx >= 3.5 {
                NSRect(x: x - 0.5, y: bar.midY - 1, width: 1, height: 2).fill()
            }
        }
    }

    /// Word's faint default tab stops after the last explicit tab.
    private func drawDefaultTabs(_ g: Geometry, bar: NSRect, start: CGFloat, end: CGFloat, tabs: [NSTextTab]) {
        let interval: CGFloat = 36
        var pos = (max(start, tabs.map(\.location).max() ?? 0) / interval).rounded(.down) * interval + interval
        let limit = g.textWidth - end
        WordTheme.resolved(WordTheme.rulerInk).withAlphaComponent(0.45).setFill()
        var count = 0
        while pos < limit && count < 200 {
            let x = g.x(fromStart: pos)
            NSRect(x: x - 0.5, y: bar.maxY - 2.5, width: 1, height: 2).fill()
            pos += interval
            count += 1
        }
    }

    /// 0 start (L), 1 center, 2 end, 3 decimal.
    private static func tabKind(_ t: NSTextTab, rtl: Bool) -> Int {
        if t.options[.columnTerminators] != nil { return 3 }
        switch t.alignment {
        case .center: return 1
        case .right: return rtl ? 0 : 2
        case .left: return rtl ? 2 : 0
        default: return 0
        }
    }

    private func drawTab(at x: CGFloat, kind: Int, rtl: Bool, bar: NSRect) {
        let ink = WordTheme.resolved(WordTheme.rulerInk)
        let p = NSBezierPath()
        p.lineWidth = 1.5
        let top = bar.maxY - 8, bottom = bar.maxY - 2.5
        p.move(to: NSPoint(x: x, y: top))
        p.line(to: NSPoint(x: x, y: bottom))
        // "Start" points toward the text: right in LTR paragraphs, left in RTL ones.
        let towardText: CGFloat = rtl ? -1 : 1
        switch kind {
        case 0:
            p.line(to: NSPoint(x: x + 5 * towardText, y: bottom))
        case 2:
            p.line(to: NSPoint(x: x - 5 * towardText, y: bottom))
        default:
            p.move(to: NSPoint(x: x - 4, y: bottom))
            p.line(to: NSPoint(x: x + 4, y: bottom))
        }
        ink.setStroke()
        p.stroke()
        if kind == 3 {
            ink.setFill()
            NSBezierPath(ovalIn: NSRect(x: x + 1.5, y: top + 1, width: 2, height: 2)).fill()
        }
    }

    private func drawMarkers(_ g: Geometry, bar: NSRect, start: CGFloat, end: CGFloat, first: CGFloat) {
        let fill = WordTheme.resolved(WordTheme.rulerMarkerFill)
        let stroke = WordTheme.resolved(WordTheme.rulerMarkerStroke)
        func shape(_ points: [NSPoint]) {
            let p = NSBezierPath()
            p.move(to: points[0])
            for pt in points.dropFirst() { p.line(to: pt) }
            p.close()
            fill.setFill()
            p.fill()
            p.lineWidth = 1
            stroke.setStroke()
            p.stroke()
        }
        let top = bar.minY, bottom = bar.maxY
        // First-line indent: pointing down from the top.
        let fx = (g.x(fromStart: start + first)).rounded() + 0.5
        shape([NSPoint(x: fx - 4.5, y: top - 1.5), NSPoint(x: fx + 4.5, y: top - 1.5), NSPoint(x: fx + 4.5, y: top + 2),
               NSPoint(x: fx, y: top + 6.5), NSPoint(x: fx - 4.5, y: top + 2)])
        // Hanging indent (pointing up) over the start-indent box.
        let hx = g.x(fromStart: start).rounded() + 0.5
        shape([NSPoint(x: hx, y: bottom - 8.5), NSPoint(x: hx + 4.5, y: bottom - 4.5), NSPoint(x: hx + 4.5, y: bottom - 2.5),
               NSPoint(x: hx - 4.5, y: bottom - 2.5), NSPoint(x: hx - 4.5, y: bottom - 4.5)])
        shape([NSPoint(x: hx - 4.5, y: bottom - 2.5), NSPoint(x: hx + 4.5, y: bottom - 2.5), NSPoint(x: hx + 4.5, y: bottom + 1.5),
               NSPoint(x: hx - 4.5, y: bottom + 1.5)])
        // End indent: pointing up.
        let ex = g.x(fromEnd: end).rounded() + 0.5
        shape([NSPoint(x: ex, y: bottom - 8.5), NSPoint(x: ex + 4.5, y: bottom - 4.5), NSPoint(x: ex + 4.5, y: bottom + 1.5),
               NSPoint(x: ex - 4.5, y: bottom + 1.5), NSPoint(x: ex - 4.5, y: bottom - 4.5)])
    }

    // MARK: Hit testing

    /// List items keep their first line at the start indent (the marker hangs before it by the
    /// list level's distance): their first-line marker only shows where the marker sits.
    private var isListItem: Bool { state.listKind != nil }

    private func marker(at p: NSPoint, _ g: Geometry) -> Marker? {
        guard g.showsIndents else { return nil }
        let v = values
        let bar = barRect
        let fx = g.x(fromStart: v.start + v.first), hx = g.x(fromStart: v.start), ex = g.x(fromEnd: v.end)
        if !isListItem && abs(p.x - fx) <= 5.5 && p.y <= bar.minY + 7 { return .firstLine }
        if abs(p.x - hx) <= 5.5 && p.y >= bar.maxY - 2.5 { return .startBox }
        if abs(p.x - hx) <= 5.5 && p.y >= bar.maxY - 9 { return .hanging }
        if abs(p.x - ex) <= 5.5 && p.y >= bar.maxY - 9 { return .end }
        for (i, t) in v.tabs.enumerated() where abs(p.x - g.x(fromStart: t.location)) <= 4.5 && p.y >= bar.midY - 3 {
            return .tab(i)
        }
        return nil
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard let g = geometry(), g.showsIndents, controller?.engine.activeTextView?.isEditable == true else { return }
        let p = convert(event.locationInWindow, from: nil)
        let v = values
        if let m = marker(at: p, g) {
            var location: CGFloat = 0
            if case .tab(let i) = m { location = v.tabs[i].location }
            drag = Drag(marker: m, originalStart: v.start, originalFirst: v.first, start: v.start, end: v.end,
                        first: v.first, tabs: v.tabs, tabLocation: location)
        } else if p.x > min(g.textMin, g.textMax) && p.x < max(g.textMin, g.textMax) && barRect.contains(p) {
            // A click in the ruler sets a start tab there (drag to adjust, off the ruler to cancel).
            let location = max(0, min(g.textWidth, snap(g.start(at: p.x))))
            drag = Drag(marker: .newTab, originalStart: v.start, originalFirst: v.first, start: v.start, end: v.end,
                        first: v.first, tabs: v.tabs, tabLocation: location, moved: true)
        } else {
            return
        }
        showGuide(g)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard var d = drag, let g = geometry() else { return }
        let p = convert(event.locationInWindow, from: nil)
        let minText: CGFloat = 36   // keep at least half an inch of text width
        switch d.marker {
        case .firstLine:
            let absolute = max(0, min(g.textWidth - d.end - 18, snap(g.start(at: p.x))))
            d.first = absolute - d.start
        case .hanging where !isListItem:
            let firstAbsolute = d.originalStart + d.originalFirst
            let s = max(0, min(g.textWidth - d.end - minText, snap(g.start(at: p.x))))
            d.start = s
            d.first = firstAbsolute - s
        case .hanging, .startBox:
            let s = max(max(0, -d.originalFirst), min(g.textWidth - d.end - minText, snap(g.start(at: p.x))))
            d.start = s
            d.first = d.originalFirst
        case .end:
            d.end = max(0, min(g.textWidth - d.start - minText, snap(g.end(at: p.x))))
        case .tab, .newTab:
            d.tabLocation = max(0, min(g.textWidth, snap(g.start(at: p.x))))
            d.removing = p.y < -14 || p.y > bounds.height + 14
        }
        d.moved = true
        drag = d
        showGuide(g)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let d = drag else { return }
        drag = nil
        hideGuide()
        needsDisplay = true
        guard d.moved, let controller, let tv = controller.engine.activeTextView else { return }
        controller.focusEditor()
        func sorted(_ tabs: [NSTextTab]) -> [NSTextTab] { tabs.sorted { $0.location < $1.location } }
        switch d.marker {
        case .firstLine:
            tv.applyIndents(start: nil, end: nil, firstLine: d.first)
        case .hanging:
            tv.applyIndents(start: d.start, end: nil, firstLine: isListItem ? nil : d.first)
        case .startBox:
            tv.applyIndents(start: d.start, end: nil, firstLine: nil)
        case .end:
            tv.applyIndents(start: nil, end: d.end, firstLine: nil)
        case .tab(let i):
            var tabs = d.tabs
            guard tabs.indices.contains(i) else { return }
            if d.removing {
                tabs.remove(at: i)
            } else {
                let t = tabs[i]
                tabs[i] = NSTextTab(textAlignment: t.alignment, location: d.tabLocation, options: t.options)
            }
            tv.applyTabStops(sorted(tabs))
        case .newTab:
            guard !d.removing else { return }
            let tabs = d.tabs.filter { abs($0.location - d.tabLocation) > 0.5 }
                + [NSTextTab(textAlignment: .natural, location: d.tabLocation, options: [:])]
            tv.applyTabStops(sorted(tabs))
        }
        controller.refreshFormatting()
    }

    // MARK: Guide line

    /// A dotted vertical line over the document while a marker is dragged.
    private func showGuide(_ g: Geometry) {
        guard let d = drag, let content = window?.contentView, let scrollView = controller?.scrollView else { return }
        let x: CGFloat
        switch d.marker {
        case .firstLine: x = g.x(fromStart: d.start + d.first)
        case .hanging, .startBox: x = g.x(fromStart: d.start)
        case .end: x = g.x(fromEnd: d.end)
        case .tab, .newTab: x = g.x(fromStart: d.tabLocation)
        }
        let guideView = guide ?? RulerGuideView()
        if guideView.superview !== content { content.addSubview(guideView) }
        guide = guideView
        let px = content.convert(NSPoint(x: x, y: 0), from: self).x
        let area = content.convert(scrollView.bounds, from: scrollView)
        guideView.isHidden = d.removing
        guideView.frame = NSRect(x: px.rounded() - 0.5, y: area.minY, width: 1, height: area.height)
    }

    private func hideGuide() {
        guide?.removeFromSuperview()
        guide = nil
    }

    // MARK: Tooltips

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        removeAllToolTips()
        addToolTip(bounds, owner: self, userData: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let g = geometry(), let m = marker(at: point, g) else { return "" }
        switch m {
        case .firstLine: return L("First Line Indent")
        case .hanging: return L("Hanging Indent")
        case .startBox: return L("Start Indent")
        case .end: return L("End Indent")
        case .tab, .newTab: return L("Tab Stop")
        }
    }
}

/// The dotted guide shown over the document while dragging a ruler marker.
final class RulerGuideView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: bounds.midX, y: bounds.minY))
        p.line(to: NSPoint(x: bounds.midX, y: bounds.maxY))
        p.setLineDash([2, 2], count: 2, phase: 0)
        p.lineWidth = 1
        NSColor(white: 0.35, alpha: 0.9).setStroke()
        p.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
