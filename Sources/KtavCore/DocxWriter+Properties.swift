import Foundation

// MARK: - Paragraph and run properties
//
// Paragraphs and runs in the model are fully resolved. The writer emits only what differs from
// the formatting they inherit from their styles, in ECMA-376 schema order:
//
// pPr: pStyle, keepNext, keepLines, pageBreakBefore, numPr, pBdr, shd, tabs, bidi, spacing, ind,
//      contextualSpacing, jc, outlineLvl, rPr, sectPr
// rPr: rStyle, rFonts, b, bCs, i, iCs, caps, smallCaps, strike, dstrike, vanish, color, spacing, sz,
//      szCs, highlight, u, shd, vertAlign, rtl, lang

extension DocxWriter {

    enum UnderlineKind: String { case none, single, double }

    static func underline(_ r: DocRun) -> UnderlineKind {
        r.doubleUnderline ? .double : (r.underline ? .single : .none)
    }

    struct RunOptions {
        /// `w:rStyle`.
        var characterStyle: String?
        /// The character style was implied by the content (Hyperlink for links, FootnoteReference
        /// for note marks) rather than set on the run: properties the run leaves at their default
        /// value (no colour, no underline, baseline …) are inherited from the style.
        var implicitStyle = false
        /// `w:rtl` (right-to-left script run).
        var rtl = false
        /// `w:lang w:bidi`.
        var bidiLanguage: String?
        /// A `w:rtl` piece without a strong right-to-left character (digits, spaces, punctuation,
        /// tabs and breaks that follow their context): Word formats it with the complex-script
        /// font and size, so these are written equal to the run's shown `fontFamily`/`fontSize`.
        var complexAsShown = false

        init(characterStyle: String? = nil, implicitStyle: Bool = false, rtl: Bool = false, bidiLanguage: String? = nil,
             complexAsShown: Bool = false) {
            self.characterStyle = characterStyle
            self.implicitStyle = implicitStyle
            self.rtl = rtl
            self.bidiLanguage = bidiLanguage
            self.complexAsShown = complexAsShown
        }
    }

    /// `<w:rPr>…</w:rPr>`, or "" when there is nothing to write.
    func runProperties(_ r: DocRun, base: RunBase?, _ o: RunOptions = RunOptions()) -> String {
        let c = runPropertyElements(r, base: base, o)
        return c.isEmpty ? "" : "<w:rPr>\(c)</w:rPr>"
    }

