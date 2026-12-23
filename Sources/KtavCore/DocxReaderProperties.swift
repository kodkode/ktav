import Foundation

// Partial ("only what was specified") run, paragraph and table properties. Word resolves
// formatting by layering: document defaults → table style → paragraph style → numbering →
// character style → direct formatting. Each layer only overrides what it specifies.

/// A font reference in `w:rFonts`: an explicit family or a theme font ("minorHAnsi", "majorBidi" …).
enum DocxFontRef: Equatable {
    case name(String)
    case theme(String)
}

enum DocxUnderline: Equatable { case none, single, double }

struct DocxRPr: Equatable {
    var ascii: DocxFontRef?
    var hAnsi: DocxFontRef?
    var eastAsia: DocxFontRef?
    var cs: DocxFontRef?
    var bold: Bool?
    var boldCS: Bool?
    var italic: Bool?
    var italicCS: Bool?
    var caps: Bool?
    var smallCaps: Bool?
    var strike: Bool?
    var dstrike: Bool?
    var vanish: Bool?
    var rtl: Bool?
    var complexScript: Bool?
    var underline: DocxUnderline?
    /// "RRGGBB", or "" for automatic.
    var color: String?
    /// "RRGGBB", or "" for none.
    var highlight: String?
    var shading: String?
    var size: Double?
    var sizeCS: Double?
    var vertAlign: Int?
    var spacing: Double?
    var styleId: String?
    var lang: String?
    var langBidi: String?
    var langEastAsia: String?
    /// `w:rFonts w:hint` ("cs", "eastAsia", "default"): the font slot for ambiguous characters.
    var hint: String?

    /// Overrides every property `o` specifies.
    mutating func apply(_ o: DocxRPr) {
        if let v = o.ascii { ascii = v }
        if let v = o.hAnsi { hAnsi = v }
        if let v = o.eastAsia { eastAsia = v }
        if let v = o.cs { cs = v }
        if let v = o.bold { bold = v }
        if let v = o.boldCS { boldCS = v }
        if let v = o.italic { italic = v }
        if let v = o.italicCS { italicCS = v }
        if let v = o.caps { caps = v }
        if let v = o.smallCaps { smallCaps = v }
        if let v = o.strike { strike = v }
        if let v = o.dstrike { dstrike = v }
        if let v = o.vanish { vanish = v }
        if let v = o.rtl { rtl = v }
        if let v = o.complexScript { complexScript = v }
        if let v = o.underline { underline = v }
        if let v = o.color { color = v }
        if let v = o.highlight { highlight = v }
        if let v = o.shading { shading = v }
        if let v = o.size { size = v }
        if let v = o.sizeCS { sizeCS = v }
        if let v = o.vertAlign { vertAlign = v }
        if let v = o.spacing { spacing = v }
        if let v = o.styleId { styleId = v }
        if let v = o.lang { lang = v }
        if let v = o.langBidi { langBidi = v }
        if let v = o.langEastAsia { langEastAsia = v }
        if let v = o.hint { hint = v }
    }

    func applying(_ o: DocxRPr) -> DocxRPr {
        var c = self
        c.apply(o)
        return c
    }

    /// Applies a style of another kind (table → paragraph → character style). Word's toggle
    /// properties (bold, italic, caps …) switch on and off across style kinds: a character style
    /// that turns bold on inside a bold paragraph style turns it off. A style's own basedOn
    /// chain and direct formatting override normally.
    mutating func applyStyle(_ o: DocxRPr) {
        let toggles: [WritableKeyPath<DocxRPr, Bool?>] = [\.bold, \.boldCS, \.italic, \.italicCS, \.caps,
                                                           \.smallCaps, \.strike, \.dstrike]
        var o = o
        for kp in toggles {
            if o[keyPath: kp] == true { o[keyPath: kp] = !(self[keyPath: kp] ?? false) }
            else { o[keyPath: kp] = nil }
        }
        apply(o)
    }
}

struct DocxTab: Equatable {
    var position: Double      // points
    var kind: DocTabStop.Kind?  // nil = clear
    var leader: DocTabStop.Leader
}

