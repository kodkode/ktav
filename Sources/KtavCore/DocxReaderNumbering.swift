import Foundation

/// `word/numbering.xml`: abstract numbering definitions and numbering instances.
struct DocxNumbering {
    struct Abstract {
        var levels: [Int: XNode] = [:]
        var numStyleLink: String?
        var styleLink: String?
    }
    struct Instance {
        var abstractId: Int
        var startOverrides: [Int: Int] = [:]
        var levelOverrides: [Int: XNode] = [:]
    }

    var abstracts: [Int: Abstract] = [:]
    var instances: [Int: Instance] = [:]

    init() {}

    init(_ root: XNode?) {
        guard let root else { return }
        for a in root.children(.w, "abstractNum") {
            guard let id = XVal.int(a.w("abstractNumId")), abstracts[id] == nil else { continue }
            var abs = Abstract()
            for lvl in a.children(.w, "lvl") {
                guard let i = XVal.int(lvl.w("ilvl")), (0...8).contains(i), abs.levels[i] == nil else { continue }
                abs.levels[i] = lvl
            }
            abs.numStyleLink = a.child(.w, "numStyleLink")?.val
            abs.styleLink = a.child(.w, "styleLink")?.val
            abstracts[id] = abs
        }
        for n in root.children(.w, "num") {
            guard let id = XVal.int(n.w("numId")), id > 0, instances[id] == nil,
                  let absId = XVal.int(n.child(.w, "abstractNumId")?.val) else { continue }
            var inst = Instance(abstractId: absId)
            for o in n.children(.w, "lvlOverride") {
                guard let i = XVal.int(o.w("ilvl")), (0...8).contains(i) else { continue }
                if let s = XVal.int(o.child(.w, "startOverride")?.val) { inst.startOverrides[i] = s }
                if let l = o.child(.w, "lvl") {
                    inst.levelOverrides[i] = l
                    if inst.startOverrides[i] == nil, let s = XVal.int(l.child(.w, "start")?.val) {
                        inst.startOverrides[i] = s
                    }
                }
            }
            instances[id] = inst
        }
    }

    /// The abstract definition used by a numbering instance, following `w:numStyleLink`
    /// indirections (numbering style → its numId → that instance's abstract definition).
    func resolvedAbstract(_ numId: Int, styles: DocxStyleSheet) -> (id: Int, abstract: Abstract)? {
        guard let inst = instances[numId] else { return nil }
        var absId = inst.abstractId
        var seen = Set<Int>()
        while let abs = abstracts[absId], !seen.contains(absId) {
            seen.insert(absId)
            guard let link = abs.numStyleLink, abs.levels.isEmpty || abs.styleLink == nil,
                  let linkedNum = styles.numberingStyleNumId(link),
                  let linked = instances[linkedNum], linked.abstractId != absId else {
                return (absId, abs)
            }
            absId = linked.abstractId
        }
        return abstracts[absId].map { (absId, $0) }
    }

    /// A model list for `numId` (nil when it is 0 or undefined).
    func list(_ numId: Int, styles: DocxStyleSheet, parser: DocxPropertyParser, formatter: DocxFormatter) -> (list: DocList, indents: [Int: DocxPPr])? {
        guard numId > 0, let inst = instances[numId], let (absId, abs) = resolvedAbstract(numId, styles: styles) else {
            return nil
        }
        var levels: [DocListLevel] = []
        var indents: [Int: DocxPPr] = [:]
        let maxLevel = max(abs.levels.keys.max() ?? 0, inst.levelOverrides.keys.max() ?? 0)
        for i in 0...max(0, min(8, maxLevel)) {
            guard let node = inst.levelOverrides[i] ?? abs.levels[i] else {
                levels.append(DocListLevel(format: .decimal, text: "%\(i + 1).", start: 1,
                                           indent: 36 * Double(i + 1), hanging: 18))
                continue
            }
            let (level, ind) = Self.level(node, parser: parser, formatter: formatter)
            levels.append(level)
            indents[i] = ind
        }
        var list = DocList(id: numId, levels: levels, counterGroup: absId)
        list.startOverrides = inst.startOverrides
        return (list, indents)
    }

