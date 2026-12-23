import AppKit
import KtavCore

/// Converts formatting between the platform-neutral model (`DocParagraph`, `DocRun`) and the
/// editor's AppKit attributes. Used by the .docx importer (model → editor), by `DocModelBuilder`
/// (editor → model, for saving) and when applying styles.
///
/// Conventions
/// * Indents are logical. `headIndent` = start indent, `firstLineHeadIndent` = start + first-line
///   indent, `tailIndent` = −end indent (AppKit measures a negative tail from the trailing margin).
/// * List paragraphs: the marker is drawn by `KtavLayoutManager` in the hanging indent, so the
///   first line's text starts at the start indent like the other lines
///   (`firstLineHeadIndent == headIndent`), unless the hanging indent is too small for the marker.
///   The hanging amount itself comes from the list level (`DocListLevel.hanging`).
/// * Superscript/subscript: `.superscript` = ±1 and the font is shown at `scriptScale` of the
///   document size, which is kept in `KtavRunExtras.scriptNominalSize`.
enum AttributeMapping {

    static let scriptScale: CGFloat = 0.65

    // MARK: - Fonts

    /// The family Ktav uses on screen for `family`: itself when installed, else a look-alike.
    static func displayFamily(for family: String) -> String {
        if TextDefaults.installedFamilies.contains(family) { return family }
        return FontSubstitution.resolve(family, isAvailable: { TextDefaults.installedFamilies.contains($0) }) ?? family
    }

    /// A font for Word-style properties. Returns the alias when the family had to be substituted.
    static func font(family requested: String, size: Double, bold: Bool, italic: Bool,
                     smallCaps: Bool = false) -> (font: NSFont, alias: KtavFontAlias?) {
        let fm = NSFontManager.shared
        let family = displayFamily(for: requested)
        let pointSize = CGFloat(max(1, size))
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        var font = fm.font(withFamily: family, traits: traits, weight: bold ? 9 : 5, size: pointSize)
        if font == nil {
            // The family lacks this face (e.g. no italic): take its regular face and convert.
            font = fm.font(withFamily: family, traits: [], weight: 5, size: pointSize).map { base -> NSFont in
                var f = base
                if bold { f = fm.convert(f, toHaveTrait: .boldFontMask) }
                if italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
                return f
            }
        }
        var result = font ?? NSFont.systemFont(ofSize: pointSize, weight: bold ? .bold : .regular)
        if smallCaps { result = smallCapsFont(result) }
        let alias = family.caseInsensitiveCompare(requested) == .orderedSame
            ? nil : KtavFontAlias(original: requested, substitute: result.familyName ?? family)
        return (result, alias)
    }

