import Foundation

// MARK: - Style sheet

extension DocxWriter {

    /// Styles the writer references itself. Word identifies built-in styles by name, so a style is
    /// found by its default id, by its built-in name, or (for the defaults) by `isDefault`.
    enum StyleRole: CaseIterable {
        case normal, defaultParagraphFont, tableNormal, tableGrid, hyperlink,
             footnoteText, footnoteReference, endnoteText, endnoteReference, header, footer, listParagraph

        var defaultId: String {
            switch self {
            case .normal: return "Normal"
            case .defaultParagraphFont: return "DefaultParagraphFont"
            case .tableNormal: return "TableNormal"
            case .tableGrid: return "TableGrid"
            case .hyperlink: return "Hyperlink"
            case .footnoteText: return "FootnoteText"
            case .footnoteReference: return "FootnoteReference"
            case .endnoteText: return "EndnoteText"
            case .endnoteReference: return "EndnoteReference"
            case .header: return "Header"
            case .footer: return "Footer"
            case .listParagraph: return "ListParagraph"
            }
        }

        /// Word's (lower-case) built-in style name.
        var builtInName: String {
            switch self {
            case .normal: return "Normal"
            case .defaultParagraphFont: return "Default Paragraph Font"
            case .tableNormal: return "Normal Table"
            case .tableGrid: return "Table Grid"
            case .hyperlink: return "Hyperlink"
            case .footnoteText: return "footnote text"
            case .footnoteReference: return "footnote reference"
            case .endnoteText: return "endnote text"
            case .endnoteReference: return "endnote reference"
            case .header: return "header"
            case .footer: return "footer"
            case .listParagraph: return "List Paragraph"
            }
        }

        var kind: DocStyleKind {
            switch self {
            case .defaultParagraphFont, .hyperlink, .footnoteReference, .endnoteReference: return .character
            case .tableNormal, .tableGrid: return .table
            default: return .paragraph
            }
        }

        var isKindDefault: Bool { self == .normal || self == .defaultParagraphFont || self == .tableNormal }
    }

    /// Toggle properties: Word combines them between paragraph and character styles (§17.7.3), so
    /// when both styles set one the writer states the run's value explicitly.
    enum Toggle: Hashable { case bold, italic, caps, smallCaps, strike, dstrike }

    /// The formatting a run inherits from its styles.
    struct RunBase {
        var run: DocRun
        /// Toggles both styles set: the run's value is always written.
        var ambiguous: Set<Toggle> = []
    }

    /// The styles written to styles.xml: the model's styles (or Word's built-in set), repaired
    /// (unique ids and names, valid basedOn/next, one default per kind) and completed with the
    /// styles the writer references.
    final class StyleSheet {
        private(set) var styles: [DocStyle] = []
        private var index: [String: Int] = [:]
        private var roles: [StyleRole: String] = [:]
        /// docDefaults as a pseudo style: Normal's font, size and spacing.
        private(set) var defaults = DocStyle(id: "", name: "", kind: .paragraph)
        /// What a character style without basedOn inherits (Default Paragraph Font = the original
        /// docDefaults), used to tell which properties a character style sets.
        private(set) var characterRoot = DocRun("")
        let latinLanguage: String
        let eastAsianLanguage: String
        let bidiLanguage: String
        private let contentWidth: Double

