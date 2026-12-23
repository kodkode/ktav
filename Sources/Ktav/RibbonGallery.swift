import AppKit
import KtavCore

/// Home ▸ Styles: a one-row gallery of the document's styles. Each tile previews the style
/// ("AaBbCcDd", in the Hebrew interface "אבגדהו") in its font, size (scaled to fit), colour, bold
/// and italic, with the localised style name underneath. Up/down page through the styles, ▾ opens
/// a menu of all of them.
final class StyleGalleryView: NSView {
    /// Called with a style id when a tile or menu item is chosen.
    var onApply: ((String) -> Void)?
    /// Called to open the menu listing every gallery style.
    var onMore: ((NSView) -> Void)?
    var isEnabled = true { didSet { if oldValue != isEnabled { needsDisplay = true } } }

    private struct Tile {
        let style: DocStyle
        let font: NSFont
        let name: String
        let color: NSColor?
    }

    private var tiles: [Tile] = []
    private var styles: [DocStyle] = []
    private(set) var currentId: String?
    private var first = 0
    private var hover: Hit? { didSet { if oldValue != hover { needsDisplay = true } } }
    private var pressed: Hit? { didSet { if oldValue != pressed { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    private enum Hit: Equatable { case tile(Int), up, down, more }

    static let tileWidth: CGFloat = 68
    static let scrollWidth: CGFloat = 17
    private static let previewText = isHebrewUI ? "אבגדהו" : "AaBbCcDd"

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Styles"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 62) }

    var minWidth: CGFloat { 2 * Self.tileWidth + Self.scrollWidth + 3 }
    var maxWidth: CGFloat { CGFloat(max(2, min(9, tiles.count))) * Self.tileWidth + Self.scrollWidth + 3 }

    private var visibleCount: Int { max(1, Int((bounds.width - Self.scrollWidth - 3) / Self.tileWidth)) }

    /// Updates the styles (rebuilt only when they changed) and the highlighted current style.
    func update(styles newStyles: [DocStyle], current: String?) {
        if newStyles != styles {
            styles = newStyles
            tiles = WordStyles.gallery(newStyles).map(Self.makeTile)
            first = min(first, max(0, tiles.count - 1))
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
        // A paragraph without a paragraph style has the document's default style, which isn't
        // "Normal" in files from a localized Word (Hebrew Word: "a").
        let id = current.map { WordStyles.legacyIds[$0] ?? $0 } ?? (styles.normal?.id ?? "Normal")
        if id != currentId {
            currentId = id
            needsDisplay = true
        }
    }

    var galleryStyles: [DocStyle] { tiles.map(\.style) }

    private static func makeTile(_ style: DocStyle) -> Tile {
        let size = CGFloat(style.run.fontSize ?? 11)
        var font = TextDefaults.resolvedFont(family: style.run.fontFamily ?? KtavSettings.shared.defaultFontFamily, size: size)
        let fm = NSFontManager.shared
        if style.run.bold { font = fm.convert(font, toHaveTrait: .boldFontMask) }
        if style.run.italic { font = fm.convert(font, toHaveTrait: .italicFontMask) }
        return Tile(style: style, font: font, name: L(style.displayName), color: style.run.colorHex.flatMap { NSColor(hex: $0) })
    }

    /// The menu font for a style (its face, capped in size) and its colour.
    static func menuAttributes(for style: DocStyle) -> [NSAttributedString.Key: Any] {
        let tile = makeTile(style)
        let font = NSFontManager.shared.convert(tile.font, toSize: min(16, max(11, tile.font.pointSize)))
        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if let c = tile.color { attrs[.foregroundColor] = c }
        if style.run.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return attrs
    }

    // MARK: Geometry (LTR, mirrored for drawing and hit testing)

    private func tileRect(_ slot: Int) -> NSRect {
        mirrored(NSRect(x: 1 + CGFloat(slot) * Self.tileWidth, y: 1, width: Self.tileWidth, height: bounds.height - 2))
    }

    private var scrollRects: (up: NSRect, down: NSRect, more: NSRect) {
        let x = bounds.width - Self.scrollWidth - 1
        let h = (bounds.height - 2) / 3
        return (mirrored(NSRect(x: x, y: 1, width: Self.scrollWidth, height: h)),
                mirrored(NSRect(x: x, y: 1 + h, width: Self.scrollWidth, height: h)),
                mirrored(NSRect(x: x, y: 1 + 2 * h, width: Self.scrollWidth, height: bounds.height - 2 - 2 * h)))
    }

    private func hit(_ p: NSPoint) -> Hit? {
        let s = scrollRects
        if s.up.contains(p) { return .up }
        if s.down.contains(p) { return .down }
        if s.more.contains(p) { return .more }
        for slot in 0..<visibleCount where first + slot < tiles.count {
            if tileRect(slot).contains(p) { return .tile(first + slot) }
        }
        return nil
    }

    private var canPageUp: Bool { first > 0 }
    private var canPageDown: Bool { first + visibleCount < tiles.count }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 0.5, dy: 0.5)
        WordTheme.galleryBackground.setFill()
        box.fill()
        let dark = WordTheme.drawingDark
        let alpha: CGFloat = isEnabled ? 1 : 0.4
        let nameAttrs: [NSAttributedString.Key: Any] = [
            .font: WordTheme.font(10.5), .foregroundColor: WordTheme.resolved(WordTheme.controlText).withAlphaComponent(alpha),
        ]
        for slot in 0..<visibleCount {
            let index = first + slot
            guard index < tiles.count else { break }
            let tile = tiles[index]
            let r = tileRect(slot).insetBy(dx: 1, dy: 1)
            let isCurrent = tile.style.id == currentId
            if isCurrent || hover == .tile(index) || pressed == .tile(index) {
                let path = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
                (pressed == .tile(index) ? WordTheme.pressed : (isCurrent ? WordTheme.checkedFill : WordTheme.hover)).setFill()
                path.fill()
                (isCurrent ? WordTheme.checkedBorder : WordTheme.hover).setStroke()
                path.lineWidth = 1
                path.stroke()
            }
            // Preview, scaled to fit the tile.
            var color = tile.color ?? (dark ? WordTheme.rgb(0xF3F2F1) : .black)
            if dark, let c = tile.color?.usingColorSpace(.sRGB),
               0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent < 0.45 {
                color = c.blended(withFraction: 0.55, of: .white) ?? c
            }
            var font = NSFontManager.shared.convert(tile.font, toSize: min(tile.font.pointSize, 20))
            var preview = NSAttributedString(string: Self.previewText, attributes: [.font: font, .foregroundColor: color.withAlphaComponent(alpha)])
            var size = preview.size()
            let maxW = r.width - 6, maxH: CGFloat = 30
            if size.width > maxW || size.height > maxH {
                let k = min(maxW / max(1, size.width), maxH / max(1, size.height))
                font = NSFontManager.shared.convert(font, toSize: max(6, (font.pointSize * k * 10).rounded(.down) / 10))
                var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color.withAlphaComponent(alpha)]
                if tile.style.run.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                preview = NSAttributedString(string: Self.previewText, attributes: attrs)
                size = preview.size()
            }
            preview.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.minY + 4 + (maxH - size.height) / 2))
            // Name
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byTruncatingTail
            var attrs = nameAttrs
            attrs[.paragraphStyle] = para
            let name = NSAttributedString(string: tile.name, attributes: attrs)
            name.draw(in: NSRect(x: r.minX + 2, y: r.maxY - 17, width: r.width - 4, height: 15))
        }