    static func level(_ node: XNode, parser: DocxPropertyParser, formatter: DocxFormatter) -> (DocListLevel, DocxPPr) {
        var l = DocListLevel()
        l.start = XVal.int(node.child(.w, "start")?.val) ?? 0
        let fmtNode = node.child(.w, "numFmt")
        l.format = format(fmtNode?.val, custom: fmtNode?.w("format"))
        let pPr = parser.pPr(node.child(.w, "pPr"))
        l.indent = pPr.indStart ?? 0
        l.hanging = -(pPr.indFirst ?? 0)
        switch (node.child(.w, "lvlJc")?.val ?? "left").lowercased() {
        case "center": l.alignment = .center
        case "right", "end": l.alignment = .end
        default: l.alignment = .start
        }
        switch (node.child(.w, "suff")?.val ?? "tab").lowercased() {
        case "space": l.suffix = .space
        case "nothing": l.suffix = .nothing
        default: l.suffix = .tab
        }
        l.isLegal = XVal.bool(node.child(.w, "isLgl")) ?? false
        if let r = XVal.int(node.child(.w, "lvlRestart")?.val) { l.restartAfterLevel = max(0, r) }

        let rPr = parser.rPr(node.child(.w, "rPr"))
        let font = formatter.font(rPr.ascii) ?? formatter.font(rPr.hAnsi)
        var text = node.child(.w, "lvlText")?.val ?? (l.format == .bullet ? "•" : "")
        var markerFont = font
        if l.format == .bullet {
            if node.child(.w, "lvlPicBulletId") != nil && text.isEmpty { text = "•" }
            let (mapped, changed) = DocxSymbols.convert(text, font: font)
            text = mapped.isEmpty ? "•" : mapped
            if changed { markerFont = nil }
        } else if let f = font, DocxSymbols.isSymbolFont(f) {
            markerFont = nil
        }
        l.text = text
        l.markerFont = markerFont
        var ind = DocxPPr()
        ind.applyIndent(pPr)
        return (l, ind)
    }

    static func format(_ value: String?, custom: String?) -> DocNumberFormat {
        switch value ?? "decimal" {
        case "decimal", "cardinalText", "decimalEnclosedCircle", "decimalEnclosedParen", "decimalEnclosedFullstop",
             "decimalFullWidth", "decimalHalfWidth": return .decimal
        case "decimalZero": return .decimalZero
        case "upperRoman": return .upperRoman
        case "lowerRoman": return .lowerRoman
        case "upperLetter": return .upperLetter
        case "lowerLetter": return .lowerLetter
        case "ordinal", "ordinalText": return .ordinal
        case "hebrew1": return .hebrew1
        case "hebrew2": return .hebrew2
        case "arabicAlpha", "arabicAbjad": return .arabicAlpha
        case "bullet": return .bullet
        case "none": return .none
        case "custom":
            if let c = custom?.trimmingCharacters(in: .whitespaces), c.hasPrefix("0") { return .decimalZero }
            return .decimal
        default: return .decimal
        }
    }
}

/// Symbol-font characters (Symbol, Wingdings) mapped to Unicode.
enum DocxSymbols {
    static let symbolFonts: Set<String> = ["symbol", "wingdings", "wingdings 2", "wingdings 3", "webdings",
                                           "zapf dingbats", "zapfdingbats", "ms outlook"]

    static func isSymbolFont(_ family: String?) -> Bool {
        guard let family else { return false }
        return symbolFonts.contains(family.lowercased())
    }

    /// Low byte → Unicode, per font.
    static let wingdings: [UInt32: String] = [
        0x21: "✏", 0x22: "✂", 0x23: "✁", 0x28: "☎", 0x2A: "✉", 0x36: "⌛", 0x37: "⌨", 0x3F: "✍",
        0x41: "✌", 0x43: "👍", 0x44: "👎", 0x45: "☜", 0x46: "☞", 0x4A: "☺", 0x4B: "😐", 0x4C: "☹",
        0x4E: "☠", 0x52: "☼", 0x54: "❄", 0x58: "✠", 0x59: "✡", 0x5B: "☯", 0x5C: "ॐ",
        0x6C: "●", 0x6D: "❍", 0x6E: "■", 0x6F: "□", 0x70: "◻", 0x71: "❑", 0x72: "❒", 0x73: "⬧",
        0x74: "⧫", 0x75: "◆", 0x76: "❖", 0x77: "⬥", 0x78: "⌧", 0x7B: "❀", 0x7C: "✿",
        0x9F: "•", 0xA0: "▪", 0xA1: "○", 0xA2: "⭕", 0xA4: "◉", 0xA6: "◘", 0xA7: "▪", 0xA8: "◻",
        0xAB: "★", 0xB2: "✧", 0xB6: "✪", 0xD5: "⌫", 0xD8: "➢", 0xDF: "←", 0xE0: "→", 0xE1: "↑",
        0xE2: "↓", 0xE8: "➔", 0xEF: "⇦", 0xF0: "⇨", 0xF1: "⇧", 0xF2: "⇩", 0xFB: "✗", 0xFC: "✓",
        0xFD: "☒", 0xFE: "☑",
    ]