        init(model: DocModel) {
            contentWidth = model.page.contentWidth
            let languages = Self.languages(model.defaultLanguage)
            latinLanguage = Self.nonEmpty(model.defaultLatinLanguage?.trimmingCharacters(in: .whitespaces)) ?? languages.latin
            eastAsianLanguage = Self.nonEmpty(model.defaultEastAsianLanguage?.trimmingCharacters(in: .whitespaces)) ?? latinLanguage
            bidiLanguage = languages.bidi

            let source = model.styles.isEmpty
                ? WordStyles.builtIn(bodyFont: model.defaultFontFamily, bodySize: model.defaultFontSize, rtl: model.rtlSection)
                : model.styles
            for s in source where !s.id.isEmpty && index[s.id] == nil { append(s) }

            // Find the styles the writer needs.
            for role in StyleRole.allCases {
                if role.isKindDefault, let s = styles.first(where: { $0.kind == role.kind && $0.isDefault }) {
                    roles[role] = s.id
                } else if let i = index[role.defaultId], styles[i].kind == role.kind {
                    roles[role] = role.defaultId
                } else if let s = styles.first(where: { $0.kind == role.kind && $0.name.lowercased() == role.builtInName.lowercased() }) {
                    roles[role] = s.id
                }
            }

            // Normal first: everything else is derived from it.
            if roles[.normal] == nil {
                var normal = WordStyles.builtIn(bodyFont: model.defaultFontFamily, bodySize: model.defaultFontSize,
                                                rtl: model.rtlSection).normal
                    ?? DocStyle(id: "Normal", name: "Normal", kind: .paragraph)
                normal.id = uniqueId("Normal")
                normal.basedOn = nil
                insertFirst(normal)
                roles[.normal] = normal.id
            }
            var normal = styles[index[roles[.normal]!]!]
            if normal.run.fontFamily == nil || normal.run.fontFamily?.isEmpty == true { normal.run.fontFamily = model.defaultFontFamily }
            if normal.run.fontSize == nil { normal.run.fontSize = model.defaultFontSize }
            styles[index[normal.id]!] = normal

            defaults.paragraph.spaceBefore = normal.paragraph.spaceBefore
            defaults.paragraph.spaceAfter = normal.paragraph.spaceAfter
            defaults.paragraph.lineSpacingRule = normal.paragraph.lineSpacingRule
            defaults.paragraph.lineHeightMultiple = normal.paragraph.lineHeightMultiple
            defaults.paragraph.lineSpacingPoints = normal.paragraph.lineSpacingPoints
            defaults.run.fontFamily = normal.run.fontFamily
            defaults.run.fontSize = normal.run.fontSize
            defaults.run.csFontFamily = normal.run.csFontFamily
            defaults.run.csFontSize = normal.run.csFontSize

            characterRoot = defaults.run
            if let id = roles[.defaultParagraphFont], let dpf = style(id) {
                if let f = Self.nonEmpty(dpf.run.fontFamily) { characterRoot.fontFamily = f; characterRoot.csFontFamily = dpf.run.csFontFamily }
                if let s = dpf.run.fontSize { characterRoot.fontSize = s; characterRoot.csFontSize = dpf.run.csFontSize }
            }

            for role in StyleRole.allCases where roles[role] == nil {
                let s = synthesize(role, normal: normal)
                append(s)
                roles[role] = s.id
            }

            // Exactly one default style per kind.
            let defaultIds: Set<String> = [roles[.normal]!, roles[.defaultParagraphFont]!, roles[.tableNormal]!]
            for i in styles.indices { styles[i].isDefault = defaultIds.contains(styles[i].id) }

            // Styles referenced by the content but not defined.
            var referenced = Referenced()
            referenced.collect(model)
            for id in referenced.paragraphs where index[id] == nil { addMissing(id, kind: .paragraph) }
            for id in referenced.characters where index[id] == nil { addMissing(id, kind: .character) }
            for id in referenced.tables where index[id] == nil { addMissing(id, kind: .table) }

            repairReferences()
            makeNamesUnique()
        }

        // MARK: Lookup

        func style(_ id: String?) -> DocStyle? {
            guard let id, let i = index[id] else { return nil }
            return styles[i]
        }

        func id(_ role: StyleRole) -> String { roles[role] ?? role.defaultId }
        func style(_ role: StyleRole) -> DocStyle { style(roles[role]) ?? DocStyle(id: role.defaultId, name: role.builtInName, kind: role.kind) }

        var normal: DocStyle { style(.normal) }

        /// The paragraph style of a paragraph (Normal for nil or unknown ids).
        func paragraphStyle(_ id: String?) -> DocStyle {
            if let s = style(id), s.kind == .paragraph { return s }
            return normal
        }

