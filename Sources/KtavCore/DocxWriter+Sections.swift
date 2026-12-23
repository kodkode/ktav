import Foundation

// MARK: - Sections, headers and footers

extension DocxWriter {

    /// The final section: the document-level page setup, headers/footers and numbering.
    static func finalSection(_ model: DocModel) -> DocSection {
        var s = DocSection(start: .nextPage, page: model.page, headerDistance: model.headerDistance,
                   footerDistance: model.footerDistance, headers: model.headers, footers: model.footers,
                   differentFirstPage: model.differentFirstPage, pageNumberStart: model.pageNumberStart,
                   pageNumberFormat: model.pageNumberFormat, columns: model.columns, rtl: model.rtlSection)
        s.extraXML = model.sectionExtraXML
        return s
    }

    /// The sections of the body in order: each section-ending paragraph's `section` (or, without
    /// one, the document-level setup), then the final section. When no paragraph carries a
    /// `section` (a model made by an editor that only knows one page setup), `pageNumberStart` and
    /// Ktav's legacy start number are the number of the first page and go to the first section.
    static func bodySections(_ model: DocModel) -> (sections: [DocSection], final: DocSection) {
        var sections: [DocSection] = []
        var legacyOnly = true
        for case .paragraph(let p) in model.blocks where p.sectionBreak != nil {
            if let s = p.section {
                sections.append(s)
                legacyOnly = false
            } else {
                var s = finalSection(model)
                s.pageNumberStart = nil
                sections.append(s)
            }
        }
        var final = finalSection(model)
        if legacyOnly {
            let hf = model.headerFooter
            let start = model.pageNumberStart ?? (hf.startNumber != 1 ? hf.startNumber : nil)
            final.pageNumberStart = sections.isEmpty ? start : nil
            if !sections.isEmpty { sections[0].pageNumberStart = start }
        }
        return (sections, final)
    }

    /// `w:sectPr`, children in CT_SectPr order.
    /// - Parameter type: `w:type` (how this section starts); nil = not written (next page).
    func sectionPropertiesXML(_ section: DocSection, _ model: DocModel, _ ctx: Context, type: DocSectionBreak?) -> String {
        let hf = model.headerFooter
        var x = "<w:sectPr>" + headerFooterReferences(section, model, ctx)
        if let type { x += "<w:type w:val=\"\(type.rawValue)\"/>" }
        let g = section.page
        x += "<w:pgSz w:w=\"\(max(240, Self.twWidth(g.width)))\" w:h=\"\(max(240, Self.twWidth(g.height)))\""
        if g.orientation == .landscape { x += " w:orient=\"landscape\"" }
        x += "/>"
        x += "<w:pgMar w:top=\"\(Self.tw(g.margins.top))\" w:right=\"\(Self.twWidth(g.margins.right))\""
        x += " w:bottom=\"\(Self.tw(g.margins.bottom))\" w:left=\"\(Self.twWidth(g.margins.left))\""
        x += " w:header=\"\(Self.twWidth(section.headerDistance))\" w:footer=\"\(Self.twWidth(section.footerDistance))\" w:gutter=\"0\"/>"
        // Properties kept verbatim, each at its CT_SectPr position.
        let extra = section.extraXML ?? ""
        x += Self.rawElement("pgBorders", in: extra) + Self.rawElement("lnNumType", in: extra)
        var numbering = ""
        if let f = section.pageNumberFormat, f != .decimal { numbering += " w:fmt=\"\(f.rawValue)\"" }
        if let start = section.pageNumberStart { numbering += " w:start=\"\(max(0, start))\"" }
        if !numbering.isEmpty { x += "<w:pgNumType\(numbering)/>" }
        x += Self.columnsXML(section.columns)
        x += Self.rawElement("vAlign", in: extra)
        // Legacy headers: Ktav's own first-page option, or the model's when there are none.
        let titlePg = ctx.richHeaders ? section.differentFirstPage
            : (hf.differentFirstPage || (hf.isEmpty && section.differentFirstPage))
        if titlePg { x += "<w:titlePg/>" }
        if section.rtl { x += "<w:bidi/>" }
        return x + "</w:sectPr>"
    }

    /// The `w:<name>` element in raw XML kept from a file (`DocSection.extraXML`), or "".
    static func rawElement(_ name: String, in xml: String) -> String {
        let open = "<w:\(name)"
        var searchStart = xml.startIndex
        while let start = xml.range(of: open, range: searchStart..<xml.endIndex) {
            searchStart = start.upperBound
            // The name must end here ("<w:vAlign" is not "<w:vAlignX").
            guard start.upperBound < xml.endIndex, " />".contains(xml[start.upperBound]) else { continue }
            guard let close = xml.range(of: ">", range: start.upperBound..<xml.endIndex) else { return "" }
            if xml[..<close.lowerBound].hasSuffix("/") { return String(xml[start.lowerBound..<close.upperBound]) }
            guard let end = xml.range(of: "</w:\(name)>", range: close.upperBound..<xml.endIndex) else { return "" }
            return String(xml[start.lowerBound..<end.upperBound])
        }
        return ""
    }

