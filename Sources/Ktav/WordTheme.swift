import AppKit
import KtavCore

/// Word's "Office Theme" setting for the window chrome.
enum OfficeTheme: String, CaseIterable {
    case colorful       // Word-blue title bar, tabs and status bar (Word 2016–2019 "Colorful")
    case lightGray      // light title bar with underlined tabs (Word 365's newer look)
}

/// Colours, fonts and metrics of the Word-style chrome. Colours are dynamic: they follow the
/// window's appearance (light / dark) and the Office theme in force when they are read, so views
/// read them while drawing and redraw when `didChangeNotification` is posted.
enum WordTheme {
    static let didChangeNotification = Notification.Name("KtavOfficeThemeDidChange")

    static var theme: OfficeTheme { OfficeTheme(rawValue: KtavSettings.shared.officeTheme) ?? .colorful }

    static func setTheme(_ newTheme: OfficeTheme) {
        guard newTheme != theme else { return }
        KtavSettings.shared.officeTheme = newTheme.rawValue
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    // MARK: Colour helpers

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// True when views are currently drawn for the dark appearance.
    static var drawingDark: Bool { isDark(NSAppearance.currentDrawing()) }

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { isDark($0) ? dark : light }
    }

    private static var colorful: Bool { theme == .colorful }

    // MARK: Brand colours

    static let wordBlue = rgb(0x2B579A)
    static let accentBlue = rgb(0x4472C4)

    // MARK: Title bar + tab row ("band")

    static var band: NSColor { dynamic(colorful ? wordBlue : rgb(0xF3F3F3), rgb(0x2B2B2B)) }
    static var bandText: NSColor { dynamic(colorful ? .white : rgb(0x3B3A39), rgb(0xF3F2F1)) }
    static var bandSecondaryText: NSColor { dynamic(colorful ? rgb(0xFFFFFF, 0.82) : rgb(0x605E5C), rgb(0xC8C6C4)) }
    static var bandHover: NSColor { dynamic(colorful ? rgb(0x3E6DB5) : rgb(0xE1E1E1), rgb(0x3B3A39)) }
    static var bandPressed: NSColor { dynamic(colorful ? rgb(0x1F4E8C) : rgb(0xC8C8C8), rgb(0x484644)) }
    /// Fill of the selected tab, joined to the ribbon (clear when the theme underlines tabs).
    static var selectedTabFill: NSColor { dynamic(colorful ? ribbonColorfulLight : .clear, .clear) }
    static var selectedTabText: NSColor { dynamic(wordBlue, .white) }
    static var tabUnderline: NSColor { dynamic(wordBlue, accentBlue) }
    /// Whether the selected tab is drawn as a light tab (Colorful, light) or underlined.
    static func selectedTabIsFilled(_ appearance: NSAppearance) -> Bool { colorful && !isDark(appearance) }
    static var contextualTabText: NSColor { dynamic(colorful ? rgb(0xFFE08A) : rgb(0x7E3794), rgb(0xE8B4F0)) }
    static var contextualAccent: NSColor { dynamic(colorful ? rgb(0xFFC000) : rgb(0x9B4FA8), rgb(0xB565C2)) }
    static var searchFill: NSColor { dynamic(colorful ? rgb(0xFFFFFF, 0.2) : rgb(0x000000, 0.055), rgb(0xFFFFFF, 0.12)) }
    static var searchBorder: NSColor { dynamic(colorful ? .clear : rgb(0x000000, 0.12), .clear) }
    static var searchPlaceholder: NSColor { dynamic(colorful ? rgb(0xFFFFFF, 0.85) : rgb(0x605E5C), rgb(0xC8C6C4)) }

    // MARK: Ribbon

    private static let ribbonColorfulLight = rgb(0xF3F3F3)
    static var ribbonBackground: NSColor { dynamic(ribbonColorfulLight, rgb(0x323130)) }
    /// Light gray theme: the ribbon is a white rounded card on the gray band.
    static var ribbonCard: NSColor { dynamic(colorful ? ribbonColorfulLight : .white, rgb(0x323130)) }
    static var ribbonUsesCard: Bool { !colorful }
    static var ribbonBorder: NSColor { dynamic(rgb(0xD6D6D6), rgb(0x1B1A19)) }
    static let groupSeparator = dynamic(rgb(0xDADADA), rgb(0x4A4846))
    static let groupLabel = dynamic(rgb(0x605E5C), rgb(0xC8C6C4))
    static let controlText = dynamic(rgb(0x3B3A39), rgb(0xF3F2F1))
    static let icon = dynamic(rgb(0x3B3A39), rgb(0xF3F2F1))
    static let iconAccent = dynamic(wordBlue, rgb(0x6CA0DC))
    static let hover = dynamic(rgb(0xE1E1E1), rgb(0x484644))
    static let pressed = dynamic(rgb(0xC8C8C8), rgb(0x605E5C))
    static let checkedFill = dynamic(rgb(0xD0D0D0), rgb(0x5C5A58))
    static let checkedBorder = dynamic(rgb(0xB4B4B4), rgb(0x7A7876))
    static let splitDivider = dynamic(rgb(0xC8C8C8), rgb(0x6E6C6A))
    static let fieldBackground = dynamic(.white, rgb(0x292827))
    static let fieldBorder = dynamic(rgb(0xC8C6C4), rgb(0x8A8886))
    static let fieldBorderHover = dynamic(rgb(0x8A8886), rgb(0xC8C6C4))
    static let galleryBackground = dynamic(.white, rgb(0x292827))
    static let galleryBorder = dynamic(rgb(0xD2D0CE), rgb(0x605E5C))
    static let popoverHeader = dynamic(rgb(0xEDEBE9), rgb(0x3B3A39))
    static let swatchBorder = dynamic(rgb(0x000000, 0.18), rgb(0xFFFFFF, 0.25))
    static let swatchHover = rgb(0xF29436)
    static let tooltipText = dynamic(rgb(0x201F1E), rgb(0xF3F2F1))