        /// The character style of a run (nil for nil, unknown or non-character ids and for Default
        /// Paragraph Font, which carries no formatting).
        func characterStyle(_ id: String?) -> DocStyle? {
            guard let s = style(id), s.kind == .character, s.id != roles[.defaultParagraphFont] else { return nil }
            return s
        }

        func tableStyleId(_ id: String?) -> String? {
            guard let s = style(id), s.kind == .table else { return nil }
            return s.id
        }

        /// The resolved formatting a style is written relative to: its basedOn style, or docDefaults.
        func base(of s: DocStyle) -> DocStyle {
            if s.kind == .character {
                var root = defaults
                root.run = characterRoot
                guard let b = s.basedOn, b != roles[.defaultParagraphFont], let bs = style(b), bs.kind == .character else {
                    return root
                }
                return bs
            }
            if let b = s.basedOn, let bs = style(b), bs.kind == s.kind { return bs }
            return defaults
        }

        /// Formatting inherited by a run in a paragraph of style `p` with character style `c`.
        func runBase(paragraph p: DocStyle, character c: DocStyle?) -> RunBase {
            var b = RunBase(run: p.run)
            b.run.content = .text("")
            guard let c, c.kind == .character, c.id != roles[.defaultParagraphFont] else { return b }
            let cr = c.run, root = characterRoot
            var ambiguous = Set<Toggle>()
            func toggle(_ t: Toggle, _ styleValue: Bool, _ rootValue: Bool, _ current: Bool) -> Bool {
                guard styleValue && !rootValue else { return current }
                if current { ambiguous.insert(t) }
                return true
            }
            let bold = toggle(.bold, cr.bold, root.bold, b.run.bold)
            let italic = toggle(.italic, cr.italic, root.italic, b.run.italic)
            let caps = toggle(.caps, cr.allCaps, root.allCaps, b.run.allCaps)
            let smallCaps = toggle(.smallCaps, cr.smallCaps, root.smallCaps, b.run.smallCaps)
            let strike = toggle(.strike, cr.strikethrough, root.strikethrough, b.run.strikethrough)
            let dstrike = toggle(.dstrike, cr.doubleStrikethrough, root.doubleStrikethrough, b.run.doubleStrikethrough)
            b.run.bold = bold
            b.run.italic = italic
            b.run.allCaps = caps
            b.run.smallCaps = smallCaps
            b.run.strikethrough = strike
            b.run.doubleStrikethrough = dstrike
            b.ambiguous = ambiguous
            // A character style that sets the font or size is written with its complex-script
            // font/size too (`w:rFonts w:cs`, `w:szCs`), so those replace the paragraph style's;
            // otherwise the paragraph style's complex-script font/size stay.
            let half = DocxWriter.halfPoints
            var csFont = DocxWriter.nonEmpty(b.run.csFontFamily) ?? b.run.fontFamily
            let styleCS = DocxWriter.nonEmpty(cr.csFontFamily) ?? DocxWriter.nonEmpty(cr.fontFamily)
            let setsFont = DocxWriter.nonEmpty(cr.fontFamily).map { $0 != root.fontFamily } ?? false
            if setsFont { b.run.fontFamily = cr.fontFamily }
            if setsFont || styleCS != (DocxWriter.nonEmpty(root.csFontFamily) ?? root.fontFamily), let styleCS { csFont = styleCS }
            b.run.csFontFamily = csFont == b.run.fontFamily ? nil : csFont
            var csSize = b.run.csFontSize ?? b.run.fontSize
            let styleCSSize = cr.csFontSize ?? cr.fontSize
            let setsSize = cr.fontSize.map { half($0) != root.fontSize.map(half) } ?? false
            if setsSize { b.run.fontSize = cr.fontSize }
            if setsSize || styleCSSize.map(half) != (root.csFontSize ?? root.fontSize).map(half), let styleCSSize { csSize = styleCSSize }
            b.run.csFontSize = csSize.map(half) == b.run.fontSize.map(half) ? nil : csSize
            if cr.hidden && !root.hidden { b.run.hidden = true }
            if DocxWriter.hex(cr.shadingHex) != DocxWriter.hex(root.shadingHex) { b.run.shadingHex = cr.shadingHex }
            if DocxWriter.hex(cr.colorHex) != DocxWriter.hex(root.colorHex) { b.run.colorHex = cr.colorHex }
            if DocxWriter.hex(cr.highlightHex) != DocxWriter.hex(root.highlightHex) { b.run.highlightHex = cr.highlightHex }
            if DocxWriter.underline(cr) != DocxWriter.underline(root) {
                b.run.underline = cr.underline
                b.run.doubleUnderline = cr.doubleUnderline
            }
            if cr.verticalAlign.signum() != root.verticalAlign.signum() { b.run.verticalAlign = cr.verticalAlign }
            if DocxWriter.tw(cr.characterSpacing) != DocxWriter.tw(root.characterSpacing) {
                b.run.characterSpacing = cr.characterSpacing
            }
            return b
        }