    /// `w:cols` for more than one column ("" otherwise).
    static func columnsXML(_ columns: DocColumns?) -> String {
        guard let c = columns else { return "" }
        let sep = c.separator ? " w:sep=\"1\"" : ""
        let space = twWidth(c.space)
        let widths = c.widths.prefix(63)
        if widths.count > 1 {
            var x = "<w:cols w:num=\"\(widths.count)\"\(sep) w:space=\"\(space)\" w:equalWidth=\"0\">"
            for (i, w) in widths.enumerated() {
                x += "<w:col w:w=\"\(twWidth(w))\"" + (i < widths.count - 1 ? " w:space=\"\(space)\"" : "") + "/>"
            }
            return x + "</w:cols>"
        }
        guard c.count > 1 else { return "" }
        return "<w:cols w:num=\"\(min(63, c.count))\"\(sep) w:space=\"\(space)\"/>"
    }

    /// headerReference/footerReference elements of a section. Every section states all the
    /// header/footer types the document uses (a blank part where it has none), so nothing depends
    /// on Word's inheritance from the previous section; identical contents share one part.
    func headerFooterReferences(_ section: DocSection, _ model: DocModel, _ ctx: Context) -> String {
        guard ctx.richHeaders else {
            if let refs = ctx.legacyReferences { return refs }
            let refs = legacyHeaderFooterReferences(model, ctx)
            ctx.legacyReferences = refs
            return refs
        }
        var refs = ""
        for (isHeader, set) in [(true, section.headers), (false, section.footers)] {
            let element = isHeader ? "headerReference" : "footerReference"
            let used = isHeader ? ctx.headerTypes : ctx.footerTypes
            func add(_ type: String, _ blocks: [DocBlock]) {
                let id = richHeaderFooterPart(header: isHeader, type: type, blocks: blocks, contentWidth: section.page.contentWidth, ctx)
                refs += "<w:\(element) w:type=\"\(type)\" r:id=\"\(id)\"/>"
            }
            if let primary = set.primary { add("default", primary) } else if used.contains("default") { add("default", []) }
            // Blank parts where Word would otherwise reuse a header for the first/even pages.
            if let even = set.even { add("even", even) }
            else if used.contains("even") || (model.evenAndOddHeaders && !set.isEmpty) { add("even", []) }
            if let first = set.first { add("first", first) }
            else if used.contains("first") || (section.differentFirstPage && !set.isEmpty) { add("first", []) }
        }
        return refs
    }

    /// The relationship id of a header/footer part with these contents (written on first use).
    func richHeaderFooterPart(header: Bool, type: String, blocks: [DocBlock], contentWidth: Double, _ ctx: Context) -> String {
        if let existing = ctx.headerFooterParts.first(where: { $0.header == header && $0.type == type && $0.blocks == blocks }) {
            return existing.rid
        }
        let rid = addRichHeaderFooterPart(header: header, blocks: blocks, contentWidth: contentWidth, ctx)
        ctx.headerFooterParts.append((header, type, blocks, rid))
        return rid
    }

    func addRichHeaderFooterPart(header: Bool, blocks: [DocBlock], contentWidth: Double, _ ctx: Context) -> String {
        let kind = header ? "header" : "footer"
        let n = ctx.parts.filter { $0.kind == kind }.count + 1
        let file = "\(kind)\(n).xml"
        let root = header ? "w:hdr" : "w:ftr"
        let rels = Context.Relationships()
        let content: String
        if blocks.isEmpty {
            content = emptyParagraphXML(ctx, styleId: ctx.styles.id(header ? .header : .footer))
        } else {
            content = ctx.inPart(rels, .header) { blocksXML(blocks, ctx, contentWidth: contentWidth) }
        }
        let xml = Self.xmlDeclaration + "<\(root) \(Self.contentNamespaces)>\(content)</\(root)>"
        ctx.parts.append(.init(file: file, kind: kind, xml: xml, contentType: "\(Self.wordContentType).\(kind)+xml", rels: rels.list))
        return ctx.documentRels.add(type: kind, target: file)
    }

    // MARK: Legacy (HeaderFooterSettings)