    /// The children of `w:rPr` for `r`, relative to `base` (nil = absolute: every set property).
    func runPropertyElements(_ r: DocRun, base: RunBase?, _ o: RunOptions = RunOptions()) -> String {
        var x = ""
        let implicit = o.implicitStyle
        if let s = o.characterStyle { x += "<w:rStyle w:val=\"\(Self.esc(s))\"/>" }

        // Fonts: `fontFamily` for Latin/East Asian text, `csFontFamily` (when set, else the same
        // family) for complex scripts.
        let font = Self.nonEmpty(r.fontFamily), csFont = o.complexAsShown ? nil : Self.nonEmpty(r.csFontFamily)
        let baseFont = base?.run.fontFamily, baseCS = Self.nonEmpty(base?.run.csFontFamily) ?? baseFont
        if let font, base == nil || font != baseFont {
            x += Self.rFonts(font, cs: csFont)
        } else if let cs = csFont ?? font, base == nil || cs != baseCS {
            x += "<w:rFonts w:cs=\"\(Self.esc(cs))\"/>"
        }

        func toggle(_ t: Toggle, _ names: [String], _ value: Bool, _ baseValue: Bool?) {
            guard let base, let baseValue else {
                if value { x += names.map { "<w:\($0)/>" }.joined() }
                return
            }
            let forced = base.ambiguous.contains(t)
            guard forced || value != baseValue else { return }
            if !value && implicit && !forced { return }
            x += names.map { value ? "<w:\($0)/>" : "<w:\($0) w:val=\"0\"/>" }.joined()
        }
        toggle(.bold, ["b", "bCs"], r.bold, base?.run.bold)
        toggle(.italic, ["i", "iCs"], r.italic, base?.run.italic)
        toggle(.caps, ["caps"], r.allCaps, base?.run.allCaps)
        toggle(.smallCaps, ["smallCaps"], r.smallCaps, base?.run.smallCaps)
        toggle(.strike, ["strike"], r.strikethrough, base?.run.strikethrough)
        toggle(.dstrike, ["dstrike"], r.doubleStrikethrough, base?.run.doubleStrikethrough)

        // A default value is written only when it overrides an inherited one.
        func writesDefault(_ isDefault: Bool) -> Bool { !(isDefault && (base == nil || implicit)) }

        if r.hidden != (base?.run.hidden ?? false) && writesDefault(!r.hidden) {
            x += r.hidden ? "<w:vanish/>" : "<w:vanish w:val=\"0\"/>"
        }

        let color = Self.hex(r.colorHex), baseColor = base.flatMap { Self.hex($0.run.colorHex) }
        if (base == nil && color != nil) || (base != nil && color != baseColor && writesDefault(color == nil)) {
            x += "<w:color w:val=\"\(color ?? "auto")\"/>"
        }

        let spacing = Self.tw(r.characterSpacing), baseSpacing = base.map { Self.tw($0.run.characterSpacing) } ?? 0
        if spacing != baseSpacing && writesDefault(spacing == 0) { x += "<w:spacing w:val=\"\(spacing)\"/>" }

        // Sizes: `fontSize` (w:sz) and `csFontSize` when set (w:szCs, else the same size).
        let size = r.fontSize.map(Self.halfPoints)
        let csSize = o.complexAsShown ? nil : r.csFontSize.map(Self.halfPoints)
        let baseSize = base?.run.fontSize.map(Self.halfPoints)
        let baseCSSize = base?.run.csFontSize.map(Self.halfPoints) ?? baseSize
        if let size, base == nil || baseSize != size {
            x += "<w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(csSize ?? size)\"/>"
        } else if let cs = csSize ?? size, base == nil || baseCSSize != cs {
            x += "<w:szCs w:val=\"\(cs)\"/>"
        }

        // Highlight: one of Word's 16 colours → w:highlight. Shading (w:shd) is `shadingHex`, or a
        // highlight colour Word cannot name when there is no shading.
        func effective(_ run: DocRun) -> (highlight: String?, shading: String?) {
            let hl = Self.hex(run.highlightHex)
            let named = hl.flatMap { Self.namedHighlights[$0] }
            return (named, Self.hex(run.shadingHex) ?? (named == nil ? hl : nil))
        }
        let mine = effective(r)
        let inherited: (highlight: String?, shading: String?) = base.map { effective($0.run) } ?? (nil, nil)
        var highlight: String?, shading: String?
        if base == nil {
            highlight = mine.highlight
            shading = mine.shading
        } else {
            if mine.highlight != inherited.highlight, mine.highlight != nil || !implicit { highlight = mine.highlight ?? "none" }
            if mine.shading != inherited.shading, mine.shading != nil || !implicit { shading = mine.shading ?? "auto" }
        }
        if let highlight { x += "<w:highlight w:val=\"\(highlight)\"/>" }

        let u = Self.underline(r), baseU = base.map { Self.underline($0.run) } ?? .none
        if u != baseU && writesDefault(u == .none) { x += "<w:u w:val=\"\(u.rawValue)\"/>" }

        if let shading { x += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(shading)\"/>" }

        let va = r.verticalAlign.signum(), baseVA = base.map { $0.run.verticalAlign.signum() } ?? 0
        if va != baseVA && writesDefault(va == 0) {
            x += "<w:vertAlign w:val=\"\(va > 0 ? "superscript" : (va < 0 ? "subscript" : "baseline"))\"/>"
        }
        if o.rtl { x += "<w:rtl/>" }
        if let lang = o.bidiLanguage { x += "<w:lang w:bidi=\"\(Self.esc(lang))\"/>" }
        return x
    }

    // MARK: Paragraph properties

    struct NumberingReference {
        var level: Int
        var numId: Int
        /// The level's definition: its indent is the baseline of the paragraph's `w:ind`.
        var definition: DocListLevel
    }

    struct ParagraphOptions {
        /// `w:pStyle` (nil for the default paragraph style).
        var styleId: String?
        /// Direct numbering: `w:numPr`, and the level's indent is the baseline of `w:ind`.
        var numbering: NumberingReference?
        /// `w:numPr` that does not change the indent baseline: a style's numbering, or numId 0
        /// removing the numbering a paragraph's style would give it.
        var plainNumbering: (level: Int, numId: Int)?
        /// Always state the direction (`w:bidi`) instead of relying on the style.
        var alwaysWriteDirection = false
        /// `w:outlineLvl` (styles: heading level − 1, 9 = body text).
        var outlineLevel: Int?
        /// Complete `<w:rPr>` of the paragraph mark.
        var markProperties = ""
        /// Complete `<w:sectPr>` (a section ends with this paragraph).
        var sectionProperties = ""
    }