struct DocxPPr: Equatable {
    var styleId: String?
    var jc: String?
    var indStart: Double?
    var indEnd: Double?
    /// Signed first-line indent (negative = hanging).
    var indFirst: Double?
    var spaceBefore: Double?
    var spaceAfter: Double?
    var beforeAuto: Bool?
    var afterAuto: Bool?
    var line: Double?
    var lineRule: String?
    var bidi: Bool?
    var keepNext: Bool?
    var keepLines: Bool?
    var pageBreakBefore: Bool?
    var contextualSpacing: Bool?
    var shading: String?
    var numId: Int?
    var ilvl: Int?
    var outlineLevel: Int?
    /// `w:pBdr`: top, bottom, start, end, between (each side overrides separately).
    var borders: [String: DocxBorder] = [:]
    /// Tab operations in order (later layers add or clear stops).
    var tabs: [DocxTab] = []

    var hasIndent: Bool { indStart != nil || indEnd != nil || indFirst != nil }

    mutating func apply(_ o: DocxPPr) {
        if let v = o.jc { jc = v }
        if let v = o.indStart { indStart = v }
        if let v = o.indEnd { indEnd = v }
        if let v = o.indFirst { indFirst = v }
        if let v = o.spaceBefore { spaceBefore = v }
        if let v = o.spaceAfter { spaceAfter = v }
        if let v = o.beforeAuto { beforeAuto = v }
        if let v = o.afterAuto { afterAuto = v }
        if let v = o.line { line = v; lineRule = o.lineRule }
        if let v = o.bidi { bidi = v }
        if let v = o.keepNext { keepNext = v }
        if let v = o.keepLines { keepLines = v }
        if let v = o.pageBreakBefore { pageBreakBefore = v }
        if let v = o.contextualSpacing { contextualSpacing = v }
        if let v = o.shading { shading = v }
        if let v = o.numId { numId = v }
        if let v = o.ilvl { ilvl = v }
        if let v = o.outlineLevel { outlineLevel = v }
        for (k, v) in o.borders { borders[k] = v }
        tabs += o.tabs
    }

    func applying(_ o: DocxPPr) -> DocxPPr {
        var c = self
        c.apply(o)
        return c
    }

    /// Only the indentation of `o`.
    mutating func applyIndent(_ o: DocxPPr) {
        if let v = o.indStart { indStart = v }
        if let v = o.indEnd { indEnd = v }
        if let v = o.indFirst { indFirst = v }
    }
}

struct DocxBorder: Equatable {
    var visible: Bool
    var widthPoints: Double
    var colorHex: String?
    /// `w:val` ("single", "double" …).
    var style = "single"
    /// `w:space`, points.
    var space: Double = 0

    /// The model border (nil when invisible).
    var model: DocBorder? {
        visible ? DocBorder(style: style, width: widthPoints, colorHex: colorHex, space: space) : nil
    }

    /// Model borders from parsed sides (top, bottom, start, end, insideH, insideV, between).
    static func model(_ sides: [String: DocxBorder]) -> DocBorders {
        var b = DocBorders()
        b.top = sides["top"]?.model
        b.bottom = sides["bottom"]?.model
        b.start = sides["start"]?.model
        b.end = sides["end"]?.model
        b.insideH = sides["insideH"]?.model
        b.insideV = sides["insideV"]?.model
        b.between = sides["between"]?.model
        return b
    }
}

/// Table-level properties (`w:tblPr`).
struct DocxTblPr: Equatable {
    var styleId: String?
    var bidiVisual: Bool?
    var jc: String?
    var indent: Double?
    var cellMarginStart: Double?
    var cellMarginEnd: Double?
    /// top, start, bottom, end, insideH, insideV
    var borders: [String: DocxBorder] = [:]

    mutating func apply(_ o: DocxTblPr) {
        if let v = o.bidiVisual { bidiVisual = v }
        if let v = o.jc { jc = v }
        if let v = o.indent { indent = v }
        if let v = o.cellMarginStart { cellMarginStart = v }
        if let v = o.cellMarginEnd { cellMarginEnd = v }
        for (k, v) in o.borders { borders[k] = v }
    }
}

/// Conditional formatting of a table style (`w:tblStylePr`).
struct DocxTableConditional: Equatable {
    var rPr = DocxRPr()
    var pPr = DocxPPr()
    var shading: String?
    /// Cell borders of the region (`w:tcPr/w:tcBorders`): top, start, bottom, end, insideH, insideV.
    var borders: [String: DocxBorder] = [:]

    mutating func apply(_ o: DocxTableConditional) {
        rPr.apply(o.rPr)
        pPr.apply(o.pPr)
        if let s = o.shading { shading = s }
        for (k, v) in o.borders { borders[k] = v }
    }
}

// MARK: - Parsing property elements