        // MARK: Construction helpers

        private func append(_ s: DocStyle) {
            index[s.id] = styles.count
            styles.append(s)
        }

        private func insertFirst(_ s: DocStyle) {
            styles.insert(s, at: 0)
            index = [:]
            for (i, st) in styles.enumerated() { index[st.id] = i }
        }

        private func uniqueId(_ wanted: String) -> String {
            if index[wanted] == nil { return wanted }
            var n = 1
            while index["\(wanted)\(n)"] != nil { n += 1 }
            return "\(wanted)\(n)"
        }

        private func synthesize(_ role: StyleRole, normal: DocStyle) -> DocStyle {
            var s = DocStyle(id: uniqueId(role.defaultId), name: role.builtInName, kind: role.kind)
            s.paragraph = normal.paragraph
            s.paragraph.runs = []
            s.run = role.kind == .character ? characterRoot : normal.run
            s.priority = 99
            let normalSize = normal.run.fontSize ?? 11
            switch role {
            case .normal:
                break
            case .defaultParagraphFont:
                s.priority = 1
                s.hidden = true
            case .tableNormal:
                s.hidden = true
            case .tableGrid:
                s.basedOn = roles[.tableNormal]
                s.priority = 39
            case .hyperlink:
                s.basedOn = roles[.defaultParagraphFont]
                s.run.colorHex = "0563C1"
                s.run.underline = true
            case .footnoteText, .endnoteText:
                s.basedOn = normal.id
                s.hidden = true
                s.paragraph.spaceBefore = 0
                s.paragraph.spaceAfter = 0
                s.paragraph.lineSpacingRule = .multiple
                s.paragraph.lineHeightMultiple = 1
                s.run.fontSize = (normalSize * 10 / 11 * 2).rounded() / 2
            case .footnoteReference, .endnoteReference:
                s.basedOn = roles[.defaultParagraphFont]
                s.hidden = true
                s.run.verticalAlign = 1
            case .header, .footer:
                s.basedOn = normal.id
                s.next = s.id
                s.paragraph.spaceBefore = 0
                s.paragraph.spaceAfter = 0
                s.paragraph.lineSpacingRule = .multiple
                s.paragraph.lineHeightMultiple = 1
                s.paragraph.tabStops = [DocTabStop(position: (contentWidth / 2).rounded(), kind: .center),
                                        DocTabStop(position: contentWidth.rounded(), kind: .end)]
            case .listParagraph:
                s.basedOn = normal.id
                s.priority = 34
                s.inGallery = true
                s.paragraph.startIndent = 36
                s.paragraph.contextualSpacing = true
            }
            return s
        }

        /// A style the content uses that the style list lacks: it gets its parent's formatting.
        private func addMissing(_ id: String, kind: DocStyleKind) {
            var s = DocStyle(id: id, name: id, kind: kind)
            switch kind {
            case .paragraph:
                s.basedOn = roles[.normal]
                s.paragraph = normal.paragraph
                s.run = normal.run
                s.inGallery = true
            case .character:
                s.basedOn = roles[.defaultParagraphFont]
                s.run = characterRoot
            case .table:
                s.basedOn = roles[.tableNormal]
            }
            append(s)
        }