    // MARK: Status bar

    static var statusBackground: NSColor { dynamic(colorful ? wordBlue : rgb(0xF3F3F3), rgb(0x2B2B2B)) }
    static var statusText: NSColor { dynamic(colorful ? .white : rgb(0x3B3A39), rgb(0xF3F2F1)) }
    static var statusHover: NSColor { dynamic(colorful ? rgb(0x3E6DB5) : rgb(0xE1E1E1), rgb(0x3B3A39)) }
    static var statusChecked: NSColor { dynamic(colorful ? rgb(0x1F4E8C) : rgb(0xD0D0D0), rgb(0x484644)) }
    static var statusBorder: NSColor { dynamic(colorful ? wordBlue : rgb(0xD6D6D6), rgb(0x1B1A19)) }

    // MARK: Ruler

    static let rulerMargin = dynamic(rgb(0xC8C8C8), rgb(0x7A7876))
    static let rulerText = dynamic(.white, rgb(0xE6E6E6))
    static let rulerBorder = dynamic(rgb(0xB4B4B4), rgb(0x5C5A58))
    static let rulerInk = dynamic(rgb(0x3B3A39), rgb(0x252423))
    static let rulerMarkerFill = dynamic(rgb(0xF3F3F3), rgb(0xE1E1E1))
    static let rulerMarkerStroke = dynamic(rgb(0x605E5C), rgb(0x3B3A39))

    // MARK: Fonts

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }
    static let labelFont = font(11.5)
    static let groupLabelFont = font(11)
    static let tabFont = font(13)

    /// The colours `color` resolves to for the appearance being drawn.
    static func resolved(_ color: NSColor) -> NSColor { color.usingColorSpace(.sRGB) ?? color }
}

// MARK: - Icons

/// Colours an icon is drawn with.
struct IconColors {
    var primary: NSColor
    var accent: NSColor
    var dark: Bool

    static func ribbon() -> IconColors {
        IconColors(primary: WordTheme.resolved(WordTheme.icon), accent: WordTheme.resolved(WordTheme.iconAccent),
                   dark: WordTheme.drawingDark)
    }
    static func band() -> IconColors {
        let c = WordTheme.resolved(WordTheme.bandText)
        return IconColors(primary: c, accent: c, dark: WordTheme.drawingDark)
    }
}

/// An icon for a ribbon control: an SF Symbol (macOS 13 names only, with a text fallback), text,
/// or custom drawing. Custom drawers draw into `rect` of a flipped context.
struct RibbonIcon {
    enum Kind {
        case symbol(String, fallback: String)
        case text(String, NSFont)
        case custom((NSRect, IconColors) -> Void)
    }
    var kind: Kind
    /// Second palette layer in the accent colour (two-layer symbols).
    var accent = false
    /// Mirrored horizontally in the right-to-left interface (indent, lists).
    var mirrorsInRTL = false

    static func symbol(_ name: String, _ fallback: String, accent: Bool = false, mirrors: Bool = false) -> RibbonIcon {
        RibbonIcon(kind: .symbol(name, fallback: fallback), accent: accent, mirrorsInRTL: mirrors)
    }
    static func text(_ s: String, _ font: NSFont) -> RibbonIcon { RibbonIcon(kind: .text(s, font)) }
    static func custom(mirrors: Bool = false, _ draw: @escaping (NSRect, IconColors) -> Void) -> RibbonIcon {
        RibbonIcon(kind: .custom(draw), mirrorsInRTL: mirrors)
    }

    private static var symbolCache: [String: NSImage] = [:]
    private static var missingSymbols: Set<String> = []