/// Parses property elements. `defaultFontSize` approximates `*Chars` indents.
struct DocxPropertyParser {
    var theme: DocxTheme
    var defaultFontSize: Double = 11

    func rPr(_ node: XNode?) -> DocxRPr {
        var p = DocxRPr()
        guard let node else { return p }
        for c in node.children where c.ns == .w {
            switch c.name {
            case "rFonts":
                // A theme attribute wins over the explicit family in the same element.
                if let t = c.w("asciiTheme") { p.ascii = .theme(t) } else if let f = c.w("ascii") { p.ascii = .name(f) }
                if let t = c.w("hAnsiTheme") { p.hAnsi = .theme(t) } else if let f = c.w("hAnsi") { p.hAnsi = .name(f) }
                if let t = c.w("eastAsiaTheme") { p.eastAsia = .theme(t) } else if let f = c.w("eastAsia") { p.eastAsia = .name(f) }
                if let t = c.w("cstheme") { p.cs = .theme(t) } else if let f = c.w("cs") { p.cs = .name(f) }
                if let h = c.w("hint") { p.hint = h }
            case "b": p.bold = XVal.bool(c)
            case "bCs": p.boldCS = XVal.bool(c)
            case "i": p.italic = XVal.bool(c)
            case "iCs": p.italicCS = XVal.bool(c)
            case "caps": p.caps = XVal.bool(c)
            case "smallCaps": p.smallCaps = XVal.bool(c)
            case "strike": p.strike = XVal.bool(c)
            case "dstrike": p.dstrike = XVal.bool(c)
            case "vanish": p.vanish = XVal.bool(c)
            case "rtl": p.rtl = XVal.bool(c)
            case "cs": p.complexScript = XVal.bool(c)
            case "u":
                switch (c.val ?? "single").lowercased() {
                case "none", "0", "false": p.underline = DocxUnderline.none
                case "double", "wavydouble": p.underline = .double
                default: p.underline = .single
                }
            case "color":
                p.color = color(val: c.val, themeColor: c.w("themeColor"), tint: c.w("themeTint"), shade: c.w("themeShade"))
            case "highlight":
                p.highlight = Self.highlightColors[(c.val ?? "").lowercased()] ?? ""
            case "shd":
                p.shading = shading(c)
            case "sz": if let v = XVal.points(c.val, divisor: 2), v > 0 { p.size = min(v, 1638) }
            case "szCs": if let v = XVal.points(c.val, divisor: 2), v > 0 { p.sizeCS = min(v, 1638) }
            case "vertAlign":
                switch c.val {
                case "superscript": p.vertAlign = 1
                case "subscript": p.vertAlign = -1
                default: p.vertAlign = 0
                }
            case "spacing": p.spacing = XVal.twips(c.val)
            case "rStyle": p.styleId = c.val
            case "lang":
                if let v = c.val { p.lang = v }
                if let v = c.w("bidi") { p.langBidi = v }
                if let v = c.w("eastAsia") { p.langEastAsia = v }
            default: break
            }
        }
        return p
    }

    func pPr(_ node: XNode?) -> DocxPPr {
        var p = DocxPPr()
        guard let node else { return p }
        for c in node.children where c.ns == .w {
            switch c.name {
            case "pStyle": p.styleId = c.val
            case "jc": p.jc = c.val
            case "ind": indent(c, into: &p)
            case "spacing":
                if let v = XVal.int(c.w("beforeLines")), v != 0 { p.spaceBefore = Double(v) / 100 * defaultFontSize * 1.2 }
                else if let v = XVal.twips(c.w("before")) { p.spaceBefore = max(0, v) }
                if let v = XVal.int(c.w("afterLines")), v != 0 { p.spaceAfter = Double(v) / 100 * defaultFontSize * 1.2 }
                else if let v = XVal.twips(c.w("after")) { p.spaceAfter = max(0, v) }
                if let v = c.w("beforeAutospacing") { p.beforeAuto = XVal.onOff(v) }
                if let v = c.w("afterAutospacing") { p.afterAuto = XVal.onOff(v) }
                if let line = XVal.double(c.w("line")) {
                    p.line = line
                    p.lineRule = c.w("lineRule") ?? "auto"
                }
            case "bidi": p.bidi = XVal.bool(c)
            case "keepNext": p.keepNext = XVal.bool(c)
            case "keepLines": p.keepLines = XVal.bool(c)
            case "pageBreakBefore": p.pageBreakBefore = XVal.bool(c)
            case "contextualSpacing": p.contextualSpacing = XVal.bool(c)
            case "shd": p.shading = shading(c)
            case "pBdr": p.borders = borders(c)
            case "outlineLvl": p.outlineLevel = XVal.int(c.val)
            case "numPr":
                if let n = c.child(.w, "numId"), let v = XVal.int(n.val) { p.numId = max(0, v) }
                if let n = c.child(.w, "ilvl"), let v = XVal.int(n.val) { p.ilvl = max(0, min(8, v)) }
            case "tabs":
                for t in c.children where t.is(.w, "tab") {
                    guard let pos = XVal.twips(t.w("pos")) else { continue }
                    let kind: DocTabStop.Kind?
                    switch (t.val ?? "left").lowercased() {
                    case "clear": kind = nil
                    case "right", "end": kind = .end
                    case "center": kind = .center
                    case "decimal": kind = .decimal
                    case "bar": continue
                    default: kind = .start
                    }
                    let leader: DocTabStop.Leader
                    switch (t.w("leader") ?? "none").lowercased() {
                    case "dot", "middledot": leader = .dot
                    case "hyphen": leader = .hyphen
                    case "underscore", "heavy": leader = .underscore
                    default: leader = .none
                    }
                    p.tabs.append(DocxTab(position: pos, kind: kind, leader: leader))
                }
            default: break
            }
        }
        return p
    }