    /// Ktav's simple header/footer (three slots and a page number), as written by earlier versions.
    func legacyHeaderFooterReferences(_ model: DocModel, _ ctx: Context) -> String {
        let hf = model.headerFooter
        guard !hf.isEmpty else { return "" }
        var refs = ""
        let hasHeader = !hf.headerText.isEmpty || hf.pageNumberPosition.isHeader
        let hasFooter = !hf.footerText.isEmpty || hf.pageNumberPosition.isFooter
        if hasHeader {
            let id = addLegacyHeaderFooterPart(header: true, first: false, model, ctx)
            refs += "<w:headerReference w:type=\"default\" r:id=\"\(id)\"/>"
        }
        if hasFooter {
            let id = addLegacyHeaderFooterPart(header: false, first: false, model, ctx)
            refs += "<w:footerReference w:type=\"default\" r:id=\"\(id)\"/>"
        }
        if hf.differentFirstPage {
            let h = addLegacyHeaderFooterPart(header: true, first: true, model, ctx)
            let f = addLegacyHeaderFooterPart(header: false, first: true, model, ctx)
            refs += "<w:headerReference w:type=\"first\" r:id=\"\(h)\"/><w:footerReference w:type=\"first\" r:id=\"\(f)\"/>"
        }
        return refs
    }

    /// Slot templates (left, center, right) with page-number placeholders still unexpanded.
    static func slotTemplates(_ hf: HeaderFooterSettings, header: Bool) -> [String] {
        var slots = ["", "", ""]
        let text = header ? hf.headerText : hf.footerText
        let align = max(0, min(2, header ? hf.headerAlignment : hf.footerAlignment))
        if !text.isEmpty { slots[align] = text }
        let pos = hf.pageNumberPosition
        if (header && pos.isHeader) || (!header && pos.isFooter) {
            let idx: Int
            switch pos {
            case .headerLeft, .footerLeft: idx = 0
            case .headerRight, .footerRight: idx = 2
            default: idx = 1
            }
            slots[idx] = slots[idx].isEmpty ? hf.pageNumberFormat : slots[idx] + "  " + hf.pageNumberFormat
        }
        return slots
    }

    func addLegacyHeaderFooterPart(header: Bool, first: Bool, _ model: DocModel, _ ctx: Context) -> String {
        let kind = header ? "header" : "footer"
        let n = ctx.parts.filter { $0.kind == kind }.count + 1
        let file = "\(kind)\(n).xml"
        let root = header ? "w:hdr" : "w:ftr"
        let slots = first ? ["", "", ""] : Self.slotTemplates(model.headerFooter, header: header)
        let width = model.page.contentWidth
        let size = max(8, model.defaultFontSize - 2)
        var run = DocRun("")
        run.fontFamily = model.defaultFontFamily
        run.fontSize = size
        // Absolute formatting, as in earlier versions (these parts do not depend on the styles).
        func props(_ rtl: Bool, _ language: String?, _ complexAsShown: Bool = false) -> String {
            runProperties(run, base: nil, RunOptions(rtl: rtl, bidiLanguage: language))
        }

        // Hebrew header/footer text goes into a right-to-left paragraph so that fields (page
        // numbers) are ordered correctly by every consumer. In a bidi paragraph the logical order
        // runs from the right edge, so the visual slots are written right → center → left.
        let rtl = slots.contains { BidiDetector.containsRTL($0) }
        let ordered = rtl ? Array(slots.reversed()) : slots
        var p = "<w:p><w:pPr><w:tabs><w:tab w:val=\"center\" w:pos=\"\(Self.tw(width / 2))\"/><w:tab w:val=\"right\" w:pos=\"\(Self.tw(width))\"/></w:tabs>"
        p += "\(rtl ? "<w:bidi/>" : "")<w:spacing w:before=\"0\" w:after=\"0\" w:line=\"240\" w:lineRule=\"auto\"/></w:pPr>"
        for (i, template) in ordered.enumerated() {
            if i > 0 { p += "<w:r><w:tab/></w:r>" }
            for piece in HeaderFooterSettings.pieces(template) {
                switch piece {
                case .text(let t):
                    p += textRunsXML(t, paragraphRTL: rtl, properties: props)
                case .pageField:
                    p += "<w:fldSimple w:instr=\" PAGE \"><w:r>\(props(false, nil))<w:t>1</w:t></w:r></w:fldSimple>"
                case .pageCountField:
                    p += "<w:fldSimple w:instr=\" NUMPAGES \"><w:r>\(props(false, nil))<w:t>1</w:t></w:r></w:fldSimple>"
                }
            }
        }
        p += "</w:p>"
        let xml = Self.xmlDeclaration + "<\(root) xmlns:w=\"\(Self.wNS)\" xmlns:r=\"\(Self.rNS)\">\(p)</\(root)>"
        ctx.parts.append(.init(file: file, kind: kind, xml: xml, contentType: "\(Self.wordContentType).\(kind)+xml", rels: []))
        return ctx.documentRels.add(type: kind, target: file)
    }
}
