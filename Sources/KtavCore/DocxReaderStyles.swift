import Foundation

/// Converts resolved partial properties into model values.
struct DocxFormatter {
    var theme: DocxTheme

    /// Word's fallbacks when nothing at all is specified.
    static let fallbackFont = "Times New Roman"
    static let fallbackSize: Double = 10

    func font(_ ref: DocxFontRef?) -> String? {
        switch ref {
        case .name(let n)?:
            let t = n.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        case .theme(let t)?:
            return theme.font(t)
        case nil:
            return nil
        }
    }

    func latinFont(_ r: DocxRPr) -> String {
        font(r.ascii) ?? font(r.hAnsi) ?? font(r.cs) ?? Self.fallbackFont
    }

    func complexFont(_ r: DocxRPr) -> String {
        font(r.cs) ?? font(r.ascii) ?? font(r.hAnsi) ?? Self.fallbackFont
    }

    /// Run formatting for text of one script.
    /// - Parameter complex: right-to-left (complex-script) text, which Word formats with the `cs`
    ///   font, `szCs`, `bCs` and `iCs`. For left-to-right text the complex-script font and size
    ///   are kept in `csFontFamily` / `csFontSize` when they differ.
    func run(_ r: DocxRPr, complex: Bool, eastAsian: Bool = false) -> DocRun {
        var d = DocRun("")
        if complex {
            d.fontFamily = complexFont(r)
            d.fontSize = r.sizeCS ?? r.size ?? Self.fallbackSize
            d.bold = r.boldCS ?? false
            d.italic = r.italicCS ?? false
        } else {
            d.fontFamily = (eastAsian ? font(r.eastAsia) : nil) ?? latinFont(r)
            d.fontSize = r.size ?? Self.fallbackSize
            d.bold = r.bold ?? false
            d.italic = r.italic ?? false
            let csFont = complexFont(r)
            if csFont != d.fontFamily { d.csFontFamily = csFont }
            let csSize = r.sizeCS ?? r.size ?? Self.fallbackSize
            if csSize != d.fontSize { d.csFontSize = csSize }
        }
        switch r.underline {
        case .single?: d.underline = true
        case .double?: d.doubleUnderline = true
        default: break
        }
        if r.dstrike == true { d.doubleStrikethrough = true } else if r.strike == true { d.strikethrough = true }
        if let c = r.color, !c.isEmpty { d.colorHex = c }
        if let h = r.highlight, !h.isEmpty { d.highlightHex = h }
        if let s = r.shading, !s.isEmpty { d.shadingHex = s }
        d.hidden = r.vanish ?? false
        d.verticalAlign = r.vertAlign ?? 0
        d.allCaps = r.caps ?? false
        d.smallCaps = r.smallCaps ?? false
        d.characterSpacing = r.spacing ?? 0
        d.styleId = r.styleId
        return d
    }

    /// Applies resolved paragraph properties to a model paragraph.
    func apply(_ p: DocxPPr, to d: inout DocParagraph) {
        let rtl = p.bidi ?? false
        d.isRTL = rtl
        switch (p.jc ?? "").lowercased() {
        case "center": d.alignment = .center
        case "right", "end": d.alignment = .end
        case "both", "distribute", "lowkashida", "mediumkashida", "highkashida", "thaidistribute", "justify":
            d.alignment = .justify
        default: d.alignment = .natural    // left/start = the paragraph's own start edge
        }
        d.spaceBefore = p.beforeAuto == true ? 14 : (p.spaceBefore ?? 0)
        d.spaceAfter = p.afterAuto == true ? 14 : (p.spaceAfter ?? 0)
        if let line = p.line {
            switch (p.lineRule ?? "auto").lowercased() {
            case "exact":
                d.lineSpacingRule = .exact
                d.lineSpacingPoints = max(1, abs(line) / 20)
            case "atleast":
                d.lineSpacingRule = .atLeast
                d.lineSpacingPoints = max(0, line / 20)
            default:
                d.lineSpacingRule = .multiple
                d.lineHeightMultiple = max(0.06, min(line / 240, 132))
            }
        }
        d.startIndent = p.indStart ?? 0
        d.endIndent = p.indEnd ?? 0
        d.firstLineIndent = p.indFirst ?? 0
        d.keepWithNext = p.keepNext ?? false
        d.keepLinesTogether = p.keepLines ?? false
        d.pageBreakBefore = p.pageBreakBefore ?? false
        d.contextualSpacing = p.contextualSpacing ?? false
        if let s = p.shading, !s.isEmpty { d.shadingHex = s } else { d.shadingHex = nil }
        let borders = DocxBorder.model(p.borders)
        d.borders = borders.isEmpty ? nil : borders
        d.tabStops = Self.tabStops(p.tabs)
    }

    /// Applies tab operations in order: later stops replace earlier ones at the same position,
    /// "clear" removes them.
    static func tabStops(_ ops: [DocxTab]) -> [DocTabStop] {
        guard !ops.isEmpty else { return [] }
        var stops: [DocTabStop] = []
        for op in ops {
            stops.removeAll { abs($0.position - op.position) < 0.5 }
            if let kind = op.kind {
                stops.append(DocTabStop(position: op.position, kind: kind, leader: op.leader))
            }
        }
        return stops.sorted { $0.position < $1.position }
    }
}

