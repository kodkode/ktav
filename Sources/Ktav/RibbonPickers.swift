import AppKit
import KtavCore

// MARK: - Generic dropdown panel

/// Content of a ribbon dropdown popover: headers, tile grids, custom views and menu-like command
/// rows stacked vertically (manual layout; the panel sizes itself).
final class PickerPanel: NSView {
    enum Row {
        case header(String)
        case view(NSView)
        case command(String, RibbonIcon?, checked: Bool, () -> Void)
        case separator
    }

    private var minWidth: CGFloat

    init(rows: [Row], minWidth: CGFloat = 180) {
        self.minWidth = minWidth
        super.init(frame: .zero)
        var views: [NSView] = []
        for row in rows {
            switch row {
            case let .header(title): views.append(PickerHeaderView(title: title))
            case let .view(v): views.append(v)
            case let .command(title, icon, checked, action): views.append(PickerCommandRow(title: title, icon: icon, checked: checked, action: action))
            case .separator: views.append(PickerSeparatorView())
            }
        }
        var width = minWidth
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = true
            width = max(width, v.frame.width, (v as? PickerCommandRow)?.preferredWidth ?? 0)
        }
        var y: CGFloat = 4
        for v in views {
            let h = v.frame.height
            if v is PickerHeaderView || v is PickerCommandRow || v is PickerSeparatorView {
                v.frame = NSRect(x: 0, y: y, width: width, height: h)
            } else {
                // Grids and custom views are centred.
                v.frame = NSRect(x: ((width - v.frame.width) / 2).rounded(), y: y, width: v.frame.width, height: h)
            }
            addSubview(v)
            y += h
        }
        setFrameSize(NSSize(width: width, height: y + 4))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
}

private final class PickerHeaderView: NSView {
    let title: String
    init(title: String) {
        self.title = title
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        WordTheme.popoverHeader.setFill()
        bounds.insetBy(dx: 0, dy: 1).fill()
        let s = NSAttributedString(string: title, attributes: [.font: WordTheme.font(11.5, .semibold), .foregroundColor: WordTheme.controlText])
        let w = s.size().width
        let r = mirrored(NSRect(x: 8, y: 0, width: w, height: bounds.height))
        s.draw(at: NSPoint(x: r.minX, y: (bounds.height - s.size().height) / 2))
    }
}

private final class PickerSeparatorView: NSView {
    init() { super.init(frame: NSRect(x: 0, y: 0, width: 10, height: 9)) }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        WordTheme.groupSeparator.setFill()
        NSRect(x: 4, y: 4, width: bounds.width - 8, height: 1).fill()
    }
}

/// A menu-like row in a dropdown panel ("More Colors…", "Insert Table…").
final class PickerCommandRow: NSView {
    private let title: String
    private let icon: RibbonIcon?
    private let checked: Bool
    private let action: () -> Void
    private var hovering = false { didSet { if oldValue != hovering { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    init(title: String, icon: RibbonIcon?, checked: Bool, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.checked = checked
        self.action = action
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: 26))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    var preferredWidth: CGFloat {
        ceil((title as NSString).size(withAttributes: [.font: WordTheme.font(12.5)]).width) + 44
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        RibbonPopover.close()
        action()
    }

    override func accessibilityPerformPress() -> Bool {
        RibbonPopover.close()
        action()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering {
            WordTheme.hover.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 1), xRadius: 3, yRadius: 3).fill()
        }
        let colors = IconColors.ribbon()
        if let icon {
            icon.draw(in: mirrored(NSRect(x: 8, y: (bounds.height - 16) / 2, width: 16, height: 16)), colors: colors, rtl: isRTLLayout)
        } else if checked {
            RibbonIcon.drawText("✓", font: WordTheme.font(12, .semibold), color: colors.primary,
                                in: mirrored(NSRect(x: 8, y: 0, width: 16, height: bounds.height)))
        }
        let s = NSAttributedString(string: title, attributes: [.font: WordTheme.font(12.5), .foregroundColor: WordTheme.controlText])
        let size = s.size()
        let r = mirrored(NSRect(x: 32, y: 0, width: size.width, height: bounds.height))
        s.draw(at: NSPoint(x: r.minX, y: (bounds.height - size.height) / 2))
    }
}

// MARK: - Tile grid

