import AppKit
import KtavCore

extension NSAttributedString.Key {
    /// Id of the Ktav paragraph style applied to a range (e.g. "Heading1").
    static let ktavStyle = NSAttributedString.Key("KtavParagraphStyle")
}

extension NSColor {
    convenience init?(hex: String) {
        guard let c = HexColor(hex: hex) else { return nil }
        self.init(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: 1)
    }

    /// sRGB hex. Dynamic system colours (e.g. `textColor` from pasted text) are resolved for the
    /// light appearance, because the page is always white — in Dark Mode they'd become white.
    var hexString: String? {
        var resolved: NSColor?
        if let aqua = NSAppearance(named: .aqua) {
            aqua.performAsCurrentDrawingAppearance { resolved = self.usingColorSpace(.sRGB) }
        } else {
            resolved = usingColorSpace(.sRGB)
        }
        guard let c = resolved else { return nil }
        return HexColor(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent)).hex
    }

    /// Small colour swatch for menus.
    func swatch(size: CGFloat = 14) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            self.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()
            NSColor.gray.withAlphaComponent(0.6).setStroke()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).stroke()
            return true
        }
    }
}

/// Default fonts and paragraph styles for new text, plus font lookups.
enum TextDefaults {
    static var settings: KtavSettings { .shared }

    private static var familySetCache: Set<String>?
    static var installedFamilies: Set<String> {
        if let c = familySetCache { return c }
        let s = Set(NSFontManager.shared.availableFontFamilies)
        familySetCache = s
        return s
    }

    private static var hebrewFamiliesCache: [String]?
    /// Installed families whose regular face covers the Hebrew alphabet, sorted.
    static var hebrewCapableFamilies: [String] {
        if let c = hebrewFamiliesCache { return c }
        let alef = Unicode.Scalar(0x05D0)!
        var result: [String] = []
        for family in NSFontManager.shared.availableFontFamilies {
            guard let members = NSFontManager.shared.availableMembers(ofFontFamily: family),
                  let first = members.first, let psName = first.first as? String,
                  let font = NSFont(name: psName, size: 12) else { continue }
            if font.coveredCharacterSet.contains(alef) { result.append(family) }
        }
        hebrewFamiliesCache = result.sorted()
        return hebrewFamiliesCache!
    }

    static func resolvedFont(family: String, size: CGFloat) -> NSFont {
        let fm = NSFontManager.shared
        if let fam = FontSubstitution.resolve(family, isAvailable: { installedFamilies.contains($0) }),
           let f = fm.font(withFamily: fam, traits: [], weight: 5, size: size) {
            return f
        }
        return NSFont.systemFont(ofSize: size)
    }

    static func bodyFont() -> NSFont {
        resolvedFont(family: settings.defaultFontFamily, size: CGFloat(settings.defaultFontSize))
    }

    static func font(for style: ParagraphStyleDefinition) -> NSFont {
        let size = CGFloat(style.fontSize(base: settings.defaultFontSize))
        let family = style.fontRole == .monospace ? "Menlo" : settings.defaultFontFamily
        var font = resolvedFont(family: family, size: size)
        let fm = NSFontManager.shared
        if style.bold { font = fm.convert(font, toHaveTrait: .boldFontMask) }
        if style.italic { font = fm.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }

    static var defaultWritingDirection: NSWritingDirection {
        switch settings.defaultDirection {
        case .automatic: return .natural
        case .rightToLeft: return .rightToLeft
        case .leftToRight: return .leftToRight
        }
    }

    static func paragraphStyle() -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.baseWritingDirection = defaultWritingDirection
        ps.alignment = .natural
        ps.lineHeightMultiple = CGFloat(StyleCatalog.normal.lineHeightMultiple)
        ps.paragraphSpacing = CGFloat(StyleCatalog.normal.spaceAfter)
        ps.defaultTabInterval = 36
        ps.tabStops = []
        return ps
    }

    static func typingAttributes() -> [NSAttributedString.Key: Any] {
        [.font: bodyFont(), .paragraphStyle: paragraphStyle(), .foregroundColor: NSColor.black]
    }

    static let fontSizes: [CGFloat] = [8, 9, 10, 10.5, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72]
}
