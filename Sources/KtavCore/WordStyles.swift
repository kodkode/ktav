import Foundation

/// Word's built-in styles (the Styles gallery of a new Word document), adapted to the user's body
/// font. Documents opened from .docx bring their own styles; new documents start with these.
public enum WordStyles {

    /// Ids of the styles shown in the Home ▸ Styles gallery of a new document, in Word's order.
    public static let galleryOrder = ["Normal", "NoSpacing", "Heading1", "Heading2", "Heading3", "Title", "Subtitle",
                                      "SubtleEmphasis", "Emphasis", "IntenseEmphasis", "Strong", "Quote",
                                      "IntenseQuote", "ListParagraph"]

    /// - Parameters:
    ///   - bodyFont: family of the Normal style (Word: Aptos/Calibri; Ktav: the user's default font).
    ///   - bodySize: size of Normal in points.
    ///   - headingFont: family for headings and Title (Word uses the theme's heading font).
    ///   - rtl: new paragraphs are right-to-left (Hebrew documents).
    public static func builtIn(bodyFont: String, bodySize: Double, headingFont: String? = nil, rtl: Bool = false) -> [DocStyle] {
        let heading = headingFont ?? bodyFont
        let accent = "2F5496"       // Word's heading blue (Office theme, accent 1 darker 25%)
        let accentDark = "1F3763"
        let accentBright = "4472C4"

        func paragraphStyle(_ id: String, _ name: String, priority: Int, gallery: Bool = true,
                            basedOn: String? = "Normal", next: String? = "Normal",
                            _ configure: (inout DocStyle) -> Void) -> DocStyle {
            var s = DocStyle(id: id, name: name, kind: .paragraph)
            s.basedOn = basedOn
            s.next = next
            s.inGallery = gallery
            s.priority = priority
            // Start from Normal's formatting.
            s.paragraph.spaceAfter = 8
            s.paragraph.lineHeightMultiple = 1.08
            s.paragraph.isRTL = rtl
            s.run.fontFamily = bodyFont
            s.run.fontSize = bodySize
            configure(&s)
            return s
        }

        func characterStyle(_ id: String, _ name: String, priority: Int, gallery: Bool = true,
                            _ configure: (inout DocRun) -> Void) -> DocStyle {
            var s = DocStyle(id: id, name: name, kind: .character)
            s.basedOn = "DefaultParagraphFont"
            s.inGallery = gallery
            s.priority = priority
            s.run.fontFamily = bodyFont
            s.run.fontSize = bodySize
            configure(&s.run)
            return s
        }

        var normal = paragraphStyle("Normal", "Normal", priority: 0, basedOn: nil, next: nil) { _ in }
        normal.isDefault = true

        var defaultFont = DocStyle(id: "DefaultParagraphFont", name: "Default Paragraph Font", kind: .character)
        defaultFont.isDefault = true
        defaultFont.priority = 1
        defaultFont.hidden = true
        defaultFont.run.fontFamily = bodyFont
        defaultFont.run.fontSize = bodySize

        let noSpacing = paragraphStyle("NoSpacing", "No Spacing", priority: 1, next: "NoSpacing") { s in
            s.paragraph.spaceAfter = 0
            s.paragraph.lineHeightMultiple = 1
        }

        func headingStyle(_ level: Int, size: Double, color: String, before: Double, after: Double,
                          italic: Bool = false) -> DocStyle {
            paragraphStyle("Heading\(level)", "heading \(level)", priority: 9, gallery: level <= 3) { s in
                s.headingLevel = level
                s.paragraph.spaceBefore = before
                s.paragraph.spaceAfter = after
                s.paragraph.keepWithNext = true
                s.paragraph.keepLinesTogether = true
                s.paragraph.lineHeightMultiple = 1.08
                s.run.fontFamily = heading
                s.run.fontSize = size
                s.run.colorHex = color
                s.run.italic = italic
            }
        }
        // Sizes follow Word relative to an 11 pt Normal, scaled to the user's body size.
        let k = bodySize / 11
        func pt(_ v: Double) -> Double { (v * k * 2).rounded() / 2 }

        let h1 = headingStyle(1, size: pt(16), color: accent, before: 12, after: 0)
        let h2 = headingStyle(2, size: pt(13), color: accent, before: 2, after: 0)
        let h3 = headingStyle(3, size: pt(12), color: accentDark, before: 2, after: 0)
        let h4 = headingStyle(4, size: pt(11), color: accent, before: 2, after: 0, italic: true)
        let h5 = headingStyle(5, size: pt(11), color: accent, before: 2, after: 0)
        let h6 = headingStyle(6, size: pt(11), color: accentDark, before: 2, after: 0)

        let title = paragraphStyle("Title", "Title", priority: 10) { s in
            s.paragraph.spaceAfter = 0
            s.paragraph.lineHeightMultiple = 1
            s.paragraph.contextualSpacing = true
            s.run.fontFamily = heading
            s.run.fontSize = pt(28)
            s.run.characterSpacing = -0.5
        }
        let subtitle = paragraphStyle("Subtitle", "Subtitle", priority: 11) { s in
            s.run.colorHex = "5A5A5A"
            s.run.characterSpacing = 0.75
        }
        let subtleEmphasis = characterStyle("SubtleEmphasis", "Subtle Emphasis", priority: 19) { r in
            r.italic = true
            r.colorHex = "404040"
        }
        let emphasis = characterStyle("Emphasis", "Emphasis", priority: 20) { r in r.italic = true }
        let intenseEmphasis = characterStyle("IntenseEmphasis", "Intense Emphasis", priority: 21) { r in
            r.italic = true
            r.colorHex = accentBright
        }
        let strong = characterStyle("Strong", "Strong", priority: 22) { r in r.bold = true }
        let quote = paragraphStyle("Quote", "Quote", priority: 29) { s in
            s.paragraph.spaceBefore = 10
            s.paragraph.alignment = .center
            s.paragraph.startIndent = 43.2
            s.paragraph.endIndent = 43.2
            s.run.italic = true
            s.run.colorHex = "404040"
        }
        let intenseQuote = paragraphStyle("IntenseQuote", "Intense Quote", priority: 30) { s in
            s.paragraph.spaceBefore = 18
            s.paragraph.spaceAfter = 18
            s.paragraph.alignment = .center
            s.paragraph.startIndent = 43.2
            s.paragraph.endIndent = 43.2
            s.run.italic = true
            s.run.colorHex = accentBright
        }
        let listParagraph = paragraphStyle("ListParagraph", "List Paragraph", priority: 34) { s in
            s.paragraph.startIndent = 36
            s.paragraph.contextualSpacing = true
        }
        let hyperlink = characterStyle("Hyperlink", "Hyperlink", priority: 99, gallery: false) { r in
            r.colorHex = "0563C1"
            r.underline = true
        }
        let header = paragraphStyle("Header", "header", priority: 99, gallery: false, next: "Header") { s in
            s.paragraph.spaceAfter = 0
            s.paragraph.lineHeightMultiple = 1
            s.paragraph.tabStops = [DocTabStop(position: 234, kind: .center), DocTabStop(position: 468, kind: .end)]
        }
        var footer = header
        footer.id = "Footer"
        footer.name = "footer"
        footer.next = "Footer"
        let footnoteText = paragraphStyle("FootnoteText", "footnote text", priority: 99, gallery: false) { s in
            s.paragraph.spaceAfter = 0
            s.paragraph.lineHeightMultiple = 1
            s.run.fontSize = pt(10)
        }

        return [normal, defaultFont, noSpacing, h1, h2, h3, h4, h5, h6, title, subtitle, subtleEmphasis, emphasis,
                intenseEmphasis, strong, quote, intenseQuote, listParagraph, hyperlink, header, footer, footnoteText]
    }