    static let symbol: [UInt32: String] = {
        var m: [UInt32: String] = [
            0x22: "∀", 0x24: "∃", 0x27: "∋", 0x2A: "∗", 0x2D: "−", 0x40: "≅", 0x5C: "∴", 0x5E: "⊥",
            0x7E: "∼", 0xA1: "ϒ", 0xA2: "′", 0xA3: "≤", 0xA4: "⁄", 0xA5: "∞", 0xA6: "ƒ", 0xA7: "♣",
            0xA8: "♦", 0xA9: "♥", 0xAA: "♠", 0xAB: "↔", 0xAC: "←", 0xAD: "↑", 0xAE: "→", 0xAF: "↓",
            0xB0: "°", 0xB1: "±", 0xB2: "″", 0xB3: "≥", 0xB4: "×", 0xB5: "∝", 0xB6: "∂", 0xB7: "•",
            0xB8: "÷", 0xB9: "≠", 0xBA: "≡", 0xBB: "≈", 0xBC: "…", 0xBF: "↵", 0xC0: "ℵ", 0xC4: "⊗",
            0xC5: "⊕", 0xC6: "∅", 0xC7: "∩", 0xC8: "∪", 0xC9: "⊃", 0xCA: "⊇", 0xCB: "⊄", 0xCC: "⊂",
            0xCD: "⊆", 0xCE: "∈", 0xCF: "∉", 0xD0: "∠", 0xD1: "∇", 0xD2: "®", 0xD3: "©", 0xD4: "™",
            0xD5: "∏", 0xD6: "√", 0xD7: "⋅", 0xD8: "¬", 0xD9: "∧", 0xDA: "∨", 0xDB: "⇔", 0xDC: "⇐",
            0xDD: "⇑", 0xDE: "⇒", 0xDF: "⇓", 0xE0: "◊", 0xE1: "〈", 0xE5: "∑", 0xF1: "〉", 0xF2: "∫",
        ]
        let upper = Array("ΑΒΧΔΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖ")
        let lower = Array("αβχδεφγηιϕκλμνοπθρστυϖωξψζ")
        for (i, ch) in upper.enumerated() { m[0x41 + UInt32(i)] = String(ch) }
        for (i, ch) in lower.enumerated() { m[0x61 + UInt32(i)] = String(ch) }
        return m
    }()

    /// Unicode for a symbol-font code (0x00–0xFF or the U+F000 private-use form).
    static func map(_ code: UInt32, font: String?) -> String? {
        let low = (code >= 0xF000 && code <= 0xF0FF) ? code - 0xF000 : code
        guard low <= 0xFF else { return nil }
        switch font?.lowercased() {
        case "symbol"?: return symbol[low]
        case "wingdings"?: return wingdings[low]
        case nil:
            // No font: only the private-use forms Word uses for its standard bullets.
            guard code >= 0xF000 else { return nil }
            return [0xB7: "•", 0xA7: "▪", 0xFC: "✓", 0xD8: "➢", 0x76: "❖", 0xE8: "➔", 0x6E: "■", 0x6C: "●"][low]
        default:
            return nil
        }
    }

    /// Converts bullet/sym text. Returns the text and whether any character was mapped.
    static func convert(_ text: String, font: String?) -> (String, Bool) {
        if font?.lowercased() == "courier new" && text == "o" { return ("◦", true) }
        var out = ""
        var changed = false
        for s in text.unicodeScalars {
            let v = s.value
            if (isSymbolFont(font) && v <= 0xFF) || (v >= 0xF000 && v <= 0xF0FF) {
                if let m = map(v, font: font) { out += m; changed = true; continue }
                if v >= 0xF000 && !isSymbolFont(font) { out += "•"; changed = true; continue }
            }
            out.unicodeScalars.append(s)
        }
        return (out, changed)
    }
}