    static func symbolImage(_ name: String, pointSize: CGFloat, colors: IconColors, accent: Bool) -> NSImage? {
        if missingSymbols.contains(name) { return nil }
        let key = "\(name)|\(pointSize)|\(colors.dark)|\(accent)|\(colors.primary.hashValue)"
        if let img = symbolCache[key] { return img }
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            missingSymbols.insert(name)
            return nil
        }
        let palette = accent ? [colors.primary, colors.accent] : [colors.primary]
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: palette))
        var img = base.withSymbolConfiguration(config) ?? base
        if img.isTemplate {
            // A template image would draw black: tint it with the primary colour.
            let template = img
            let color = colors.primary
            img = NSImage(size: template.size, flipped: false) { rect in
                template.draw(in: rect)
                color.set()
                rect.fill(using: .sourceAtop)
                return true
            }
        }
        if symbolCache.count > 600 { symbolCache.removeAll() }
        symbolCache[key] = img
        return img
    }

    /// Draws the icon centred in `rect` (flipped context). `alpha` dims disabled controls.
    func draw(in rect: NSRect, colors: IconColors, rtl: Bool, alpha: CGFloat = 1) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if mirrorsInRTL && rtl {
            let t = NSAffineTransform()
            t.translateX(by: rect.midX, yBy: 0)
            t.scaleX(by: -1, yBy: 1)
            t.translateX(by: -rect.midX, yBy: 0)
            t.concat()
        }
        if alpha < 1 {
            NSGraphicsContext.current?.cgContext.setAlpha(alpha)
            NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        switch kind {
        case let .symbol(name, fallback):
            let pointSize = (rect.height * 0.78).rounded()
            if let img = Self.symbolImage(name, pointSize: pointSize, colors: colors, accent: accent) {
                let s = img.size
                let scale = min(1, min(rect.width / max(1, s.width), rect.height / max(1, s.height)))
                let w = s.width * scale, h = s.height * scale
                let r = NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
                img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                Self.drawText(fallback, font: WordTheme.font(rect.height * 0.62, .semibold), color: colors.primary, in: rect)
            }
        case let .text(s, font):
            Self.drawText(s, font: font, color: colors.primary, in: rect)
        case let .custom(draw):
            let wasMirrored = Self.isDrawingMirrored
            Self.isDrawingMirrored = mirrorsInRTL && rtl
            draw(rect, colors)
            Self.isDrawingMirrored = wasMirrored
        }
        if alpha < 1 { NSGraphicsContext.current?.cgContext.endTransparencyLayer() }
    }

    /// True while a custom icon is drawn under the right-to-left mirroring (see `draw(in:…)`).
    private static var isDrawingMirrored = false

    static func drawText(_ s: String, font: NSFont, color: NSColor, in rect: NSRect,
                         extra: [NSAttributedString.Key: Any] = [:]) {
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        for (k, v) in extra { attrs[k] = v }
        let a = NSAttributedString(string: s, attributes: attrs)
        let size = a.size()
        a.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    /// `drawText` for text inside a custom icon that may be drawn mirrored (`mirrors: true` in
    /// the right-to-left interface): the text keeps its mirrored position but its glyphs are
    /// flipped back, so digits and letters don't come out as mirror images.
    static func drawUnmirroredText(_ s: String, font: NSFont, color: NSColor, in rect: NSRect) {
        guard isDrawingMirrored else {
            drawText(s, font: font, color: color, in: rect)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let t = NSAffineTransform()
        t.translateX(by: rect.midX, yBy: 0)
        t.scaleX(by: -1, yBy: 1)
        t.translateX(by: -rect.midX, yBy: 0)
        t.concat()
        drawText(s, font: font, color: color, in: rect)
    }
}

/// The ribbon's icons. Custom drawings assume a flipped context and scale with `rect`.
enum Icons {
    private static func u(_ r: NSRect) -> CGFloat { r.width / 16 }   // one unit of a 16-pt grid

    private static func line(_ a: NSPoint, _ b: NSPoint, _ color: NSColor, _ width: CGFloat) {
        let p = NSBezierPath()
        p.move(to: a)
        p.line(to: b)
        p.lineWidth = width
        p.lineCapStyle = .round
        color.setStroke()
        p.stroke()
    }

    /// Horizontal text lines (alignment icons, list icons…).
    private static func textLines(_ r: NSRect, _ c: IconColors, rows: [(start: CGFloat, end: CGFloat)], top: CGFloat = 3, gap: CGFloat = 3) {
        let k = u(r)
        for (i, row) in rows.enumerated() {
            let y = r.minY + (top + CGFloat(i) * gap) * k
            line(NSPoint(x: r.minX + row.start * k, y: y), NSPoint(x: r.minX + row.end * k, y: y), c.primary, max(1, 1.1 * k))
        }
    }

    static let alignLeft = RibbonIcon.custom { r, c in textLines(r, c, rows: [(2, 14), (2, 10), (2, 14), (2, 9), (2, 13)]) }
    static let alignCenter = RibbonIcon.custom { r, c in textLines(r, c, rows: [(2, 14), (4, 12), (2, 14), (4.5, 11.5), (3, 13)]) }
    static let alignRight = RibbonIcon.custom { r, c in textLines(r, c, rows: [(2, 14), (6, 14), (2, 14), (7, 14), (3, 14)]) }
    static let justify = RibbonIcon.custom { r, c in textLines(r, c, rows: [(2, 14), (2, 14), (2, 14), (2, 14), (2, 10)]) }

    static let bullets = RibbonIcon.custom(mirrors: true) { r, c in
        let k = u(r)
        for i in 0..<3 {
            let y = r.minY + (3.5 + CGFloat(i) * 4.5) * k
            c.accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: r.minX + 1.5 * k, y: y - 1.3 * k, width: 2.6 * k, height: 2.6 * k)).fill()
            line(NSPoint(x: r.minX + 6 * k, y: y), NSPoint(x: r.minX + 14.5 * k, y: y), c.primary, max(1, 1.1 * k))
        }
    }

    static let numbering = RibbonIcon.custom(mirrors: true) { r, c in
        let k = u(r)
        let font = NSFont.systemFont(ofSize: 4.6 * k, weight: .bold)
        for i in 0..<3 {
            let y = r.minY + (3.5 + CGFloat(i) * 4.5) * k
            // The icon mirrors in the Hebrew interface (numbers on the right); the digits must
            // still read normally.
            RibbonIcon.drawUnmirroredText("\(i + 1)", font: font, color: c.accent,
                                          in: NSRect(x: r.minX, y: y - 2.5 * k, width: 5 * k, height: 5 * k))
            line(NSPoint(x: r.minX + 6 * k, y: y), NSPoint(x: r.minX + 14.5 * k, y: y), c.primary, max(1, 1.1 * k))
        }
    }

    private static func indentIcon(_ r: NSRect, _ c: IconColors, increase: Bool) {
        let k = u(r)
        textLines(r, c, rows: [(1.5, 14.5), (7, 14.5), (7, 14.5), (7, 14.5), (1.5, 14.5)], top: 2.5, gap: 2.75)
        // Arrow in the indent area.
        let y = r.minY + 8 * k
        let p = NSBezierPath()
        if increase {
            p.move(to: NSPoint(x: r.minX + 1.5 * k, y: y - 2.3 * k))
            p.line(to: NSPoint(x: r.minX + 5 * k, y: y))
            p.line(to: NSPoint(x: r.minX + 1.5 * k, y: y + 2.3 * k))
        } else {
            p.move(to: NSPoint(x: r.minX + 5 * k, y: y - 2.3 * k))
            p.line(to: NSPoint(x: r.minX + 1.5 * k, y: y))
            p.line(to: NSPoint(x: r.minX + 5 * k, y: y + 2.3 * k))
        }
        p.close()
        c.accent.setFill()
        p.fill()
    }
    static let increaseIndent = RibbonIcon.custom(mirrors: true) { r, c in indentIcon(r, c, increase: true) }
    static let decreaseIndent = RibbonIcon.custom(mirrors: true) { r, c in indentIcon(r, c, increase: false) }

    static let lineSpacing = RibbonIcon.custom(mirrors: true) { r, c in
        let k = u(r)
        textLines(r, c, rows: [(7, 15), (7, 15), (7, 15), (7, 15)], top: 3, gap: 3.4)
        let x = r.minX + 3 * k
        line(NSPoint(x: x, y: r.minY + 2.5 * k), NSPoint(x: x, y: r.minY + 13.5 * k), c.accent, max(1, 1.1 * k))
        for (y, dir) in [(r.minY + 1.8 * k, CGFloat(1)), (r.minY + 14.2 * k, CGFloat(-1))] {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x - 2.2 * k, y: y + dir * 2.4 * k))
            p.line(to: NSPoint(x: x, y: y))
            p.line(to: NSPoint(x: x + 2.2 * k, y: y + dir * 2.4 * k))
            p.close()
            c.accent.setFill()
            p.fill()
        }
    }

    private static func letterA(_ r: NSRect, _ c: IconColors, size: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) {
        let font = NSFont.systemFont(ofSize: size, weight: .medium)
        RibbonIcon.drawText("A", font: font, color: c.primary, in: r.offsetBy(dx: dx, dy: dy))
    }

    private static func caret(_ r: NSRect, _ c: IconColors, up: Bool) {
        let k = u(r)
        let x = r.minX + 13 * k, y = r.minY + 4 * k
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x - 2.4 * k, y: up ? y + 1.6 * k : y - 1.2 * k))
        p.line(to: NSPoint(x: x, y: up ? y - 1.2 * k : y + 1.6 * k))
        p.line(to: NSPoint(x: x + 2.4 * k, y: up ? y + 1.6 * k : y - 1.2 * k))
        p.lineWidth = max(1, 1.2 * k)
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        c.accent.setStroke()
        p.stroke()
    }

    static let growFont = RibbonIcon.custom { r, c in
        letterA(r, c, size: r.height * 0.86, dx: -u(r) * 2.2, dy: u(r) * 0.8)
        caret(r, c, up: true)
    }
    static let shrinkFont = RibbonIcon.custom { r, c in
        letterA(r, c, size: r.height * 0.66, dx: -u(r) * 2.2, dy: u(r) * 1.4)
        caret(r, c, up: false)
    }
    static let changeCase = RibbonIcon.custom { r, c in
        RibbonIcon.drawText("Aa", font: .systemFont(ofSize: r.height * 0.72, weight: .medium), color: c.primary, in: r)
    }
    static let clearFormatting = RibbonIcon.custom { r, c in
        let k = u(r)
        letterA(r, c, size: r.height * 0.8, dx: -2.2 * k, dy: -0.6 * k)
        // A small pink eraser across the corner.
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: r.minX + 11.5 * k, yBy: r.minY + 11 * k)
        t.rotate(byDegrees: -40)
        t.concat()
        let body = NSRect(x: -4 * k, y: -2.2 * k, width: 8 * k, height: 4.4 * k)
        WordTheme.rgb(0xE8739A).setFill()
        NSBezierPath(roundedRect: body, xRadius: k, yRadius: k).fill()
        c.primary.setStroke()
        let outline = NSBezierPath(roundedRect: body, xRadius: k, yRadius: k)
        outline.lineWidth = max(0.8, 0.8 * k)
        outline.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func letter(_ s: String, bold: Bool = false, italic: Bool = false, underline: Bool = false,
                       strike: Bool = false, serif: Bool = false) -> RibbonIcon {
        RibbonIcon.custom { r, c in
            var font: NSFont = serif ? (NSFont(name: "Times New Roman", size: r.height * 0.9) ?? .systemFont(ofSize: r.height * 0.9))
                : .systemFont(ofSize: r.height * 0.82, weight: bold ? .bold : .regular)
            if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            if bold && serif { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            var extra: [NSAttributedString.Key: Any] = [:]
            if underline { extra[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if strike { extra[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            RibbonIcon.drawText(s, font: font, color: c.primary, in: r, extra: extra)
        }
    }
    static let bold = letter("B", bold: true)
    static let italic = letter("I", italic: true, serif: true)
    static let underline = letter("U", underline: true)
    static let doubleUnderline = RibbonIcon.custom { r, c in
        RibbonIcon.drawText("D", font: .systemFont(ofSize: r.height * 0.78), color: c.primary, in: r.offsetBy(dx: 0, dy: -u(r)))
        let k = u(r)
        line(NSPoint(x: r.minX + 4 * k, y: r.minY + 13.6 * k), NSPoint(x: r.minX + 12 * k, y: r.minY + 13.6 * k), c.primary, max(0.8, 0.8 * k))
        line(NSPoint(x: r.minX + 4 * k, y: r.minY + 15.2 * k), NSPoint(x: r.minX + 12 * k, y: r.minY + 15.2 * k), c.primary, max(0.8, 0.8 * k))
    }
    static let strikethrough = RibbonIcon.custom { r, c in
        RibbonIcon.drawText("ab", font: .systemFont(ofSize: r.height * 0.72), color: c.primary, in: r,
                            extra: [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: c.accent])
    }
    private static func script(_ r: NSRect, _ c: IconColors, up: Bool) {
        let k = u(r)
        RibbonIcon.drawText("x", font: .systemFont(ofSize: r.height * 0.78), color: c.primary,
                            in: NSRect(x: r.minX, y: r.minY, width: 11 * k, height: r.height))
        RibbonIcon.drawText("2", font: .systemFont(ofSize: r.height * 0.46, weight: .semibold), color: c.accent,
                            in: NSRect(x: r.minX + 9.5 * k, y: r.minY + (up ? 0.5 : 8.5) * k, width: 6 * k, height: 7 * k))
    }
    static let subscriptIcon = RibbonIcon.custom { r, c in script(r, c, up: false) }
    static let superscriptIcon = RibbonIcon.custom { r, c in script(r, c, up: true) }

    static let fontColor = RibbonIcon.custom { r, c in
        RibbonIcon.drawText("A", font: .systemFont(ofSize: r.height * 0.92, weight: .medium), color: c.primary, in: r)
    }
    static let highlight = RibbonIcon.symbol("highlighter", "ab", accent: true)

    /// "¶" with an arrow pointing in the paragraph direction (kept physical in both interfaces).
    static func direction(rtl: Bool) -> RibbonIcon {
        RibbonIcon.custom { r, c in
            let k = u(r)
            let pilcrowRect = NSRect(x: r.minX + (rtl ? 7 : 1) * k, y: r.minY, width: 8 * k, height: r.height)
            RibbonIcon.drawText("¶", font: .systemFont(ofSize: r.height * 0.8, weight: .medium), color: c.primary, in: pilcrowRect)
            let y = r.minY + 13.6 * k
            let x0 = r.minX + (rtl ? 7.5 : 1.5) * k, x1 = r.minX + (rtl ? 1.5 : 14.5) * k
            let x2 = rtl ? r.minX + 0.5 * k : r.minX + 15.5 * k
            line(NSPoint(x: rtl ? r.minX + 14.5 * k : x0, y: y), NSPoint(x: x1, y: y), c.accent, max(1, 1.2 * k))
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x2, y: y))
            p.line(to: NSPoint(x: x2 + (rtl ? 3 : -3) * k, y: y - 2 * k))
            p.line(to: NSPoint(x: x2 + (rtl ? 3 : -3) * k, y: y + 2 * k))
            p.close()
            c.accent.setFill()
            p.fill()
        }
    }

    static let showMarks = RibbonIcon.custom { r, c in
        RibbonIcon.drawText("¶", font: .systemFont(ofSize: r.height * 0.9, weight: .medium), color: c.primary, in: r)
    }

    static let stylesIcon = RibbonIcon.custom { r, c in
        let k = u(r)
        RibbonIcon.drawText("A", font: .systemFont(ofSize: r.height * 0.72, weight: .bold), color: c.accent,
                            in: NSRect(x: r.minX, y: r.minY, width: 9 * k, height: r.height))
        RibbonIcon.drawText("a", font: .systemFont(ofSize: r.height * 0.56), color: c.primary,
                            in: NSRect(x: r.minX + 8 * k, y: r.minY + 1.5 * k, width: 7 * k, height: r.height))
    }

    // MARK: Pages, tables, header & footer

    /// A page outline; returns the page rect.
    @discardableResult
    static func page(_ r: NSRect, _ c: IconColors, landscape: Bool = false, fold: Bool = true) -> NSRect {
        let k = u(r)
        let pr = landscape ? NSRect(x: r.minX + 1 * k, y: r.minY + 3.5 * k, width: 14 * k, height: 10 * k)
            : NSRect(x: r.minX + 3 * k, y: r.minY + 1 * k, width: 10 * k, height: 14 * k)
        let p = NSBezierPath()
        let f = fold ? 3 * k : 0
        p.move(to: NSPoint(x: pr.minX, y: pr.minY))
        p.line(to: NSPoint(x: pr.maxX - f, y: pr.minY))
        p.line(to: NSPoint(x: pr.maxX, y: pr.minY + f))
        p.line(to: NSPoint(x: pr.maxX, y: pr.maxY))
        p.line(to: NSPoint(x: pr.minX, y: pr.maxY))
        p.close()
        (c.dark ? NSColor(white: 0.25, alpha: 1) : .white).setFill()
        p.fill()
        p.lineWidth = max(1, 0.9 * k)
        c.primary.setStroke()
        p.stroke()
        return pr
    }

    static let blankPage = RibbonIcon.custom { r, c in
        let pr = page(r, c)
        let k = u(r)
        let s = NSBezierPath()
        s.move(to: NSPoint(x: pr.midX - 2.5 * k, y: pr.midY + 2 * k))
        s.line(to: NSPoint(x: pr.midX + 2.5 * k, y: pr.midY + 2 * k))
        s.move(to: NSPoint(x: pr.midX, y: pr.midY - 0.5 * k))
        s.line(to: NSPoint(x: pr.midX, y: pr.midY + 4.5 * k))
        s.lineWidth = max(1, 1.2 * k)
        c.accent.setStroke()
        s.stroke()
    }

    static let pageBreak = RibbonIcon.custom { r, c in
        let k = u(r)
        for (y, h) in [(r.minY + 0.5 * k, 6 * k), (r.minY + 9.5 * k, 6 * k)] {
            let pr = NSRect(x: r.minX + 3 * k, y: y, width: 10 * k, height: h)
            (c.dark ? NSColor(white: 0.25, alpha: 1) : .white).setFill()
            pr.fill()
            c.primary.setStroke()
            let b = NSBezierPath(rect: pr)
            b.lineWidth = max(1, 0.9 * k)
            b.stroke()
        }
        let dash = NSBezierPath()
        dash.move(to: NSPoint(x: r.minX + 0.5 * k, y: r.minY + 8 * k))
        dash.line(to: NSPoint(x: r.minX + 15.5 * k, y: r.minY + 8 * k))
        dash.setLineDash([1.5 * k, 1.2 * k], count: 2, phase: 0)
        dash.lineWidth = max(1, 1 * k)
        c.accent.setStroke()
        dash.stroke()
    }

    static func tableGrid(_ r: NSRect, _ c: IconColors, highlight: (row: Int?, column: Int?) = (nil, nil),
                          header: Bool = true) -> NSRect {
        let k = u(r)
        let g = NSRect(x: r.minX + 1.5 * k, y: r.minY + 2.5 * k, width: 13 * k, height: 11 * k)
        (c.dark ? NSColor(white: 0.25, alpha: 1) : .white).setFill()
        g.fill()
        let cw = g.width / 3, rh = g.height / 3
        if header {
            c.accent.withAlphaComponent(0.85).setFill()
            NSRect(x: g.minX, y: g.minY, width: g.width, height: rh).fill()
        }
        if let row = highlight.row {
            c.accent.withAlphaComponent(0.35).setFill()
            NSRect(x: g.minX, y: g.minY + CGFloat(row) * rh, width: g.width, height: rh).fill()
        }
        if let col = highlight.column {
            c.accent.withAlphaComponent(0.35).setFill()
            NSRect(x: g.minX + CGFloat(col) * cw, y: g.minY, width: cw, height: g.height).fill()
        }
        let p = NSBezierPath(rect: g)
        for i in 1..<3 {
            p.move(to: NSPoint(x: g.minX + CGFloat(i) * cw, y: g.minY))
            p.line(to: NSPoint(x: g.minX + CGFloat(i) * cw, y: g.maxY))
            p.move(to: NSPoint(x: g.minX, y: g.minY + CGFloat(i) * rh))
            p.line(to: NSPoint(x: g.maxX, y: g.minY + CGFloat(i) * rh))
        }
        p.lineWidth = max(0.8, 0.8 * k)
        c.primary.setStroke()
        p.stroke()
        return g
    }

    static let table = RibbonIcon.custom { r, c in _ = tableGrid(r, c) }
    static let tableBorders = RibbonIcon.custom { r, c in
        let g = tableGrid(r, c, header: false)
        let p = NSBezierPath(rect: g)
        p.lineWidth = max(1.5, 1.6 * u(r))
        c.accent.setStroke()
        p.stroke()
    }
    static let insertRowAbove = RibbonIcon.custom { r, c in _ = tableGrid(r, c, highlight: (0, nil), header: false) }
    static let insertRowBelow = RibbonIcon.custom { r, c in _ = tableGrid(r, c, highlight: (2, nil), header: false) }
    static let insertColumnLeft = RibbonIcon.custom { r, c in _ = tableGrid(r, c, highlight: (nil, 0), header: false) }
    static let insertColumnRight = RibbonIcon.custom { r, c in _ = tableGrid(r, c, highlight: (nil, 2), header: false) }
    static let deleteTable = RibbonIcon.custom { r, c in
        _ = tableGrid(r, c, header: false)
        let k = u(r)
        let x = NSBezierPath()
        x.move(to: NSPoint(x: r.minX + 8.5 * k, y: r.minY + 8.5 * k))
        x.line(to: NSPoint(x: r.minX + 15 * k, y: r.minY + 15 * k))
        x.move(to: NSPoint(x: r.minX + 15 * k, y: r.minY + 8.5 * k))
        x.line(to: NSPoint(x: r.minX + 8.5 * k, y: r.minY + 15 * k))
        x.lineWidth = max(1.5, 1.8 * k)
        x.lineCapStyle = .round
        WordTheme.rgb(0xD13438).setStroke()
        x.stroke()
    }

    private static func headerFooter(_ r: NSRect, _ c: IconColors, header: Bool) {
        let pr = page(r, c, fold: false)
        let k = u(r)
        let band = NSRect(x: pr.minX + 1.5 * k, y: header ? pr.minY + 1.5 * k : pr.maxY - 4 * k, width: pr.width - 3 * k, height: 2.5 * k)
        c.accent.setFill()
        band.fill()
        for i in 0..<3 {
            let y = (header ? pr.minY + 6 * k : pr.minY + 2.5 * k) + CGFloat(i) * 2.2 * k
            line(NSPoint(x: pr.minX + 2 * k, y: y), NSPoint(x: pr.maxX - 2 * k, y: y), c.primary.withAlphaComponent(0.55), max(0.7, 0.7 * k))
        }
    }
    static let header = RibbonIcon.custom { r, c in headerFooter(r, c, header: true) }
    static let footer = RibbonIcon.custom { r, c in headerFooter(r, c, header: false) }
    static let pageNumber = RibbonIcon.custom { r, c in
        let pr = page(r, c, fold: false)
        RibbonIcon.drawText("#", font: .systemFont(ofSize: pr.height * 0.42, weight: .bold), color: c.accent,
                            in: NSRect(x: pr.minX, y: pr.maxY - pr.height * 0.5, width: pr.width, height: pr.height * 0.45))
    }
    static let pageCount = RibbonIcon.custom { r, c in
        let pr = page(r, c, fold: false)
        RibbonIcon.drawText("##", font: .systemFont(ofSize: pr.height * 0.34, weight: .bold), color: c.accent,
                            in: NSRect(x: pr.minX, y: pr.midY - pr.height * 0.25, width: pr.width, height: pr.height * 0.5))
    }
    static let closeHeaderFooter = RibbonIcon.custom { r, c in
        let k = u(r)
        let box = NSRect(x: r.minX + 2 * k, y: r.minY + 2 * k, width: 12 * k, height: 12 * k)
        WordTheme.rgb(0xD13438).setFill()
        NSBezierPath(roundedRect: box, xRadius: 1.5 * k, yRadius: 1.5 * k).fill()
        let x = NSBezierPath()
        x.move(to: NSPoint(x: box.minX + 3.5 * k, y: box.minY + 3.5 * k))
        x.line(to: NSPoint(x: box.maxX - 3.5 * k, y: box.maxY - 3.5 * k))
        x.move(to: NSPoint(x: box.maxX - 3.5 * k, y: box.minY + 3.5 * k))
        x.line(to: NSPoint(x: box.minX + 3.5 * k, y: box.maxY - 3.5 * k))
        x.lineWidth = max(1.2, 1.4 * k)
        x.lineCapStyle = .round
        NSColor.white.setStroke()
        x.stroke()
    }

    static let margins = RibbonIcon.custom { r, c in
        let pr = page(r, c, fold: false)
        let k = u(r)
        let inner = pr.insetBy(dx: 2 * k, dy: 2.4 * k)
        let d = NSBezierPath(rect: inner)
        d.setLineDash([1.2 * k, 1 * k], count: 2, phase: 0)
        d.lineWidth = max(0.8, 0.8 * k)
        c.accent.setStroke()
        d.stroke()
    }
    static let orientation = RibbonIcon.custom { r, c in
        let k = u(r)
        let back = NSRect(x: r.minX + 1.5 * k, y: r.minY + 1 * k, width: 8 * k, height: 11 * k)
        (c.dark ? NSColor(white: 0.25, alpha: 1) : .white).setFill()
        back.fill()
        c.primary.setStroke()
        NSBezierPath(rect: back).stroke()
        let front = NSRect(x: r.minX + 5 * k, y: r.minY + 7 * k, width: 10 * k, height: 7.5 * k)
        (c.dark ? NSColor(white: 0.25, alpha: 1) : .white).setFill()
        front.fill()
        c.accent.setStroke()
        let f = NSBezierPath(rect: front)
        f.lineWidth = max(1, 1 * k)
        f.stroke()
    }
    static let paperSize = RibbonIcon.custom { r, c in
        let pr = page(r, c)
        let k = u(r)
        line(NSPoint(x: pr.minX - 1.5 * k, y: pr.maxY + 0.2 * k), NSPoint(x: pr.minX - 1.5 * k, y: pr.minY), c.accent, max(1, 0.9 * k))
        line(NSPoint(x: pr.minX, y: pr.maxY + 0.8 * k), NSPoint(x: pr.maxX, y: pr.maxY + 0.8 * k), c.accent, max(1, 0.9 * k))
    }
    static let breaks = RibbonIcon.custom { r, c in
        let k = u(r)
        textLines(r, c, rows: [(2, 14), (2, 14)], top: 2.5, gap: 2.5)
        textLines(r, c, rows: [(2, 14), (2, 14)], top: 11, gap: 2.5)
        let dash = NSBezierPath()
        dash.move(to: NSPoint(x: r.minX + 1 * k, y: r.minY + 8 * k))
        dash.line(to: NSPoint(x: r.minX + 15 * k, y: r.minY + 8 * k))
        dash.setLineDash([1.6 * k, 1.2 * k], count: 2, phase: 0)
        dash.lineWidth = max(1, 1 * k)
        c.accent.setStroke()
        dash.stroke()
    }

    static func indentField(start: Bool) -> RibbonIcon {
        RibbonIcon.custom(mirrors: true) { r, c in
            let k = u(r)
            textLines(r, c, rows: start ? [(7, 15), (7, 15), (7, 15)] : [(1, 9), (1, 9), (1, 9)], top: 4, gap: 4)
            let x = r.minX + (start ? 2.5 : 13.5) * k
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x - 2 * k, y: r.minY + 5.5 * k))
            p.line(to: NSPoint(x: x + 2 * k, y: r.minY + 8 * k))
            p.line(to: NSPoint(x: x - 2 * k, y: r.minY + 10.5 * k))
            p.close()
            c.accent.setFill()
            if !start {
                let t = NSAffineTransform()
                t.translateX(by: x, yBy: 0)
                t.scaleX(by: -1, yBy: 1)
                t.translateX(by: -x, yBy: 0)
                p.transform(using: t as AffineTransform)
            }
            p.fill()
        }
    }
    static func spacingField(before: Bool) -> RibbonIcon {
        RibbonIcon.custom { r, c in
            let k = u(r)
            textLines(r, c, rows: [(6, 15), (6, 15)], top: before ? 10 : 3, gap: 3)
            let x = r.minX + 2.5 * k
            let y0 = before ? r.minY + 1.5 * k : r.minY + 8.5 * k
            line(NSPoint(x: x, y: y0), NSPoint(x: x, y: y0 + 6 * k), c.accent, max(1, 1 * k))
            line(NSPoint(x: x - 1.8 * k, y: y0), NSPoint(x: x + 1.8 * k, y: y0), c.accent, max(1, 1 * k))
            line(NSPoint(x: x - 1.8 * k, y: y0 + 6 * k), NSPoint(x: x + 1.8 * k, y: y0 + 6 * k), c.accent, max(1, 1 * k))
        }
    }

    // MARK: Quick Access Toolbar (white on the band)

    static let save = RibbonIcon.custom { r, c in
        let k = u(r)
        let body = NSRect(x: r.minX + 2 * k, y: r.minY + 2 * k, width: 12 * k, height: 12 * k)
        let p = NSBezierPath()
        p.move(to: NSPoint(x: body.minX, y: body.minY))
        p.line(to: NSPoint(x: body.maxX - 2.5 * k, y: body.minY))
        p.line(to: NSPoint(x: body.maxX, y: body.minY + 2.5 * k))
        p.line(to: NSPoint(x: body.maxX, y: body.maxY))
        p.line(to: NSPoint(x: body.minX, y: body.maxY))
        p.close()
        p.lineWidth = max(1, 1.1 * k)
        c.primary.setStroke()
        p.stroke()
        let shutter = NSBezierPath(rect: NSRect(x: body.minX + 3 * k, y: body.minY, width: 5.5 * k, height: 3.5 * k))
        shutter.lineWidth = max(1, 1 * k)
        shutter.stroke()
        let label = NSBezierPath(rect: NSRect(x: body.minX + 2.2 * k, y: body.minY + 6.8 * k, width: 7.6 * k, height: 5.2 * k))
        label.lineWidth = max(1, 1 * k)
        label.stroke()
    }
    static let undo = RibbonIcon.symbol("arrow.uturn.backward", "↶", mirrors: true)
    static let redo = RibbonIcon.symbol("arrow.uturn.forward", "↷", mirrors: true)
    static let print = RibbonIcon.symbol("printer", "⎙")
}

extension NSView {
    /// Right-to-left interface (mirrored Hebrew UI).
    var isRTLLayout: Bool { userInterfaceLayoutDirection == .rightToLeft }

    /// Mirrors `rect` horizontally inside the bounds when the interface is right-to-left.
    func mirrored(_ rect: NSRect) -> NSRect {
        guard isRTLLayout else { return rect }
        return NSRect(x: bounds.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    func setNeedsDisplayRecursively() {
        needsDisplay = true
        for v in subviews { v.setNeedsDisplayRecursively() }
    }
}