    /// Small caps through the OpenType/AAT feature (lower case → small caps), when the font has it.
    static func smallCapsFont(_ font: NSFont) -> NSFont {
        let feature: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: 37, .selectorIdentifier: 1]
        let d = font.fontDescriptor.addingAttributes([.featureSettings: [feature]])
        return NSFont(descriptor: d, size: font.pointSize) ?? font
    }

    /// The family to save for a font: the original name when the run shows a substitute.
    static func savedFamily(of font: NSFont, alias: KtavFontAlias?) -> String {
        var family = font.familyName ?? "Arial"
        if family.hasPrefix(".") { family = "Helvetica Neue" }   // the system UI font
        if let alias, alias.substitute == family { return alias.original }
        return family
    }

    // MARK: - Model → editor

    /// Character attributes for a run. `defaults` supplies family/size when the run has none
    /// (normally the paragraph style's run).
    static func runAttributes(_ r: DocRun, defaults: DocRun? = nil) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [:]
        let family = r.fontFamily ?? defaults?.fontFamily ?? KtavSettings.shared.defaultFontFamily
        let nominal = r.fontSize ?? defaults?.fontSize ?? KtavSettings.shared.defaultFontSize
        let shown = r.verticalAlign != 0 ? nominal * Double(scriptScale) : nominal
        let (font, alias) = font(family: family, size: shown, bold: r.bold, italic: r.italic, smallCaps: r.smallCaps)
        a[.font] = font
        if let alias { a[.ktavFontAlias] = alias }
        if r.italic || r.bold {
            // The family has no italic (or bold) face (Arial Hebrew, Corsiva Hebrew…): slant or
            // embolden the regular face, so the property shows and is saved again (`run(from:)`).
            let traits = NSFontManager.shared.traits(of: font)
            if r.italic && !traits.contains(.italicFontMask) { a[.obliqueness] = syntheticObliqueness }
            if r.bold && !traits.contains(.boldFontMask) { a[.strokeWidth] = syntheticBoldStroke }
        }
        a[.foregroundColor] = r.colorHex.flatMap { NSColor(hex: $0) } ?? NSColor.black
        if r.doubleUnderline {
            a[.underlineStyle] = NSUnderlineStyle.double.rawValue
        } else if r.underline {
            a[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if r.doubleStrikethrough {
            a[.strikethroughStyle] = NSUnderlineStyle.double.rawValue
        } else if r.strikethrough {
            a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        // Highlight wins over shading on screen (as in Word); both are kept apart for saving.
        if let h = r.highlightHex, let c = NSColor(hex: h) {
            a[.backgroundColor] = c
        } else if let h = r.shadingHex, let c = NSColor(hex: h) {
            a[.backgroundColor] = c
        }
        if r.verticalAlign != 0 { a[.superscript] = r.verticalAlign > 0 ? 1 : -1 }
        if r.characterSpacing != 0 { a[.kern] = CGFloat(r.characterSpacing) }
        if let s = r.styleId { a[.ktavCharacterStyle] = s }
        if let anchor = r.anchor {
            a[.ktavAnchor] = anchor
            a[.link] = "#" + anchor
        } else if let link = r.link {
            a[.link] = URL(string: link) ?? link
        }
        if let f = r.complexField { a[.ktavComplexField] = KtavComplexFieldAttribute(f) }
        let shading = r.shadingHex.flatMap { HexColor(hex: $0)?.hex }
        let extras = KtavRunExtras(allCaps: r.allCaps, smallCaps: r.smallCaps, doubleStrikethrough: r.doubleStrikethrough,
                                   scriptNominalSize: r.verticalAlign != 0 ? nominal : nil, hidden: r.hidden,
                                   csFontFamily: r.csFontFamily.flatMap { $0.isEmpty ? nil : $0 },
                                   csFontSize: r.csFontSize.flatMap { $0 > 0 && $0 < 1640 ? $0 : nil },
                                   shadingHex: shading)
        if !extras.isEmpty { a[.ktavRunExtras] = extras }
        return a
    }

    /// `.obliqueness` / `.strokeWidth` that stand in for a missing italic / bold face.
    static let syntheticObliqueness: CGFloat = 0.2
    static let syntheticBoldStroke: CGFloat = -3

    /// Option key of an `NSTextTab` holding its Word leader (`DocTabStop.Leader.rawValue`: "dot",
    /// "hyphen", "underscore"; absent = none). Shared contract with `KtavLayoutManager`, which
    /// draws the leaders.
    static let tabLeaderOption = NSTextTab.OptionKey(rawValue: "KtavTabLeader")

    /// The twips key of a tab location (`KtavParagraphExtras.tabOriginalPositions`).
    static func tabKey(_ location: CGFloat) -> Int {
        let tw = Double(location) * 20
        return tw.isFinite ? Int(max(-1_000_000, min(1_000_000, tw)).rounded()) : 0
    }

    /// The NSParagraphStyle for a paragraph.
    /// - Parameters:
    ///   - headingLevel: outline level of the paragraph's style (0 = body text).
    ///   - listMarkerWidth: width of the list marker in points, for list paragraphs whose hanging
    ///     indent is too narrow to hold it.
    static func paragraphStyle(_ p: DocParagraph, headingLevel: Int = 0, listMarkerWidth: CGFloat? = nil) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.baseWritingDirection = p.isRTL ? .rightToLeft : .leftToRight
        ps.alignment = textAlignment(p.alignment, isRTL: p.isRTL)
        ps.paragraphSpacingBefore = CGFloat(max(0, p.spaceBefore))
        ps.paragraphSpacing = CGFloat(max(0, p.spaceAfter))
        switch p.lineSpacingRule {
        case .multiple:
            let m = p.lineHeightMultiple > 0 ? p.lineHeightMultiple : 1
            ps.lineHeightMultiple = abs(m - 1) < 0.001 ? 0 : CGFloat(m)
        case .exact:
            ps.minimumLineHeight = CGFloat(max(1, p.lineSpacingPoints))
            ps.maximumLineHeight = CGFloat(max(1, p.lineSpacingPoints))
        case .atLeast:
            ps.minimumLineHeight = CGFloat(max(0, p.lineSpacingPoints))
        }
        let start = CGFloat(max(0, p.startIndent))
        ps.headIndent = start
        if p.list != nil {
            var first = start
            if let w = listMarkerWidth {
                let hanging = CGFloat(max(0, -p.firstLineIndent))
                let markerStart = start - hanging
                first = max(start, markerStart + w + 6)
            }
            ps.firstLineHeadIndent = first
        } else {
            ps.firstLineHeadIndent = max(0, start + CGFloat(p.firstLineIndent))
        }
        ps.tailIndent = p.endIndent > 0 ? -CGFloat(p.endIndent) : 0
        ps.defaultTabInterval = 36
        ps.tabStops = p.tabStops.map { textTab($0, isRTL: p.isRTL) }
        ps.headerLevel = max(0, min(6, headingLevel))
        return ps
    }

    static func textAlignment(_ a: DocAlignment, isRTL: Bool) -> NSTextAlignment {
        switch a {
        case .natural, .start: return .natural
        case .end: return isRTL ? .left : .right
        case .center: return .center
        case .justify: return .justified
        }
    }

    static func textTab(_ t: DocTabStop, isRTL: Bool) -> NSTextTab {
        let location = CGFloat(max(0, t.position))
        var options: [NSTextTab.OptionKey: Any] = [:]
        if t.leader != .none { options[tabLeaderOption] = t.leader.rawValue }
        switch t.kind {
        case .start: return NSTextTab(textAlignment: .natural, location: location, options: options)
        case .end: return NSTextTab(textAlignment: isRTL ? .left : .right, location: location, options: options)
        case .center: return NSTextTab(textAlignment: .center, location: location, options: options)
        case .decimal:
            options[.columnTerminators] = NSTextTab.columnTerminators(for: Locale.current)
            return NSTextTab(textAlignment: isRTL ? .left : .right, location: location, options: options)
        }
    }

    /// Paragraph-level attributes (paragraph style, style id, list, extras) for a paragraph.
    /// - Parameters:
    ///   - listAttribute: a shared `.ktavList` value for the paragraph's list and level (one
    ///     object per list level keeps equality checks cheap); made from `list` when nil.
    ///   - tabOriginalPositions: tab stops shown elsewhere than in the file (see `KtavParagraphExtras`).
    static func paragraphAttributes(_ p: DocParagraph, list: DocList?, headingLevel: Int = 0,
                                    listMarkerWidth: CGFloat? = nil, listAttribute: KtavListAttribute? = nil,
                                    tabOriginalPositions: [Int: Double] = [:]) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [:]
        a[.paragraphStyle] = paragraphStyle(p, headingLevel: headingLevel, listMarkerWidth: listMarkerWidth)
        if let id = p.styleId { a[.ktavStyle] = id }
        if let ref = p.list, let list {
            if let shared = listAttribute, shared.level == ref.level, shared.list.id == list.id {
                a[.ktavList] = shared
            } else {
                a[.ktavList] = KtavListAttribute(list: list, level: ref.level)
            }
        }
        let level = p.list.flatMap { ref in list?.level(ref.level) }
        let extras = KtavParagraphExtras(p, level: level, tabOriginalPositions: tabOriginalPositions)
        if !extras.isEmpty { a[.ktavParagraphExtras] = extras }
        return a
    }

    // MARK: - Editor → model

    /// Paragraph properties from the attributes at the paragraph's first character. `runs` is
    /// left empty. `contentWidth` resolves positive (absolute) tail indents.
    static func paragraph(from attrs: [NSAttributedString.Key: Any], plainText: String, contentWidth: Double) -> DocParagraph {
        var p = DocParagraph()
        let ps = attrs[.paragraphStyle] as? NSParagraphStyle

        switch ps?.baseWritingDirection ?? .natural {
        case .rightToLeft: p.isRTL = true
        case .leftToRight: p.isRTL = false
        default:
            switch BidiDetector.firstStrongDirection(plainText) {
            case .rightToLeft: p.isRTL = true
            case .leftToRight: p.isRTL = false
            case .neutral: p.isRTL = TextDefaults.defaultWritingDirection == .rightToLeft
                || (TextDefaults.defaultWritingDirection == .natural
                    && NSParagraphStyle.defaultWritingDirection(forLanguage: nil) == .rightToLeft)
            }
        }

        // Style ids are kept as they are; `DocModelBuilder` maps ids of old Ktav files
        // (`WordStyles.legacyIds`) only when the document has no such style.
        if let id = attrs[.ktavStyle] as? String { p.styleId = id }
        if let list = attrs[.ktavList] as? KtavListAttribute { p.list = list.ref }
        let extras = attrs[.ktavParagraphExtras] as? KtavParagraphExtras
        extras?.apply(to: &p)

        guard let ps else {
            p.spaceAfter = 8
            p.lineHeightMultiple = 1.08
            return p
        }
        switch ps.alignment {
        // Alignment at the paragraph's own start edge is written as "natural" (no w:jc).
        case .left: p.alignment = p.isRTL ? .end : .natural
        case .right: p.alignment = p.isRTL ? .natural : .end
        case .center: p.alignment = .center
        case .justified: p.alignment = .justify
        default: p.alignment = .natural
        }
        p.spaceBefore = Double(ps.paragraphSpacingBefore)
        p.spaceAfter = Double(ps.paragraphSpacing)
        if ps.minimumLineHeight > 0, ps.maximumLineHeight == ps.minimumLineHeight {
            p.lineSpacingRule = .exact
            p.lineSpacingPoints = Double(ps.minimumLineHeight)
        } else if ps.minimumLineHeight > 0 {
            p.lineSpacingRule = .atLeast
            p.lineSpacingPoints = Double(ps.minimumLineHeight)
        } else {
            p.lineHeightMultiple = ps.lineHeightMultiple > 0 ? Double(ps.lineHeightMultiple) : 1
        }
        p.startIndent = Double(ps.headIndent)
        if let list = attrs[.ktavList] as? KtavListAttribute {
            // The level's hanging indent, unless the paragraph had its own for this level and indent.
            if let own = extras?.listIndent, own.level == list.level, abs(own.startIndent - p.startIndent) < 0.01 {
                p.firstLineIndent = own.firstLineIndent
            } else {
                p.firstLineIndent = -list.levelDefinition.hanging
            }
        } else {
            p.firstLineIndent = Double(ps.firstLineHeadIndent - ps.headIndent)
        }
        if ps.tailIndent < 0 { p.endIndent = Double(-ps.tailIndent) }
        else if ps.tailIndent > 0 { p.endIndent = max(0, contentWidth - Double(ps.tailIndent)) }
        if let o = extras?.originalIndents {
            // Negative indents are shown as 0; the file's values are saved while those still show.
            if let start = o.start, abs(Double(ps.headIndent) - o.shownHead) < 0.01,
               abs(Double(ps.firstLineHeadIndent) - o.shownFirst) < 0.01 {
                p.startIndent = start
                if let first = o.firstLine, p.list == nil { p.firstLineIndent = first }
            }
            if let end = o.end, ps.tailIndent == 0 { p.endIndent = end }
        }
        if !ps.tabStops.isEmpty && ps.tabStops != NSParagraphStyle.default.tabStops {
            let originals = extras?.tabOriginalPositions ?? [:]
            p.tabStops = ps.tabStops.map { tab -> DocTabStop in
                let kind: DocTabStop.Kind
                if tab.options[.columnTerminators] != nil {
                    kind = .decimal
                } else {
                    switch tab.alignment {
                    case .center: kind = .center
                    case .right: kind = p.isRTL ? .start : .end
                    case .left: kind = p.isRTL ? .end : .start
                    default: kind = .start
                    }
                }
                let leader = (tab.options[tabLeaderOption] as? String).flatMap(DocTabStop.Leader.init(rawValue:)) ?? .none
                // A stop pulled in to the margin is saved at the file's position.
                let position = originals.isEmpty ? Double(tab.location) : (originals[tabKey(tab.location)] ?? Double(tab.location))
                return DocTabStop(position: position, kind: kind, leader: leader)
            }
        }
        return p
    }

    /// Character properties from attributes (content is left as an empty text).
    static func run(from attrs: [NSAttributedString.Key: Any]) -> DocRun {
        var run = DocRun("")
        let extras = attrs[.ktavRunExtras] as? KtavRunExtras
        if let f = attrs[.font] as? NSFont {
            run.fontFamily = savedFamily(of: f, alias: attrs[.ktavFontAlias] as? KtavFontAlias)
            run.fontSize = Double(f.pointSize)
            let traits = NSFontManager.shared.traits(of: f)
            // A synthetic face (no italic/bold in the family) counts as the real one.
            run.bold = traits.contains(.boldFontMask) || Self.number(attrs[.strokeWidth]) < -0.5
            run.italic = traits.contains(.italicFontMask) || Self.number(attrs[.obliqueness]) > 0.05
        }
        if let u = attrs[.underlineStyle] as? Int, u != 0 {
            let style = NSUnderlineStyle(rawValue: u)
            if style.contains(.double) { run.doubleUnderline = true } else { run.underline = true }
        }
        if let s = attrs[.strikethroughStyle] as? Int, s != 0 {
            if NSUnderlineStyle(rawValue: s).contains(.double) || extras?.doubleStrikethrough == true {
                run.doubleStrikethrough = true
            } else {
                run.strikethrough = true
            }
        }
        if let c = attrs[.foregroundColor] as? NSColor, let hex = c.hexString,
           let rgb = HexColor(hex: hex), !rgb.isNearBlack {
            run.colorHex = hex
        }
        if let c = attrs[.backgroundColor] as? NSColor, let hex = c.hexString {
            let visible = HexColor(hex: hex).map { !$0.isNearWhite } ?? false
            if let shading = extras?.shadingHex {
                // The run's shading: saved as shading while the background still shows it; a
                // different colour is a highlight over the shading.
                run.shadingHex = shading
                if visible && hex.caseInsensitiveCompare(shading) != .orderedSame { run.highlightHex = hex }
            } else if visible {
                run.highlightHex = hex
            }
        }
        // Without a background the shading was removed too (No Color).
        if let s = attrs[.superscript] as? Int, s != 0 {
            run.verticalAlign = s > 0 ? 1 : -1
            if let nominal = extras?.scriptNominalSize { run.fontSize = nominal }
        } else if let b = attrs[.baselineOffset] as? Double, abs(b) > 0.5 {
            run.verticalAlign = b > 0 ? 1 : -1
        }
        if let k = attrs[.kern] as? CGFloat, abs(k) > 0.01 { run.characterSpacing = Double(k) }
        else if let k = attrs[.kern] as? Double, abs(k) > 0.01 { run.characterSpacing = k }
        if let extras {
            run.allCaps = extras.allCaps
            run.smallCaps = extras.smallCaps
            run.hidden = extras.hidden
            run.csFontFamily = extras.csFontFamily
            run.csFontSize = extras.csFontSize
        }
        if let s = attrs[.ktavCharacterStyle] as? String { run.styleId = s }
        if let anchor = attrs[.ktavAnchor] as? String {
            run.anchor = anchor
        } else if let link = attrs[.link] {
            if let url = link as? URL {
                run.link = url.absoluteString
            } else if let s = link as? String {
                // Links typed as plain text may contain spaces or Hebrew: percent-encode those.
                if URL(string: s) == nil,
                   let encoded = s.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn: "#%"))) {
                    run.link = encoded
                } else {
                    run.link = s
                }
            }
        }
        run.complexField = (attrs[.ktavComplexField] as? KtavComplexFieldAttribute)?.field
        return run
    }

    /// A numeric attribute value (NSNumber, CGFloat or Double) as a Double; 0 when absent.
    static func number(_ value: Any?) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        if let d = value as? CGFloat { return Double(d) }
        if let d = value as? Double { return d }
        return 0
    }
}