    private func indent(_ c: XNode, into p: inout DocxPPr) {
        let chars = defaultFontSize / 100   // 1/100 of a character ≈ font size / 100
        if let v = XVal.int(c.w("startChars") ?? c.w("leftChars")), v != 0 { p.indStart = Double(v) * chars }
        else if let v = XVal.twips(c.w("start") ?? c.w("left")) { p.indStart = v }
        if let v = XVal.int(c.w("endChars") ?? c.w("rightChars")), v != 0 { p.indEnd = Double(v) * chars }
        else if let v = XVal.twips(c.w("end") ?? c.w("right")) { p.indEnd = v }
        if let v = XVal.int(c.w("hangingChars")), v != 0 { p.indFirst = -Double(v) * chars }
        else if let v = XVal.twips(c.w("hanging")) { p.indFirst = -v }
        else if let v = XVal.int(c.w("firstLineChars")), v != 0 { p.indFirst = Double(v) * chars }
        else if let v = XVal.twips(c.w("firstLine")) { p.indFirst = v }
    }

    /// Shading fill: "RRGGBB", or "" for none/auto.
    func shading(_ c: XNode) -> String {
        let val = (c.val ?? "clear").lowercased()
        if val == "solid", let col = XVal.hex(c.w("color")) { return col }
        // Pattern shading ("Gray-25%" = pct25, stripes): the pattern colour blended over the fill,
        // as it looks from a distance.
        if let fraction = Self.patternCoverage(val) {
            let fg = XVal.hex(c.w("color")) ?? c.w("themeColor").flatMap { theme.color($0, tint: c.w("themeTint"), shade: c.w("themeShade")) } ?? "000000"
            let bg = XVal.hex(c.w("fill")) ?? (c.w("fill") == nil ? c.w("themeFill").flatMap {
                theme.color($0, tint: c.w("themeFillTint"), shade: c.w("themeFillShade")) } : nil) ?? "FFFFFF"
            return Self.blend(fg, over: bg, fraction: fraction)
        }
        if let fill = XVal.hex(c.w("fill")) { return fill }
        if c.w("fill") == nil, let t = c.w("themeFill"), let col = theme.color(t, tint: c.w("themeFillTint"), shade: c.w("themeFillShade")) {
            return col
        }
        return ""
    }

    /// How much of a pattern shading's area the pattern colour covers (pct10 → 0.1, stripes and
    /// crosses → 0.5); nil for clear, solid and unknown values.
    static func patternCoverage(_ val: String) -> Double? {
        if val.hasPrefix("pct"), let pct = Double(val.dropFirst(3)), pct.isFinite {
            return max(0, min(100, pct)) / 100
        }
        switch val {
        case "horzstripe", "vertstripe", "reversediagstripe", "diagstripe", "horzcross", "diagcross",
             "thinhorzstripe", "thinvertstripe", "thinreversediagstripe", "thindiagstripe", "thinhorzcross", "thindiagcross":
            return 0.5
        default:
            return nil
        }
    }