    /// Ids of styles from older Ktav versions mapped to Word's ids.
    public static let legacyIds: [String: String] = ["Code": "NoSpacing"]

    /// The styles shown in the gallery, in order: gallery styles first by priority, as Word does.
    public static func gallery(_ styles: [DocStyle]) -> [DocStyle] {
        let visible = styles.filter { $0.inGallery && !$0.hidden && $0.kind != .table }
        return visible.sorted { a, b in
            let ia = galleryOrder.firstIndex(of: a.id) ?? Int.max
            let ib = galleryOrder.firstIndex(of: b.id) ?? Int.max
            if ia != ib { return ia < ib }
            if a.priority != b.priority { return a.priority < b.priority }
            return a.displayName < b.displayName
        }
    }
}

extension Array where Element == DocStyle {
    /// Style by id (exact match).
    public func style(id: String?) -> DocStyle? {
        guard let id else { return nil }
        return first { $0.id == id }
    }

    /// The default paragraph style ("Normal").
    public var normal: DocStyle? { first { $0.kind == .paragraph && $0.isDefault } ?? style(id: "Normal") }

    /// The paragraph style for a heading level (1…9).
    public func heading(_ level: Int) -> DocStyle? {
        first { $0.kind == .paragraph && $0.headingLevel == level }
    }
}