/// `word/styles.xml`: document defaults and styles with their basedOn chains resolved.
final class DocxStyleSheet {
    struct RawStyle {
        var id: String
        var name: String
        var type: String
        var basedOn: String?
        var next: String?
        var isDefault = false
        var qFormat = false
        var priority = 99
        var hidden = false
        var pPr = DocxPPr()
        var rPr = DocxRPr()
        var tblPr = DocxTblPr()
        /// Whole-table cell shading (`w:tcPr/w:shd`).
        var cellShading: String?
        var conditionals: [String: DocxTableConditional] = [:]
    }

    struct TableStyle {
        var tblPr = DocxTblPr()
        var pPr = DocxPPr()
        var rPr = DocxRPr()
        var cellShading: String?
        var conditionals: [String: DocxTableConditional] = [:]
    }

    private(set) var order: [String] = []
    private(set) var raw: [String: RawStyle] = [:]
    var defaultsR = DocxRPr()
    var defaultsP = DocxPPr()
    private(set) var defaultParagraphStyle: String?
    private(set) var defaultTableStyle: String?

    private var paragraphCache: [String: (pPr: DocxPPr, rPr: DocxRPr)] = [:]
    private var characterCache: [String: DocxRPr] = [:]
    private var tableCache: [String: TableStyle] = [:]

    init() {}

    init(_ root: XNode?, parser: DocxPropertyParser) {
        guard let root else { return }
        if let dd = root.child(.w, "docDefaults") {
            defaultsR = parser.rPr(dd.child(.w, "rPrDefault")?.child(.w, "rPr"))
            defaultsP = parser.pPr(dd.child(.w, "pPrDefault")?.child(.w, "pPr"))
        }
        // Latent style information supplies the UI priority of built-in styles.
        var latentPriority: [String: Int] = [:]
        var defaultPriority = 99
        if let latent = root.child(.w, "latentStyles") {
            defaultPriority = XVal.int(latent.w("defUIPriority")) ?? 99
            for e in latent.children(.w, "lsdException") {
                if let name = e.w("name"), let p = XVal.int(e.w("uiPriority")) { latentPriority[name.lowercased()] = p }
            }
        }
        for s in root.children where s.is(.w, "style") {
            guard let id = s.w("styleId"), !id.isEmpty, raw[id] == nil else { continue }
            let type = s.w("type") ?? "paragraph"
            var r = RawStyle(id: id, name: s.child(.w, "name")?.val ?? id, type: type)
            r.basedOn = s.child(.w, "basedOn")?.val
            r.next = s.child(.w, "next")?.val
            r.isDefault = s.w("default").map(XVal.onOff) ?? false
            r.qFormat = XVal.bool(s.child(.w, "qFormat")) ?? false
            r.priority = XVal.int(s.child(.w, "uiPriority")?.val) ?? latentPriority[r.name.lowercased()] ?? defaultPriority
            r.hidden = (XVal.bool(s.child(.w, "hidden")) ?? false) || (XVal.bool(s.child(.w, "semiHidden")) ?? false)
            r.pPr = parser.pPr(s.child(.w, "pPr"))
            r.rPr = parser.rPr(s.child(.w, "rPr"))
            r.tblPr = parser.tblPr(s.child(.w, "tblPr"))
            if let shd = s.child(.w, "tcPr")?.child(.w, "shd") { r.cellShading = parser.shading(shd) }
            for cond in s.children(.w, "tblStylePr") {
                guard let kind = cond.w("type") else { continue }
                var c = DocxTableConditional()
                c.rPr = parser.rPr(cond.child(.w, "rPr"))
                c.pPr = parser.pPr(cond.child(.w, "pPr"))
                if let shd = cond.child(.w, "tcPr")?.child(.w, "shd") { c.shading = parser.shading(shd) }
                if let tb = cond.child(.w, "tcPr")?.child(.w, "tcBorders") { c.borders = parser.borders(tb) }
                r.conditionals[kind] = c
            }
            raw[id] = r
            order.append(id)
            if r.isDefault {
                if type == "paragraph" && defaultParagraphStyle == nil { defaultParagraphStyle = id }
                if type == "table" && defaultTableStyle == nil { defaultTableStyle = id }
            }
        }
        if defaultParagraphStyle == nil {
            defaultParagraphStyle = raw["Normal"] != nil ? "Normal"
                : order.first { raw[$0]?.type == "paragraph" && raw[$0]?.name.lowercased() == "normal" }
        }
    }

    /// The style chain from the root ancestor down to `id` (cycle-safe).
    private func chain(_ id: String) -> [RawStyle] {
        var out: [RawStyle] = []
        var seen = Set<String>()
        var current: String? = id
        while let c = current, let s = raw[c], !seen.contains(c), out.count < 32 {
            seen.insert(c)
            out.append(s)
            current = s.basedOn
        }
        return out.reversed()
    }