    /// `fg` over `bg` ("RRGGBB" each) at `fraction` coverage.
    static func blend(_ fg: String, over bg: String, fraction: Double) -> String {
        func channels(_ hex: String) -> [Double] {
            let v = UInt32(hex, radix: 16) ?? 0
            return [Double((v >> 16) & 0xFF), Double((v >> 8) & 0xFF), Double(v & 0xFF)]
        }
        let f = channels(fg), b = channels(bg)
        let mixed = (0..<3).map { i -> Int in
            Int(max(0, min(255, (b[i] + (f[i] - b[i]) * fraction).rounded())))
        }
        return String(format: "%02X%02X%02X", mixed[0], mixed[1], mixed[2])
    }

    /// A color: `w:val` when it is a real color, else the theme color, else automatic ("").
    func color(val: String?, themeColor: String?, tint: String?, shade: String?) -> String {
        if let hex = XVal.hex(val) { return hex }
        if let t = themeColor, let col = theme.color(t, tint: tint, shade: shade) { return col }
        return ""
    }

    func tblPr(_ node: XNode?) -> DocxTblPr {
        var t = DocxTblPr()
        guard let node else { return t }
        for c in node.children where c.ns == .w {
            switch c.name {
            case "tblStyle": t.styleId = c.val
            case "bidiVisual": t.bidiVisual = XVal.bool(c)
            case "jc": t.jc = c.val
            case "tblInd":
                if (c.w("type") ?? "dxa") == "dxa", let v = XVal.twips(c.w("w")) { t.indent = v }
            case "tblCellMar":
                if let s = c.child(.w, "start") ?? c.child(.w, "left"), (s.w("type") ?? "dxa") == "dxa",
                   let v = XVal.twips(s.w("w")) { t.cellMarginStart = max(0, v) }
                if let e = c.child(.w, "end") ?? c.child(.w, "right"), (e.w("type") ?? "dxa") == "dxa",
                   let v = XVal.twips(e.w("w")) { t.cellMarginEnd = max(0, v) }
            case "tblBorders":
                t.borders = borders(c)
            default: break
            }
        }
        return t
    }

    func borders(_ c: XNode) -> [String: DocxBorder] {
        var out: [String: DocxBorder] = [:]
        for b in c.children where b.ns == .w {
            let key: String
            switch b.name {
            case "top": key = "top"
            case "bottom": key = "bottom"
            case "left", "start": key = "start"
            case "right", "end": key = "end"
            case "insideH": key = "insideH"
            case "insideV": key = "insideV"
            case "between": key = "between"
            default: continue
            }
            out[key] = border(b)
        }
        return out
    }

    func border(_ b: XNode) -> DocxBorder {
        let style = (b.val ?? "single").trimmingCharacters(in: .whitespaces)
        let val = style.lowercased()
        let visible = !val.isEmpty && val != "nil" && val != "none"
        let width = XVal.points(b.w("sz"), divisor: 8) ?? 0.5
        var color = XVal.hex(b.w("color"))
        if color == nil, let t = b.w("themeColor") { color = theme.color(t, tint: b.w("themeTint"), shade: b.w("themeShade")) }
        let space = max(0, min(31, XVal.double(b.w("space")) ?? 0))
        return DocxBorder(visible: visible, widthPoints: max(0.25, min(width, 12)), colorHex: color,
                          style: visible ? style : "single", space: space)
    }

    static let highlightColors: [String: String] = [
        "yellow": "FFFF00", "green": "00FF00", "cyan": "00FFFF", "magenta": "FF00FF", "blue": "0000FF",
        "red": "FF0000", "darkblue": "000080", "darkcyan": "008080", "darkgreen": "008000",
        "darkmagenta": "800080", "darkred": "800000", "darkyellow": "808000", "darkgray": "808080",
        "lightgray": "C0C0C0", "black": "000000", "white": "FFFFFF",
    ]
}

// MARK: - Theme

/// Fonts and colors of `word/theme/theme1.xml`.
struct DocxTheme {
    struct FontSet {
        var latin: String?
        var eastAsia: String?
        var complex: String?
        var scripts: [String: String] = [:]
    }
    var major = FontSet()
    var minor = FontSet()
    /// "dk1", "lt1", "accent1" … → "RRGGBB".
    var colors: [String: String] = [:]
    /// w:clrSchemeMapping (settings.xml): "bg1" → "light1" …
    var colorMapping: [String: String] = [:]
    /// Script used for the complex-script theme fonts when the theme leaves `a:cs` empty.
    var complexScript = "Hebr"

    init() {}