        // Scroll column: up, down, more.
        let s = scrollRects
        WordTheme.galleryBorder.setFill()
        mirrored(NSRect(x: bounds.width - Self.scrollWidth - 1.5, y: 1, width: 1, height: bounds.height - 2)).fill()
        for (hitKind, rect, enabled) in [(Hit.up, s.up, canPageUp), (.down, s.down, canPageDown), (.more, s.more, true)] {
            let on = isEnabled && enabled
            if on && (hover == hitKind || pressed == hitKind) {
                (pressed == hitKind ? WordTheme.pressed : WordTheme.hover).setFill()
                rect.insetBy(dx: 1, dy: 1).fill()
            }
            let ink = WordTheme.resolved(WordTheme.controlText).withAlphaComponent(on ? 1 : 0.3)
            let c = NSPoint(x: rect.midX, y: rect.midY)
            let p = NSBezierPath()
            switch hitKind {
            case .up:
                p.move(to: NSPoint(x: c.x - 3.5, y: c.y + 2))
                p.line(to: NSPoint(x: c.x + 3.5, y: c.y + 2))
                p.line(to: NSPoint(x: c.x, y: c.y - 2))
            case .down:
                p.move(to: NSPoint(x: c.x - 3.5, y: c.y - 2))
                p.line(to: NSPoint(x: c.x + 3.5, y: c.y - 2))
                p.line(to: NSPoint(x: c.x, y: c.y + 2))
            default:
                ink.setFill()
                NSRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 1).fill()
                p.move(to: NSPoint(x: c.x - 3.5, y: c.y - 0.5))
                p.line(to: NSPoint(x: c.x + 3.5, y: c.y - 0.5))
                p.line(to: NSPoint(x: c.x, y: c.y + 3.5))
            }
            p.close()
            ink.setFill()
            p.fill()
            if hitKind != .more {
                WordTheme.galleryBorder.setFill()
                NSRect(x: rect.minX, y: rect.maxY - 0.5, width: rect.width, height: 1).fill()
            }
        }
        WordTheme.galleryBorder.setStroke()
        let border = NSBezierPath(rect: box)
        border.lineWidth = 1
        border.stroke()
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) {
        guard isEnabled else { return }
        hover = hit(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        RibbonToolTip.shared.hide(for: self)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let h = hit(convert(event.locationInWindow, from: nil)) else { return }
        switch h {
        case .up:
            if canPageUp { first = max(0, first - visibleCount); needsDisplay = true }
        case .down:
            if canPageDown { first = min(max(0, tiles.count - 1), first + visibleCount); needsDisplay = true }
        case .more:
            pressed = .more
            displayIfNeeded()
            onMore?(self)
            pressed = nil
        case .tile:
            pressed = h
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let p = pressed, case let .tile(i) = p else { return }
        pressed = nil
        if hit(convert(event.locationInWindow, from: nil)) == p, i < tiles.count {
            onApply?(tiles[i].style.id)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // Keep the page aligned to whole rows when the gallery widens.
        let count = visibleCount
        if first > 0, count > 0 { first = min(first, max(0, tiles.count - count)) }
    }
}