        /// Drops basedOn/next references that are missing, of another kind or circular.
        private func repairReferences() {
            for i in styles.indices {
                if let b = styles[i].basedOn {
                    var ok = b != styles[i].id && index[b].map { styles[$0].kind == styles[i].kind } == true
                    if ok {
                        var seen: Set<String> = [styles[i].id]
                        var current: String? = b
                        while let c = current, let ci = index[c] {
                            if seen.contains(c) { ok = false; break }
                            seen.insert(c)
                            current = styles[ci].basedOn
                        }
                    }
                    if !ok { styles[i].basedOn = nil }
                }
                if styles[i].id == roles[.defaultParagraphFont] { styles[i].basedOn = nil }
                if let n = styles[i].next {
                    let ok = styles[i].kind == .paragraph && index[n].map { styles[$0].kind == .paragraph } == true
                    if !ok { styles[i].next = nil }
                }
            }
        }

        /// Word merges styles that share a name: keep names unique.
        private func makeNamesUnique() {
            var used: Set<String> = []
            for i in styles.indices {
                var name = styles[i].name.isEmpty ? styles[i].id : styles[i].name
                if used.contains(name.lowercased()) {
                    let base = name
                    name = "\(base) (\(styles[i].id))"
                    var n = 2
                    while used.contains(name.lowercased()) { name = "\(base) \(n)"; n += 1 }
                }
                used.insert(name.lowercased())
                styles[i].name = name
            }
        }

        static func languages(_ language: String?) -> (latin: String, bidi: String) {
            let lang = language?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !lang.isEmpty else { return ("en-US", "he-IL") }
            let primary = lang.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            let rtlLanguages: Set<String> = ["he", "iw", "yi", "ar", "fa", "ur", "ps", "dv", "ug", "syr", "ckb", "sd"]
            return rtlLanguages.contains(primary) ? ("en-US", lang) : (lang, "he-IL")
        }

        static func nonEmpty(_ s: String?) -> String? { DocxWriter.nonEmpty(s) }
    }

    /// Style ids used by paragraphs, runs and tables anywhere in the document.
    struct Referenced {
        var paragraphs: [String] = []
        var characters: [String] = []
        var tables: [String] = []
        private var seen: Set<String> = []

        private mutating func add(_ id: String?, _ kind: DocStyleKind) {
            guard let id, !id.isEmpty, !seen.contains("\(kind.rawValue):\(id)") else { return }
            seen.insert("\(kind.rawValue):\(id)")
            switch kind {
            case .paragraph: paragraphs.append(id)
            case .character: characters.append(id)
            case .table: tables.append(id)
            }
        }

        mutating func collect(_ model: DocModel) {
            blocks(model.blocks)
            var sets = [model.headers, model.footers]
            for case .paragraph(let p) in model.blocks {
                if let s = p.section { sets += [s.headers, s.footers] }
            }
            for set in sets {
                for b in [set.primary, set.first, set.even] { if let b { blocks(b) } }
            }
        }

        private mutating func blocks(_ bs: [DocBlock]) {
            for b in bs {
                switch b {
                case .paragraph(let p): paragraph(p)
                case .table(let t):
                    add(t.styleId, .table)
                    for c in t.cells {
                        for p in c.paragraphs { paragraph(p) }
                        blocks(c.nestedBlocks)
                    }
                }
            }
        }

        private mutating func paragraph(_ p: DocParagraph) {
            add(p.styleId, .paragraph)
            add(p.markRun?.styleId, .character)
            for r in p.runs {
                add(r.styleId, .character)
                if case .note(let n) = r.content { blocks(n.blocks) }
            }
        }
    }

    // MARK: - styles.xml