/// A grid of clickable tiles (colours, bullets, numbering formats, symbols). Tile 0 is at the
/// top leading corner (mirrored in the right-to-left interface).
final class TileGridView: NSView, NSViewToolTipOwner {
    struct Tile {
        var toolTip: String?
        var selected = false
        /// Draws the tile into its rect (flipped); `hovered` lets the tile draw its own hover.
        var draw: (NSRect, Bool) -> Void
        var action: () -> Void
    }

    private let tiles: [Tile]
    private let columns: Int
    private let tileSize: NSSize
    private let hSpacing: CGFloat
    private let vSpacing: CGFloat
    private let inset: CGFloat
    private var hovered: Int? { didSet { if oldValue != hovered { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    init(tiles: [Tile], columns: Int, tileSize: NSSize, hSpacing: CGFloat = 4, vSpacing: CGFloat = 4, inset: CGFloat = 6) {
        self.tiles = tiles
        self.columns = max(1, columns)
        self.tileSize = tileSize
        self.hSpacing = hSpacing
        self.vSpacing = vSpacing
        self.inset = inset
        let rows = (tiles.count + self.columns - 1) / self.columns
        let w = CGFloat(self.columns) * tileSize.width + CGFloat(self.columns - 1) * hSpacing + 2 * inset
        let h = CGFloat(rows) * tileSize.height + CGFloat(max(0, rows - 1)) * vSpacing + 2 * inset
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: h))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func rect(_ i: Int) -> NSRect {
        let col = i % columns, row = i / columns
        let r = NSRect(x: inset + CGFloat(col) * (tileSize.width + hSpacing), y: inset + CGFloat(row) * (tileSize.height + vSpacing),
                       width: tileSize.width, height: tileSize.height)
        return mirrored(r)
    }

    private func index(at p: NSPoint) -> Int? {
        tiles.indices.first { rect($0).insetBy(dx: -hSpacing / 2, dy: -vSpacing / 2).contains(p) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        removeAllToolTips()
        for i in tiles.indices where tiles[i].toolTip != nil {
            addToolTip(rect(i), owner: self, userData: nil)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setFrameSize(frame.size)   // (re)install the tooltip rects with the final direction
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let i = index(at: point) else { return "" }
        return tiles[i].toolTip ?? ""
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) { hovered = index(at: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { hovered = index(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func mouseUp(with event: NSEvent) {
        guard let i = index(at: convert(event.locationInWindow, from: nil)) else { return }
        let action = tiles[i].action
        RibbonPopover.close()
        action()
    }

    override func draw(_ dirtyRect: NSRect) {
        for i in tiles.indices {
            let r = rect(i)
            guard r.intersects(dirtyRect.insetBy(dx: -4, dy: -4)) else { continue }
            tiles[i].draw(r, hovered == i)
        }
    }

    /// Standard tile background for image tiles (lists, symbols): white box, hover / selected.
    static func drawBox(_ r: NSRect, hovered: Bool, selected: Bool) {
        let path = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
        (selected ? WordTheme.checkedFill : (hovered ? WordTheme.hover : WordTheme.galleryBackground)).setFill()
        path.fill()
        (hovered || selected ? WordTheme.checkedBorder : WordTheme.galleryBorder).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    /// Colour swatch tile with Word's orange hover frame.
    static func drawSwatch(_ r: NSRect, color: NSColor, hovered: Bool, selected: Bool, joinedTop: Bool = false, joinedBottom: Bool = false) {
        color.setFill()
        r.fill()
        WordTheme.swatchBorder.setStroke()
        let edge = NSBezierPath()
        edge.lineWidth = 1
        let rr = r.insetBy(dx: 0.5, dy: 0.5)
        edge.move(to: NSPoint(x: rr.minX, y: rr.minY))
        edge.line(to: NSPoint(x: rr.minX, y: rr.maxY))
        edge.move(to: NSPoint(x: rr.maxX, y: rr.minY))
        edge.line(to: NSPoint(x: rr.maxX, y: rr.maxY))
        if !joinedTop { edge.move(to: NSPoint(x: rr.minX, y: rr.minY)); edge.line(to: NSPoint(x: rr.maxX, y: rr.minY)) }
        if !joinedBottom { edge.move(to: NSPoint(x: rr.minX, y: rr.maxY)); edge.line(to: NSPoint(x: rr.maxX, y: rr.maxY)) }
        edge.stroke()
        if hovered || selected {
            let outer = NSBezierPath(rect: r.insetBy(dx: -1, dy: -1))
            outer.lineWidth = 1.5
            (hovered ? WordTheme.swatchHover : WordTheme.wordBlue).setStroke()
            outer.stroke()
            let inner = NSBezierPath(rect: r.insetBy(dx: 1, dy: 1))
            inner.lineWidth = 1
            NSColor.white.setStroke()
            inner.stroke()
        }
    }
}

// MARK: - Colours

enum RibbonColors {
    struct Named {
        let hex: UInt32
        let name: String
        var color: NSColor { WordTheme.rgb(hex) }
    }

    /// Office theme colours (row 1 of the Theme Colors grid).
    static var themeBases: [Named] {
        [Named(hex: 0xFFFFFF, name: L("White, Background 1")), Named(hex: 0x000000, name: L("Black, Text 1")),
         Named(hex: 0xE7E6E6, name: L("Light Gray, Background 2")), Named(hex: 0x44546A, name: L("Blue-Gray, Text 2")),
         Named(hex: 0x4472C4, name: L("Blue, Accent 1")), Named(hex: 0xED7D31, name: L("Orange, Accent 2")),
         Named(hex: 0xA5A5A5, name: L("Gray, Accent 3")), Named(hex: 0xFFC000, name: L("Gold, Accent 4")),
         Named(hex: 0x5B9BD5, name: L("Blue, Accent 5")), Named(hex: 0x70AD47, name: L("Green, Accent 6"))]
    }

    static var standard: [Named] {
        [Named(hex: 0xC00000, name: L("Dark Red")), Named(hex: 0xFF0000, name: L("Red")), Named(hex: 0xFFC000, name: L("Orange")),
         Named(hex: 0xFFFF00, name: L("Yellow")), Named(hex: 0x92D050, name: L("Light Green")), Named(hex: 0x00B050, name: L("Green")),
         Named(hex: 0x00B0F0, name: L("Light Blue")), Named(hex: 0x0070C0, name: L("Blue")), Named(hex: 0x002060, name: L("Dark Blue")),
         Named(hex: 0x7030A0, name: L("Purple"))]
    }

    /// Word's 15 text highlight colours, in its 5 × 3 order.
    static var highlights: [Named] {
        [Named(hex: 0xFFFF00, name: L("Yellow")), Named(hex: 0x00FF00, name: L("Bright Green")), Named(hex: 0x00FFFF, name: L("Turquoise")),
         Named(hex: 0xFF00FF, name: L("Pink")), Named(hex: 0x0000FF, name: L("Blue")),
         Named(hex: 0xFF0000, name: L("Red")), Named(hex: 0x000080, name: L("Dark Blue")), Named(hex: 0x008080, name: L("Teal")),
         Named(hex: 0x008000, name: L("Green")), Named(hex: 0x800080, name: L("Violet")),
         Named(hex: 0x800000, name: L("Dark Red")), Named(hex: 0x808000, name: L("Dark Yellow")), Named(hex: 0x808080, name: L("Gray-50%")),
         Named(hex: 0xC0C0C0, name: L("Gray-25%")), Named(hex: 0x000000, name: L("Black"))]
    }

    /// Lighter/darker variants of a theme colour: (fraction, lighter?) for the 5 rows under it.
    static func variants(for index: Int) -> [(CGFloat, Bool)] {
        switch index {
        case 0: return [(0.05, false), (0.15, false), (0.25, false), (0.35, false), (0.5, false)]
        case 1: return [(0.5, true), (0.35, true), (0.25, true), (0.15, true), (0.05, true)]
        case 2: return [(0.1, false), (0.25, false), (0.5, false), (0.75, false), (0.9, false)]
        default: return [(0.8, true), (0.6, true), (0.4, true), (0.25, false), (0.5, false)]
        }
    }

    /// Office tint/shade in HSL: lighter raises the luminance toward white, darker scales it down.
    static func adjust(_ color: NSColor, by fraction: CGFloat, lighter: Bool) -> NSColor {
        guard let c = color.usingColorSpace(.sRGB) else { return color }
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
        let maxV = max(r, g, b), minV = min(r, g, b)
        var h: CGFloat = 0, s: CGFloat = 0
        var l = (maxV + minV) / 2
        let d = maxV - minV
        if d > 0.0001 {
            s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
            if maxV == r { h = (g - b) / d + (g < b ? 6 : 0) } else if maxV == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
            h /= 6
        }
        l = lighter ? l + (1 - l) * fraction : l * (1 - fraction)
        func hue(_ p: CGFloat, _ q: CGFloat, _ t0: CGFloat) -> CGFloat {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        if s < 0.0001 { return NSColor(srgbRed: l, green: l, blue: l, alpha: 1) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        return NSColor(srgbRed: hue(p, q, h + 1 / 3), green: hue(p, q, h), blue: hue(p, q, h - 1 / 3), alpha: 1)
    }

    static func sameColor(_ a: NSColor?, _ b: NSColor?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.hexString == b.hexString
    }

    /// Font Color dropdown: Automatic, Theme Colors, Standard Colors, More Colors….
    static func fontColorPanel(current: NSColor?, onPick: @escaping (NSColor?) -> Void, onMore: @escaping () -> Void) -> PickerPanel {
        let tile = NSSize(width: 14, height: 14)
        let bases = themeBases
        var baseTiles: [TileGridView.Tile] = []
        var variantTiles = Array(repeating: TileGridView.Tile(draw: { _, _ in }, action: {}), count: 50)
        for (i, base) in bases.enumerated() {
            let color = base.color
            baseTiles.append(TileGridView.Tile(toolTip: base.name, selected: sameColor(current, color),
                                               draw: { r, h in TileGridView.drawSwatch(r, color: color, hovered: h, selected: sameColor(current, color)) },
                                               action: { onPick(color) }))
            for (row, v) in variants(for: i).enumerated() {
                let c = adjust(color, by: v.0, lighter: v.1)
                let pct = Int((v.0 * 100).rounded())
                let name = base.name + L(", ") + String(format: v.1 ? L("Lighter %d%%") : L("Darker %d%%"), pct)
                let top = row > 0, bottom = row < 4
                variantTiles[row * 10 + i] = TileGridView.Tile(toolTip: name, selected: false,
                                                               draw: { r, h in TileGridView.drawSwatch(r, color: c, hovered: h, selected: false, joinedTop: top, joinedBottom: bottom) },
                                                               action: { onPick(c) })
            }
        }
        let standardTiles = standard.map { named -> TileGridView.Tile in
            let color = named.color
            return TileGridView.Tile(toolTip: named.name, selected: sameColor(current, color),
                                     draw: { r, h in TileGridView.drawSwatch(r, color: color, hovered: h, selected: sameColor(current, color)) },
                                     action: { onPick(color) })
        }
        let automatic = RibbonIcon.custom { r, _ in
            NSColor.black.setFill()
            r.insetBy(dx: 2, dy: 2).fill()
        }
        return PickerPanel(rows: [
            .command(L("Automatic"), automatic, checked: false, { onPick(nil) }),
            .header(L("Theme Colors")),
            .view(TileGridView(tiles: baseTiles, columns: 10, tileSize: tile, hSpacing: 4, vSpacing: 0, inset: 6)),
            .view(TileGridView(tiles: variantTiles, columns: 10, tileSize: tile, hSpacing: 4, vSpacing: 0, inset: 6)),
            .header(L("Standard Colors")),
            .view(TileGridView(tiles: standardTiles, columns: 10, tileSize: tile, hSpacing: 4, vSpacing: 0, inset: 6)),
            .separator,
            .command(L("More Colors…"), RibbonIcon.symbol("paintpalette", "◐", accent: true), checked: false, onMore),
        ], minWidth: 200)
    }

    /// Text Highlight Color dropdown: 15 colours and No Color.
    static func highlightPanel(current: NSColor?, onPick: @escaping (NSColor?) -> Void) -> PickerPanel {
        let tiles = highlights.map { named -> TileGridView.Tile in
            let color = named.color
            let selected = sameColor(current, color)
            return TileGridView.Tile(toolTip: named.name, selected: selected,
                                     draw: { r, h in TileGridView.drawSwatch(r, color: color, hovered: h, selected: selected) },
                                     action: { onPick(color) })
        }
        return PickerPanel(rows: [
            .view(TileGridView(tiles: tiles, columns: 5, tileSize: NSSize(width: 22, height: 18), hSpacing: 5, vSpacing: 5, inset: 8)),
            .separator,
            .command(L("No Color"), nil, checked: current == nil, { onPick(nil) }),
        ], minWidth: 160)
    }
}

/// Relays NSColorPanel changes to a closure (More Colors…).
final class ColorPanelRelay: NSObject {
    static let shared = ColorPanelRelay()
    private var handler: ((NSColor) -> Void)?
    private var observing = false

    func open(initial: NSColor?, handler: @escaping (NSColor) -> Void) {
        // Setting the panel's colour sends its action at once (to the first responder while it has
        // no target): the panel is ours first, and the handler only hears what is picked after it.
        self.handler = nil
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.isContinuous = false
        if let initial { panel.color = initial }
        self.handler = handler
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(self, selector: #selector(panelWillClose(_:)),
                                                   name: NSWindow.willCloseNotification, object: panel)
        }
        panel.orderFront(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        handler?(sender.color)
    }

    @objc private func panelWillClose(_ note: Notification) {
        // Give the colour panel back to the responder chain (Format ▸ Show Colors).
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.isContinuous = true
        handler = nil
    }
}

// MARK: - Table grid

/// Insert ▸ Table: a 10 × 8 grid; hovering highlights the table size, clicking inserts it.
final class TableGridPickerView: NSView {
    private let columns = 10, rows = 8
    private let cell: CGFloat = 17, gap: CGFloat = 3, top: CGFloat = 26, inset: CGFloat = 8
    private var hover: (rows: Int, columns: Int)? { didSet { needsDisplay = true } }
    private let onPick: (Int, Int) -> Void
    private var trackingArea: NSTrackingArea?

    init(onPick: @escaping (_ rows: Int, _ columns: Int) -> Void) {
        self.onPick = onPick
        let w = inset * 2 + CGFloat(columns) * cell + CGFloat(columns - 1) * gap
        let h = top + CGFloat(rows) * cell + CGFloat(rows - 1) * gap + inset
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: h))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Insert Table"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func cellRect(row: Int, column: Int) -> NSRect {
        mirrored(NSRect(x: inset + CGFloat(column) * (cell + gap), y: top + CGFloat(row) * (cell + gap), width: cell, height: cell))
    }

    private func cellAt(_ p: NSPoint) -> (rows: Int, columns: Int)? {
        for r in 0..<rows {
            for c in 0..<columns where cellRect(row: r, column: c).insetBy(dx: -gap / 2, dy: -gap / 2).contains(p) {
                return (r + 1, c + 1)
            }
        }
        return nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) { hover = cellAt(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover = nil }

    override func mouseUp(with event: NSEvent) {
        guard let h = cellAt(convert(event.locationInWindow, from: nil)) else { return }
        RibbonPopover.close()
        onPick(h.rows, h.columns)
    }

    override func draw(_ dirtyRect: NSRect) {
        let title: String
        if let h = hover {
            // Columns × rows, as Word labels it; isolated so the numbers keep their order in Hebrew.
            title = String(format: L("%@ Table"), "\u{2066}\(h.columns)×\(h.rows)\u{2069}")
        } else {
            title = L("Insert Table")
        }
        let s = NSAttributedString(string: title, attributes: [.font: WordTheme.font(12, .semibold), .foregroundColor: WordTheme.controlText])
        let w = s.size().width
        s.draw(at: NSPoint(x: mirrored(NSRect(x: inset, y: 0, width: w, height: 1)).minX, y: 5))
        for r in 0..<rows {
            for c in 0..<columns {
                let rect = cellRect(row: r, column: c).insetBy(dx: 0.5, dy: 0.5)
                let on = hover.map { r < $0.rows && c < $0.columns } ?? false
                (on ? WordTheme.rgb(0xFCE4C4) : WordTheme.galleryBackground).setFill()
                rect.fill()
                (on ? WordTheme.swatchHover : WordTheme.galleryBorder).setStroke()
                let p = NSBezierPath(rect: rect)
                p.lineWidth = 1
                p.stroke()
            }
        }
    }
}

// MARK: - Bullet and numbering libraries

enum ListPreviews {
    /// A bullet library tile: the bullet and three short text lines.
    static func drawBullet(_ bullet: String, in r: NSRect, rtl: Bool) {
        let ink = WordTheme.resolved(WordTheme.controlText)
        let font = NSFont.systemFont(ofSize: min(22, r.height * 0.42))
        let size = (bullet as NSString).size(withAttributes: [.font: font])
        let bx = rtl ? r.maxX - size.width - 8 : r.minX + 8
        (bullet as NSString).draw(at: NSPoint(x: bx, y: r.midY - size.height / 2), withAttributes: [.font: font, .foregroundColor: ink])
        let x0 = rtl ? r.minX + 6 : bx + size.width + 5
        let x1 = rtl ? bx - 5 : r.maxX - 6
        ink.withAlphaComponent(0.35).setFill()
        NSRect(x: x0, y: r.midY - 0.75, width: max(4, x1 - x0), height: 1.5).fill()
    }

    /// A numbering library tile: three items with their markers (Hebrew formats right-to-left).
    static func drawNumbering(_ style: ListLibrary.NumberingStyle, in r: NSRect) {
        let list = ListLibrary.numbered(id: 1, style: style)
        let rtl = style == .hebrewDot || style == .hebrewParen
        let ink = WordTheme.resolved(WordTheme.controlText)
        let font = NSFont.systemFont(ofSize: 11)
        let rowH = (r.height - 10) / 3
        for i in 0..<3 {
            let marker = ListNumbering.marker(list: list, level: 0, values: [i + 1])
            let y = r.minY + 5 + CGFloat(i) * rowH
            let ms = NSAttributedString(string: marker, attributes: [.font: font, .foregroundColor: ink])
            let size = ms.size()
            let mx = rtl ? r.maxX - 6 - size.width : r.minX + 6
            ms.draw(at: NSPoint(x: mx, y: y + (rowH - size.height) / 2))
            let x0 = rtl ? r.minX + 6 : r.minX + 30
            let x1 = rtl ? r.maxX - 30 : r.maxX - 6
            ink.withAlphaComponent(0.35).setFill()
            NSRect(x: x0, y: y + rowH / 2 - 0.75, width: max(4, x1 - x0), height: 1.5).fill()
        }
    }

    static func numberingName(_ style: ListLibrary.NumberingStyle) -> String {
        switch style {
        case .decimalDot: return "1. 2. 3."
        case .decimalParen: return "1) 2) 3)"
        case .upperRoman: return "I. II. III."
        case .upperLetter: return "A. B. C."
        case .lowerLetterParen: return "a) b) c)"
        case .lowerLetterDot: return "a. b. c."
        case .lowerRoman: return "i. ii. iii."
        case .hebrewDot: return "\u{2067}א. ב. ג.\u{2069}"
        case .hebrewParen: return "\u{2067}א) ב) ג)\u{2069}"
        case .legal: return "1. 1.1. 1.1.1."
        }
    }
}

// MARK: - Menu images

enum RibbonMenuImages {
    /// A page with its margins (Layout ▸ Margins gallery).
    static func margins(_ m: PageMargins) -> NSImage {
        NSImage(size: NSSize(width: 30, height: 38), flipped: true) { rect in
            let page = rect.insetBy(dx: 3, dy: 2)
            NSColor.white.setFill()
            page.fill()
            NSColor(white: 0.45, alpha: 1).setStroke()
            NSBezierPath(rect: page.insetBy(dx: 0.5, dy: 0.5)).stroke()
            let k = page.width / 612
            let inner = NSRect(x: page.minX + CGFloat(m.left) * k, y: page.minY + CGFloat(m.top) * k,
                               width: page.width - CGFloat(m.left + m.right) * k,
                               height: page.height - CGFloat(m.top + m.bottom) * k)
            let d = NSBezierPath(rect: inner)
            d.setLineDash([2, 1.5], count: 2, phase: 0)
            d.lineWidth = 1
            WordTheme.accentBlue.setStroke()
            d.stroke()
            return true
        }
    }

    static func page(landscape: Bool) -> NSImage {
        NSImage(size: NSSize(width: 30, height: 30), flipped: true) { rect in
            let page = landscape ? NSRect(x: 2, y: 7, width: 26, height: 17) : NSRect(x: 7, y: 2, width: 17, height: 26)
            NSColor.white.setFill()
            page.fill()
            NSColor(white: 0.45, alpha: 1).setStroke()
            NSBezierPath(rect: page.insetBy(dx: 0.5, dy: 0.5)).stroke()
            WordTheme.accentBlue.withAlphaComponent(0.6).setFill()
            for i in 0..<4 {
                NSRect(x: page.minX + 3, y: page.minY + 4 + CGFloat(i) * 3.5, width: page.width - 6, height: 1).fill()
            }
            return true
        }
    }

    /// A two-line menu title: name, then details in grey.
    static func twoLineTitle(_ title: String, _ detail: String) -> NSAttributedString {
        let s = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 13)])
        s.append(NSAttributedString(string: "\n" + detail, attributes: [
            .font: NSFont.menuFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        return s
    }
}