    /// The children of `w:pPr` for `p`, relative to `base` (the style's resolved paragraph).
    func paragraphPropertyElements(_ p: DocParagraph, base: DocParagraph, _ o: ParagraphOptions) -> String {
        var x = ""
        if let s = o.styleId { x += "<w:pStyle w:val=\"\(Self.esc(s))\"/>" }
        func onOff(_ name: String, _ value: Bool, _ baseValue: Bool) {
            if value != baseValue { x += value ? "<w:\(name)/>" : "<w:\(name) w:val=\"0\"/>" }
        }
        onOff("keepNext", p.keepWithNext, base.keepWithNext)
        onOff("keepLines", p.keepLinesTogether, base.keepLinesTogether)
        onOff("pageBreakBefore", p.pageBreakBefore, base.pageBreakBefore)
        if let n = o.numbering {
            x += "<w:numPr><w:ilvl w:val=\"\(n.level)\"/><w:numId w:val=\"\(n.numId)\"/></w:numPr>"
        } else if let n = o.plainNumbering {
            x += "<w:numPr><w:ilvl w:val=\"\(n.level)\"/><w:numId w:val=\"\(n.numId)\"/></w:numPr>"
        }
        x += bordersElement("pBdr", p.borders, base: base.borders, sides: [("top", \.top), ("left", \.start),
                            ("bottom", \.bottom), ("right", \.end), ("between", \.between)])
        let shading = Self.hex(p.shadingHex)
        if shading != Self.hex(base.shadingHex) {
            x += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(shading ?? "auto")\"/>"
        }
        x += tabsElement(p.tabStops, base: base.tabStops)
        if o.alwaysWriteDirection {
            if p.isRTL { x += "<w:bidi/>" } else if base.isRTL { x += "<w:bidi w:val=\"0\"/>" }
        } else {
            onOff("bidi", p.isRTL, base.isRTL)
        }
        x += spacingElement(p, base: base)

        // Indents. A list level's indent replaces the style's start and first-line indents.
        let baseStart = o.numbering.map { $0.definition.indent } ?? base.startIndent
        let baseFirst = o.numbering.map { -$0.definition.hanging } ?? base.firstLineIndent
        var ind = ""
        if Self.tw(p.startIndent) != Self.tw(baseStart) { ind += " w:left=\"\(Self.tw(p.startIndent))\"" }
        if Self.tw(p.endIndent) != Self.tw(base.endIndent) { ind += " w:right=\"\(Self.tw(p.endIndent))\"" }
        let first = Self.tw(p.firstLineIndent)
        if first != Self.tw(baseFirst) {
            ind += first < 0 ? " w:hanging=\"\(-first)\"" : " w:firstLine=\"\(first)\""
        }
        if !ind.isEmpty { x += "<w:ind\(ind)/>" }

        onOff("contextualSpacing", p.contextualSpacing, base.contextualSpacing)
        if Self.jc(p.alignment) != Self.jc(base.alignment) { x += "<w:jc w:val=\"\(Self.jc(p.alignment))\"/>" }
        if let level = o.outlineLevel { x += "<w:outlineLvl w:val=\"\(level)\"/>" }
        x += o.markProperties
        x += o.sectionProperties
        return x
    }

    // MARK: Borders

    /// The attributes of a border line.
    static func borderAttributes(_ b: DocBorder) -> String {
        var style = b.style.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if style.isEmpty || style.lowercased() == "nil" || style.lowercased() == "none" { style = "single" }
        let size = clampedInt(b.width * 8, 2, 96)
        let space = clampedInt(b.space, 0, 31)
        return "w:val=\"\(style)\" w:sz=\"\(size)\" w:space=\"\(space)\" w:color=\"\(hex(b.colorHex) ?? "auto")\""
    }

    /// `<w:name …/>` for a border, `w:val="nil"` for none.
    static func borderElement(_ name: String, _ b: DocBorder?) -> String {
        guard let b else { return "<w:\(name) w:val=\"nil\"/>" }
        return "<w:\(name) \(borderAttributes(b))/>"
    }