    func stylesXML(_ ctx: Context) -> String {
        let sheet = ctx.styles
        let d = sheet.defaults
        var x = Self.xmlDeclaration + "<w:styles xmlns:w=\"\(Self.wNS)\"><w:docDefaults><w:rPrDefault><w:rPr>"
        if let f = d.run.fontFamily { x += Self.rFonts(f, cs: d.run.csFontFamily) }
        if let s = d.run.fontSize {
            let hp = Self.halfPoints(s)
            x += "<w:sz w:val=\"\(hp)\"/><w:szCs w:val=\"\(d.run.csFontSize.map(Self.halfPoints) ?? hp)\"/>"
        }
        let latin = Self.esc(sheet.latinLanguage), eastAsian = Self.esc(sheet.eastAsianLanguage)
        x += "<w:lang w:val=\"\(latin)\" w:eastAsia=\"\(eastAsian)\" w:bidi=\"\(Self.esc(sheet.bidiLanguage))\"/>"
        x += "</w:rPr></w:rPrDefault><w:pPrDefault><w:pPr>"
        x += spacingElement(d.paragraph, base: nil)
        x += "</w:pPr></w:pPrDefault></w:docDefaults>"
        for s in sheet.styles { x += styleXML(s, sheet, numbering: ctx.numbering) }
        return x + "</w:styles>"
    }

    /// One `w:style`, children in CT_Style order. Formatting is written relative to the basedOn
    /// style (styles are fully resolved, so only the differences are needed).
    func styleXML(_ s: DocStyle, _ sheet: StyleSheet, numbering: NumberingPlan) -> String {
        var x = "<w:style w:type=\"\(s.kind.rawValue)\""
        if s.isDefault { x += " w:default=\"1\"" }
        x += " w:styleId=\"\(Self.esc(s.id))\"><w:name w:val=\"\(Self.esc(s.name))\"/>"
        if let b = s.basedOn { x += "<w:basedOn w:val=\"\(Self.esc(b))\"/>" }
        if let n = s.next { x += "<w:next w:val=\"\(Self.esc(n))\"/>" }
        x += "<w:uiPriority w:val=\"\(max(0, min(99, s.priority)))\"/>"
        if s.hidden { x += "<w:semiHidden/><w:unhideWhenUsed/>" }
        if s.inGallery { x += "<w:qFormat/>" }
        let base = sheet.base(of: s)
        switch s.kind {
        case .paragraph:
            var o = ParagraphOptions()
            if s.headingLevel != base.headingLevel {
                o.outlineLevel = s.headingLevel > 0 ? min(8, s.headingLevel - 1) : 9
            }
            // A numbered style (Word's "List Bullet" …).
            if s.paragraph.list != base.paragraph.list {
                if let ref = s.paragraph.list, let n = numbering.reference(ref) {
                    o.plainNumbering = (n.level, n.numId)
                } else if base.paragraph.list.flatMap({ numbering.reference($0) }) != nil {
                    o.plainNumbering = (0, 0)
                }
            }
            let ppr = paragraphPropertyElements(s.paragraph, base: base.paragraph, o)
            if !ppr.isEmpty { x += "<w:pPr>\(ppr)</w:pPr>" }
            x += runProperties(s.run, base: RunBase(run: base.run))
        case .character:
            if s.id != sheet.id(.defaultParagraphFont) { x += runProperties(s.run, base: RunBase(run: base.run)) }
        case .table:
            // Table formatting is written on each table; the styles carry Word's standard tblPr.
            if s.id == sheet.id(.tableNormal) {
                x += "<w:tblPr><w:tblInd w:w=\"0\" w:type=\"dxa\"/><w:tblCellMar><w:top w:w=\"0\" w:type=\"dxa\"/>"
                x += "<w:left w:w=\"108\" w:type=\"dxa\"/><w:bottom w:w=\"0\" w:type=\"dxa\"/>"
                x += "<w:right w:w=\"108\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr>"
            } else if s.id == sheet.id(.tableGrid) {
                let b = "w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\""
                x += "<w:tblPr><w:tblBorders><w:top \(b)/><w:left \(b)/><w:bottom \(b)/><w:right \(b)/>"
                x += "<w:insideH \(b)/><w:insideV \(b)/></w:tblBorders></w:tblPr>"
            }
        }
        return x + "</w:style>"
    }
}