    /// The paragraph style id to use for a `w:pStyle` value (missing → the default style).
    func paragraphStyleId(_ id: String?) -> String? {
        if let id, let s = raw[id], s.type == "paragraph" { return id }
        return defaultParagraphStyle
    }

    /// Style layers only (no document defaults).
    func paragraphStyle(_ id: String?) -> (pPr: DocxPPr, rPr: DocxRPr) {
        guard let id else { return (DocxPPr(), DocxRPr()) }
        if let c = paragraphCache[id] { return c }
        var p = DocxPPr(), r = DocxRPr()
        for s in chain(id) {
            p.apply(s.pPr)
            r.apply(s.rPr)
        }
        r.styleId = nil
        paragraphCache[id] = (p, r)
        return (p, r)
    }

    /// Run properties with a character style applied: base ⊕ style ⊕ direct. A `w:rStyle` that
    /// names no character style is dropped.
    func runProperties(base: DocxRPr, direct: DocxRPr) -> DocxRPr {
        var r = base
        var direct = direct
        if let id = direct.styleId {
            if let s = raw[id], s.type == "character" { r.applyStyle(characterStyle(id)) } else { direct.styleId = nil }
        }
        r.apply(direct)
        return r
    }

    /// The character style's properties (style layers only); `styleId` is set to `id`.
    func characterStyle(_ id: String?) -> DocxRPr {
        guard let id, let s = raw[id], s.type == "character" else { return DocxRPr() }
        if let c = characterCache[id] { return c }
        var r = DocxRPr()
        for s in chain(id) { r.apply(s.rPr) }
        r.styleId = id
        characterCache[id] = r
        return r
    }

    func tableStyle(_ id: String?) -> TableStyle {
        let key = id.flatMap { raw[$0]?.type == "table" ? $0 : nil } ?? defaultTableStyle
        guard let key else { return TableStyle() }
        if let c = tableCache[key] { return c }
        var t = TableStyle()
        for s in chain(key) {
            t.tblPr.apply(s.tblPr)
            t.pPr.apply(s.pPr)
            t.rPr.apply(s.rPr)
            if let c = s.cellShading { t.cellShading = c }
            for (k, v) in s.conditionals {
                var merged = t.conditionals[k] ?? DocxTableConditional()
                merged.apply(v)
                t.conditionals[k] = merged
            }
        }
        t.rPr.styleId = nil
        tableCache[key] = t
        return t
    }

    /// The numbering style (`w:type="numbering"`) → its numId, for `w:numStyleLink`.
    func numberingStyleNumId(_ id: String) -> Int? {
        guard let s = raw[id], s.type == "numbering" else { return nil }
        for st in chain(id).reversed() { if let n = st.pPr.numId { return n } }
        return nil
    }

    /// The document's styles as model styles (paragraph, character and table).
    func docStyles(formatter: DocxFormatter, lists: (Int) -> DocList?) -> [DocStyle] {
        var out: [DocStyle] = []
        let normalBidi = paragraphStyle(defaultParagraphStyle).pPr.bidi ?? defaultsP.bidi ?? false
        for id in order {
            guard let s = raw[id] else { continue }
            let kind: DocStyleKind
            switch s.type {
            case "paragraph": kind = .paragraph
            case "character": kind = .character
            case "table": kind = .table
            default: continue
            }
            var d = DocStyle(id: id, name: s.name, kind: kind)
            d.basedOn = s.basedOn
            d.next = s.next
            d.isDefault = s.isDefault
            d.inGallery = s.qFormat
            d.priority = s.priority
            d.hidden = s.hidden
            switch kind {
            case .paragraph:
                let st = paragraphStyle(id)
                let pPr = defaultsP.applying(st.pPr)
                let rPr = defaultsR.applying(st.rPr)
                formatter.apply(pPr, to: &d.paragraph)
                d.paragraph.styleId = id
                if let n = pPr.numId, n > 0, lists(n) != nil {
                    d.paragraph.list = DocListRef(listId: n, level: pPr.ilvl ?? 0)
                }
                d.run = formatter.run(rPr, complex: pPr.bidi ?? false)
                d.run.styleId = nil
                if let lvl = pPr.outlineLevel, (0...8).contains(lvl) {
                    d.headingLevel = lvl + 1
                } else {
                    let lower = s.name.lowercased()
                    if lower.hasPrefix("heading "), let n = Int(lower.dropFirst(8)), (1...9).contains(n) {
                        d.headingLevel = n
                    }
                }
            case .character:
                let rPr = defaultsR.applying(characterStyle(id))
                d.run = formatter.run(rPr, complex: normalBidi)
                d.run.styleId = nil
            case .table:
                let t = tableStyle(id)
                formatter.apply(defaultsP.applying(t.pPr), to: &d.paragraph)
                d.run = formatter.run(defaultsR.applying(t.rPr), complex: normalBidi)
                d.run.styleId = nil
            }
            out.append(d)
        }
        return out
    }
}