    init(_ root: XNode?) {
        guard let root, let elements = root.child(.a, "themeElements") else { return }
        if let fs = elements.child(.a, "fontScheme") {
            major = Self.fontSet(fs.child(.a, "majorFont"))
            minor = Self.fontSet(fs.child(.a, "minorFont"))
        }
        if let cs = elements.child(.a, "clrScheme") {
            for c in cs.children where c.ns == .a {
                if let srgb = c.child(.a, "srgbClr"), let hex = XVal.hex(srgb.attr(.none, "val")) {
                    colors[c.name] = hex
                } else if let sys = c.child(.a, "sysClr"), let hex = XVal.hex(sys.attr(.none, "lastClr")) {
                    colors[c.name] = hex
                } else if let sys = c.child(.a, "sysClr") {
                    switch sys.attr(.none, "val") {
                    case "windowText": colors[c.name] = "000000"
                    case "window": colors[c.name] = "FFFFFF"
                    default: break
                    }
                }
            }
        }
    }

    private static func fontSet(_ node: XNode?) -> FontSet {
        var f = FontSet()
        guard let node else { return f }
        func typeface(_ n: XNode?) -> String? {
            guard let t = n?.attr(.none, "typeface")?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            return t
        }
        f.latin = typeface(node.child(.a, "latin"))
        f.eastAsia = typeface(node.child(.a, "ea"))
        f.complex = typeface(node.child(.a, "cs"))
        for s in node.children(.a, "font") {
            if let script = s.attr(.none, "script"), let t = typeface(s) { f.scripts[script] = t }
        }
        return f
    }

    /// Resolves a theme font name ("minorHAnsi", "majorBidi", "minorEastAsia" …).
    func font(_ ref: String) -> String? {
        let lower = ref.lowercased()
        let set = lower.hasPrefix("major") ? major : minor
        if lower.hasSuffix("bidi") {
            return set.complex ?? set.scripts[complexScript] ?? set.scripts["Hebr"] ?? set.latin
        }
        if lower.hasSuffix("eastasia") {
            return set.eastAsia ?? set.latin
        }
        return set.latin
    }

    /// A theme color by `w:themeColor` name, with `themeTint`/`themeShade` applied.
    func color(_ name: String, tint: String? = nil, shade: String? = nil) -> String? {
        var key = name
        // Word's names → the scheme's element names (through the document's mapping).
        let mapped: [String: String] = ["background1": "bg1", "text1": "t1", "background2": "bg2", "text2": "t2"]
        if let alias = mapped[key] { key = colorMapping[alias] ?? ["bg1": "light1", "t1": "dark1", "bg2": "light2", "t2": "dark2"][alias] ?? key }
        let schemeNames: [String: String] = ["dark1": "dk1", "light1": "lt1", "dark2": "dk2", "light2": "lt2",
                                             "hyperlink": "hlink", "followedHyperlink": "folHlink"]
        let element = schemeNames[key] ?? key
        guard let hex = colors[element], hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        let shadeValue = shade.flatMap { UInt32($0, radix: 16) }.flatMap { $0 <= 255 ? Double($0) / 255 : nil }
        let tintValue = tint.flatMap { UInt32($0, radix: 16) }.flatMap { $0 <= 255 ? Double($0) / 255 : nil }
        guard shadeValue != nil || tintValue != nil else { return hex.uppercased() }
        // Word applies tint/shade to the HSL luminance.
        let r = Double((v >> 16) & 0xFF) / 255, g = Double((v >> 8) & 0xFF) / 255, b = Double(v & 0xFF) / 255
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var l = (mx + mn) / 2
        let s = d == 0 ? 0 : d / (1 - abs(2 * l - 1))
        var h = 0.0
        if d != 0 {
            if mx == r { h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = 60 * ((b - r) / d + 2) }
            else { h = 60 * ((r - g) / d + 4) }
            if h < 0 { h += 360 }
        }
        if let f = shadeValue { l *= f } else if let f = tintValue { l = l * f + (1 - f) }
        l = max(0, min(1, l))
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case ..<60: (r1, g1, b1) = (c, x, 0)
        case ..<120: (r1, g1, b1) = (x, c, 0)
        case ..<180: (r1, g1, b1) = (0, c, x)
        case ..<240: (r1, g1, b1) = (0, x, c)
        case ..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        func byte(_ v: Double) -> Int { max(0, min(255, Int(((v + m) * 255).rounded()))) }
        return String(format: "%02X%02X%02X", byte(r1), byte(g1), byte(b1))
    }
}