    /// A borders element (`w:pBdr`, `w:tcBorders` …) relative to `base`: the sides of `borders`, and
    /// `w:val="nil"` for the sides only `base` has. "" when they are equal.
    func bordersElement(_ element: String, _ borders: DocBorders?, base: DocBorders?,
                        sides: [(String, KeyPath<DocBorders, DocBorder?>)]) -> String {
        let mine = borders ?? DocBorders(), inherited = base ?? DocBorders()
        guard sides.contains(where: { mine[keyPath: $0.1] != inherited[keyPath: $0.1] }) else { return "" }
        var x = ""
        for (name, kp) in sides {
            if let b = mine[keyPath: kp] { x += Self.borderElement(name, b) }
            else if inherited[keyPath: kp] != nil { x += Self.borderElement(name, nil) }
        }
        return x.isEmpty ? "" : "<w:\(element)>\(x)</w:\(element)>"
    }

    /// Logical `w:jc` value ("left" = start, also in right-to-left paragraphs).
    static func jc(_ a: DocAlignment) -> String {
        switch a {
        case .natural, .start: return "left"
        case .end: return "right"
        case .center: return "center"
        case .justify: return "both"
        }
    }

    /// `w:line` / `w:lineRule` of a paragraph.
    static func lineSpacing(_ p: DocParagraph) -> (line: Int, rule: String) {
        switch p.lineSpacingRule {
        case .exact where p.lineSpacingPoints > 0:
            return (clampedInt(p.lineSpacingPoints * 20, 20, 31680), "exact")
        case .atLeast where p.lineSpacingPoints > 0:
            return (clampedInt(p.lineSpacingPoints * 20, 20, 31680), "atLeast")
        default:
            let m = p.lineHeightMultiple > 0 && p.lineHeightMultiple.isFinite ? p.lineHeightMultiple : 1
            return (clampedInt(240 * m, 12, 31680), "auto")
        }
    }

    /// `w:spacing` with the attributes that differ from `base` (all of them when base is nil).
    func spacingElement(_ p: DocParagraph, base: DocParagraph?) -> String {
        var attrs = ""
        let before = max(0, Self.tw(p.spaceBefore)), after = max(0, Self.tw(p.spaceAfter))
        if let base {
            if before != max(0, Self.tw(base.spaceBefore)) { attrs += " w:before=\"\(before)\"" }
            if after != max(0, Self.tw(base.spaceAfter)) { attrs += " w:after=\"\(after)\"" }
        } else {
            attrs += " w:before=\"\(before)\" w:after=\"\(after)\""
        }
        let line = Self.lineSpacing(p)
        if base.map({ Self.lineSpacing($0) != line }) ?? true {
            attrs += " w:line=\"\(line.line)\" w:lineRule=\"\(line.rule)\""
        }
        return attrs.isEmpty ? "" : "<w:spacing\(attrs)/>"
    }

    /// `w:tabs`: the paragraph's tab stops that the style lacks, and `clear` entries for the
    /// style's tab stops the paragraph removes.
    func tabsElement(_ tabs: [DocTabStop], base: [DocTabStop]) -> String {
        guard tabs != base else { return "" }
        func pos(_ t: DocTabStop) -> Int { Self.tw(t.position) }
        func same(_ a: DocTabStop, _ b: DocTabStop) -> Bool { pos(a) == pos(b) && a.kind == b.kind && a.leader == b.leader }
        var entries: [(Int, String)] = []
        for b in base where !tabs.contains(where: { pos($0) == pos(b) }) {
            entries.append((pos(b), "<w:tab w:val=\"clear\" w:pos=\"\(pos(b))\"/>"))
        }
        var written: Set<Int> = []
        for t in tabs where !base.contains(where: { same($0, t) }) && !written.contains(pos(t)) {
            written.insert(pos(t))
            let val: String
            switch t.kind {
            case .start: val = "left"
            case .end: val = "right"
            case .center: val = "center"
            case .decimal: val = "decimal"
            }
            let leader = t.leader == .none ? "" : " w:leader=\"\(t.leader.rawValue)\""
            entries.append((pos(t), "<w:tab w:val=\"\(val)\"\(leader) w:pos=\"\(pos(t))\"/>"))
        }
        guard !entries.isEmpty else { return "" }
        return "<w:tabs>" + entries.sorted { $0.0 < $1.0 }.map { $0.1 }.joined() + "</w:tabs>"
    }
}
