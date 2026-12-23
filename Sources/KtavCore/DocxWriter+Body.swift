import Foundation

// MARK: - document.xml, paragraphs and runs

extension DocxWriter {

    /// Options for writing a paragraph.
    struct BlockOptions {
        /// Style id used when a paragraph has no style (FootnoteText in notes).
        var defaultStyle: String?
        /// Runs inserted at the start of the paragraph (the footnoteRef mark of a note).
        var prefix = ""
        /// Complete `<w:sectPr>` for a paragraph that ends a section.
        var sectionProperties = ""
        /// `DocComplexField.id` the next paragraph with runs starts with (see `nextFieldIds`): a
        /// field still open at the end of this paragraph stays open when it is this one.
        var continuingFieldId: Int?

        init(defaultStyle: String? = nil, prefix: String = "", sectionProperties: String = "") {
            self.defaultStyle = defaultStyle
            self.prefix = prefix
            self.sectionProperties = sectionProperties
        }
    }

    func bodyXML(_ model: DocModel, _ ctx: Context) -> String {
        var x = Self.xmlDeclaration + "<w:document \(Self.contentNamespaces)><w:body>"
        // Each section-ending paragraph carries its own section's properties. A paragraph's
        // sectionBreak says how the *next* section starts; Word stores that as the w:type of the
        // next section's sectPr (ECMA-376 §17.6.22). The first section's type is its own `start`.
        let (sections, finalSection) = Self.bodySections(model)
        var sectionIndex = 0
        var pendingType: DocSectionBreak?
        var needsClosingParagraph = model.blocks.isEmpty
        func width() -> Double { (sectionIndex < sections.count ? sections[sectionIndex] : finalSection).page.contentWidth }
        let nextFields = Self.nextFieldIds(model.blocks)
        var openField: DocComplexField?
        for (k, block) in model.blocks.enumerated() {
            switch block {
            case .paragraph(let p):
                var o = BlockOptions()
                o.continuingFieldId = nextFields[k]
                if let br = p.sectionBreak, sectionIndex < sections.count {
                    let section = sections[sectionIndex]
                    let type = sectionIndex == 0 ? (section.start == .nextPage ? nil : section.start) : pendingType
                    o.sectionProperties = sectionPropertiesXML(section, model, ctx, type: type)
                    sectionIndex += 1
                    pendingType = br
                }
                x += paragraphXML(p, ctx, o, openField: &openField)
                // A section must contain a paragraph: one after a final section break.
                needsClosingParagraph = p.sectionBreak != nil
            case .table(let t):
                x += tableXML(t, ctx, contentWidth: width())
                needsClosingParagraph = true   // Word requires a paragraph after a final table
            }
        }
        if needsClosingParagraph { x += "<w:p/>" }
        x += sectionPropertiesXML(finalSection, model, ctx, type: sections.isEmpty ? nil : pendingType)
        x += "</w:body></w:document>"
        return x
    }

    /// Paragraphs and tables of a header, footer, note or table cell. The result always ends with
    /// a paragraph (Word requires one at the end of these containers).
    func blocksXML(_ blocks: [DocBlock], _ ctx: Context, contentWidth: Double, defaultStyle: String? = nil,
                   firstParagraphPrefix: String = "") -> String {
        var x = ""
        var prefix = firstParagraphPrefix
        var endsWithParagraph = false
        let nextFields = Self.nextFieldIds(blocks)
        var openField: DocComplexField?
        for (k, block) in blocks.enumerated() {
            switch block {
            case .paragraph(let p):
                var o = BlockOptions(defaultStyle: defaultStyle, prefix: prefix)
                o.continuingFieldId = nextFields[k]
                x += paragraphXML(p, ctx, o, openField: &openField)
                prefix = ""
                endsWithParagraph = true
            case .table(let t):
                if !prefix.isEmpty {
                    x += emptyParagraphXML(ctx, styleId: defaultStyle, content: prefix)
                    prefix = ""
                }
                x += tableXML(t, ctx, contentWidth: contentWidth)
                endsWithParagraph = false
            }
        }
        if !endsWithParagraph || !prefix.isEmpty { x += emptyParagraphXML(ctx, styleId: defaultStyle, content: prefix) }
        return x
    }

    /// A paragraph with only a style (and optional runs).
    func emptyParagraphXML(_ ctx: Context, styleId: String?, content: String = "") -> String {
        let style = ctx.styles.paragraphStyle(styleId)
        let ppr = style.id == ctx.styles.normal.id ? "" : "<w:pPr><w:pStyle w:val=\"\(Self.esc(style.id))\"/></w:pPr>"
        if ppr.isEmpty && content.isEmpty { return "<w:p/>" }
        return "<w:p>\(ppr)\(content)</w:p>"
    }

    /// For each block, the `DocComplexField.id` of the first run of the next paragraph that has
    /// runs (nil when a table comes first, or that run is not part of a field).
    static func nextFieldIds(_ blocks: [DocBlock]) -> [Int?] {
        var out = [Int?](repeating: nil, count: blocks.count)
        var next: Int?
        for k in blocks.indices.reversed() {
            out[k] = next
            switch blocks[k] {
            case .paragraph(let p): if let first = p.runs.first { next = first.complexField?.id }
            case .table: next = nil
            }
        }
        return out
    }

    /// A paragraph on its own: a field in it is closed at its end.
    func paragraphXML(_ p: DocParagraph, _ ctx: Context, _ o: BlockOptions = BlockOptions()) -> String {
        var open: DocComplexField?
        var options = o
        options.continuingFieldId = nil
        return paragraphXML(p, ctx, options, openField: &open)
    }

    /// - Parameter openField: the field (`DocRun.complexField`) open when the paragraph starts;
    ///   on return, the field left open for the next paragraph (`o.continuingFieldId`).
    func paragraphXML(_ p: DocParagraph, _ ctx: Context, _ o: BlockOptions, openField: inout DocComplexField?) -> String {
        let sheet = ctx.styles
        let style = sheet.paragraphStyle(p.styleId ?? o.defaultStyle)
        var po = ParagraphOptions()
        po.styleId = style.id == sheet.normal.id ? nil : style.id
        po.alwaysWriteDirection = true
        if let ref = p.list {
            po.numbering = ctx.numbering.reference(ref)
        }
        if po.numbering == nil, let styleList = style.paragraph.list, ctx.numbering.reference(styleList) != nil {
            po.plainNumbering = (0, 0)   // the style is numbered, this paragraph is not
        }
        if let mark = p.markRun {
            let cs = sheet.characterStyle(mark.styleId)
            let base = ctx.runBase(paragraphStyle: style, characterStyle: cs)
            po.markProperties = runProperties(mark, base: base, RunOptions(characterStyle: cs?.id, rtl: p.isRTL))
        }
        po.sectionProperties = o.sectionProperties
        let ppr = paragraphPropertyElements(p, base: style.paragraph, po)

        var x = "<w:p>"
        if !ppr.isEmpty { x += "<w:pPr>\(ppr)</w:pPr>" }
        // Bookmarks span the whole paragraph.
        var bookmarkEnds = ""
        for name in p.bookmarks where !name.isEmpty {
            guard let id = ctx.bookmarkId(name) else { continue }
            x += "<w:bookmarkStart w:id=\"\(id)\" w:name=\"\(Self.esc(name))\"/>"
            bookmarkEnds = "<w:bookmarkEnd w:id=\"\(id)\"/>" + bookmarkEnds
        }
        x += o.prefix
        // Fields: fldChar begin + instruction + separate before the first run of a field, end
        // after its last one (in a later paragraph when the field spans paragraphs). They go
        // between hyperlinks, never inside one.
        var open = openField
        func switchField(to field: DocComplexField?, at run: DocRun) {
            guard open?.id != field?.id else { return }
            if open != nil { x += Self.fieldCharRun("end") }
            open = nil
            guard let field, !field.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let props = runPropertyWriter(run, ctx, style: style)(p.isRTL, nil, false)
            x += Self.fieldCharRun("begin", properties: props)
            x += "<w:r>\(props)<w:instrText xml:space=\"preserve\">\(Self.esc(field.instruction))</w:instrText></w:r>"
            x += Self.fieldCharRun("separate", properties: props)
            open = field
        }
        var i = 0
        while i < p.runs.count {
            let run = p.runs[i]
            let (link, anchor) = Self.linkTarget(run)
            switchField(to: run.complexField, at: run)
            if link != nil || anchor != nil {
                var j = i
                var inner = ""
                while j < p.runs.count, Self.linkTarget(p.runs[j]) == (link, anchor),
                      p.runs[j].complexField?.id == run.complexField?.id {
                    inner += runXML(p.runs[j], ctx, paragraph: p, style: style)
                    j += 1
                }
                if !inner.isEmpty {
                    var attrs = ""
                    if let link { attrs += " r:id=\"\(ctx.rels.link(link))\"" }
                    if let anchor { attrs += " w:anchor=\"\(Self.esc(anchor))\"" }
                    x += "<w:hyperlink\(attrs) w:history=\"1\">\(inner)</w:hyperlink>"
                }
                i = j
            } else {
                x += runXML(run, ctx, paragraph: p, style: style)
                i += 1
            }
        }
        if open != nil && open?.id != o.continuingFieldId {
            x += Self.fieldCharRun("end")
            open = nil
        }
        openField = open
        return x + bookmarkEnds + "</w:p>"
    }

    static func fieldCharRun(_ type: String, properties: String = "") -> String {
        "<w:r>\(properties)<w:fldChar w:fldCharType=\"\(type)\"/></w:r>"
    }

    /// External URL and internal anchor of a run's link ("#name" links are internal).
    static func linkTarget(_ r: DocRun) -> (link: String?, anchor: String?) {
        var link = nonEmpty(r.link), anchor = nonEmpty(r.anchor)
        if anchor == nil, let l = link, l.hasPrefix("#"), l.count > 1 {
            anchor = String(l.dropFirst())
            link = nil
        }
        return (link, anchor)
    }

    /// One model run → one or more `w:r` elements (split by script direction, tabs and breaks).
    /// The `w:rPr` of a run, for a script direction and bidi language. A note reference without a
    /// character style takes Word's note reference style, and an external link the Hyperlink
    /// style; internal links (a table of contents' entries, cross-references) write their own
    /// formatting, as Word gives them no style.
    /// The writer's last argument is `RunOptions.complexAsShown`.
    func runPropertyWriter(_ run: DocRun, _ ctx: Context, style: DocStyle)
        -> (_ rtl: Bool, _ language: String?, _ complexAsShown: Bool) -> String {
        let sheet = ctx.styles
        let explicitStyle = sheet.characterStyle(run.styleId)
        var implied: StyleRole?
        if explicitStyle == nil {
            if case .note(let n) = run.content {
                implied = n.kind == .footnote ? .footnoteReference : .endnoteReference
            } else if Self.nonEmpty(run.link) != nil && Self.nonEmpty(run.anchor) == nil
                        && !(run.link?.hasPrefix("#") ?? false) {
                implied = .hyperlink
            }
        }
        let charStyle = explicitStyle ?? implied.map { sheet.style($0) }
        let base = ctx.runBase(paragraphStyle: style, characterStyle: charStyle)
        return { rtl, language, complexAsShown in
            self.runProperties(run, base: base, RunOptions(characterStyle: charStyle?.id, implicitStyle: implied != nil,
                                                           rtl: rtl, bidiLanguage: language, complexAsShown: complexAsShown))
        }
    }

    func runXML(_ run: DocRun, _ ctx: Context, paragraph p: DocParagraph, style: DocStyle) -> String {
        let writer = runPropertyWriter(run, ctx, style: style)
        func props() -> String { writer(false, nil, false) }

        switch run.content {
        case .image(let img):
            return "<w:r>\(props())\(drawingXML(img, ctx))</w:r>"
        case .field(let f):
            return complexFieldXML(f, properties: props())
        case .note(let note):
            guard ctx.location == .body else { return "" }   // no notes inside notes or headers
            let id = addNote(note, ctx)
            let element = note.kind == .footnote ? "footnoteReference" : "endnoteReference"
            return "<w:r>\(props())<w:\(element) w:id=\"\(id)\"/></w:r>"
        case .text(let text):
            return textRunsXML(text, paragraphRTL: p.isRTL, properties: writer)
        }
    }

    /// Text → `w:r` elements: right-to-left and left-to-right script runs (`w:rtl`, Hebrew
    /// `w:lang w:bidi`), and `w:tab` / `w:br` for tabs, line breaks and page breaks. Optional and
    /// non-breaking hyphens (U+00AD, U+2011) are written as `w:softHyphen` / `w:noBreakHyphen`
    /// inside their script run, as the reader reads them (Word shows a literal U+00AD as a hyphen).
    /// - Parameter properties: the `w:rPr` for a direction, bidi language and
    ///   `RunOptions.complexAsShown` (a `w:rtl` piece without strong right-to-left characters).
    func textRunsXML(_ text: String, paragraphRTL: Bool,
                     properties: (_ rtl: Bool, _ language: String?, _ complexAsShown: Bool) -> String) -> String {
        var out = ""
        var buffer = ""
        let plainProps = properties(paragraphRTL, nil, paragraphRTL)
        func flush() {
            guard !buffer.isEmpty else { return }
            for sr in BidiDetector.scriptRuns(buffer, paragraphIsRTL: paragraphRTL) {
                let hebrew = sr.isRTL && BidiDetector.containsHebrew(sr.text)
                let props = properties(sr.isRTL, hebrew ? "he-IL" : nil, sr.isRTL && !BidiDetector.containsRTL(sr.text))
                var content = "", piece = ""
                func text() {
                    if !piece.isEmpty { content += "<w:t xml:space=\"preserve\">\(Self.esc(piece))</w:t>" }
                    piece = ""
                }
                for scalar in sr.text.unicodeScalars {
                    switch scalar.value {
                    case 0x00AD: text(); content += "<w:softHyphen/>"
                    case 0x2011: text(); content += "<w:noBreakHyphen/>"
                    default: piece.unicodeScalars.append(scalar)
                    }
                }
                text()
                out += "<w:r>\(props)\(content)</w:r>"
            }
            buffer = ""
        }
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x09: flush(); out += "<w:r>\(plainProps)<w:tab/></w:r>"
            case 0x2028, 0x0A, 0x0D, 0x0B, 0x2029: flush(); out += "<w:r>\(plainProps)<w:br/></w:r>"
            case 0x0C: flush(); out += "<w:r>\(plainProps)<w:br w:type=\"page\"/></w:r>"
            case 0xFFFC: flush()   // stray attachment placeholder without data
            default: buffer.unicodeScalars.append(scalar)
            }
        }
        flush()
        return out
    }

    static func fieldInstruction(_ kind: DocField.Kind) -> String {
        switch kind {
        case .page: return "PAGE"
        case .numPages: return "NUMPAGES"
        case .sectionPages: return "SECTIONPAGES"
        }
    }

    /// The field instruction with its number-format switch ("PAGE \* ROMAN").
    static func fieldInstruction(_ f: DocField) -> String {
        let name = fieldInstruction(f.kind)
        let format: String?
        switch f.format {
        case .upperRoman?: format = "ROMAN"
        case .lowerRoman?: format = "roman"
        case .upperLetter?: format = "ALPHABETIC"
        case .lowerLetter?: format = "alphabetic"
        case .hebrew1?: format = "hebrew1"
        case .hebrew2?: format = "hebrew2"
        case .arabicAlpha?: format = "ArabicAlpha"
        case .ordinal?: format = "Ordinal"
        case .decimal?, .decimalZero?, .bullet?, .none?, nil: format = nil
        }
        return format.map { "\(name) \\* \($0)" } ?? name
    }

    /// A complex field: begin, instruction, separate, last result, end — the same rPr on each run.
    func complexFieldXML(_ f: DocField, properties: String) -> String {
        let instr = Self.fieldInstruction(f)
        let result = f.result.isEmpty ? "1" : f.result
        return "<w:r>\(properties)<w:fldChar w:fldCharType=\"begin\"/></w:r>"
            + "<w:r>\(properties)<w:instrText xml:space=\"preserve\"> \(instr) </w:instrText></w:r>"
            + "<w:r>\(properties)<w:fldChar w:fldCharType=\"separate\"/></w:r>"
            + "<w:r>\(properties)<w:t xml:space=\"preserve\">\(Self.esc(result))</w:t></w:r>"
            + "<w:r>\(properties)<w:fldChar w:fldCharType=\"end\"/></w:r>"
    }

    /// A picture: inline, or floating with the anchor it was read with (`DocImage.anchor`).
    func drawingXML(_ img: DocImage, _ ctx: Context) -> String {
        let rid = ctx.addImage(img)
        let id = ctx.docPrId()
        let cx = Self.emu(max(1, img.widthPoints)), cy = Self.emu(max(1, img.heightPoints))
        let descr = Self.nonEmpty(img.altText).map { " descr=\"\(Self.escAttribute($0))\"" } ?? ""
        var srcRect = ""
        if let c = img.crop {
            func v(_ name: String, _ f: Double) -> String {
                let n = Self.clampedInt(f * 100_000, -100_000, 99_999)
                return n == 0 ? "" : " \(name)=\"\(n)\""
            }
            let attrs = v("l", c.left) + v("t", c.top) + v("r", c.right) + v("b", c.bottom)
            if !attrs.isEmpty { srcRect = "<a:srcRect\(attrs)/>" }
        }
        let extent = "<wp:extent cx=\"\(cx)\" cy=\"\(cy)\"/>"
        var transform = ""
        if img.rotation.isFinite {
            var degrees = img.rotation.truncatingRemainder(dividingBy: 360)
            if degrees < 0 { degrees += 360 }
            let rot = Self.clampedInt(degrees * 60_000, 0, 21_600_000) % 21_600_000
            if rot != 0 { transform += " rot=\"\(rot)\"" }
        }
        if img.flipHorizontal { transform += " flipH=\"1\"" }
        if img.flipVertical { transform += " flipV=\"1\"" }
        let picture = """
        <wp:docPr id="\(id)" name="Picture \(id)"\(descr)/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>\
        <a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        <pic:pic><pic:nvPicPr><pic:cNvPr id="\(id)" name="Picture \(id)"\(descr)/><pic:cNvPicPr/></pic:nvPicPr>\
        <pic:blipFill><a:blip r:embed="\(rid)"/>\(srcRect)<a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
        <pic:spPr><a:xfrm\(transform)><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>\
        </pic:pic></a:graphicData></a:graphic>
        """
        if let anchor = img.anchor.flatMap(Self.anchorParts) {
            return "<w:drawing>\(anchor.head)\(extent)\(anchor.wrap)\(picture)\(anchor.tail)</w:drawing>"
        }
        return "<w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\">\(extent)\(picture)</wp:inline></w:drawing>"
    }

    /// Splits a `DocImageAnchor` snapshot at the extent and picture marks (see `DocxReader`); nil
    /// when it is not one.
    static func anchorParts(_ anchor: DocImageAnchor) -> (head: Substring, wrap: Substring, tail: Substring)? {
        let xml = anchor.xml
        guard xml.hasPrefix("<wp:anchor"), xml.hasSuffix("</wp:anchor>"),
              let e = xml.range(of: DocxReadSession.anchorExtentMark),
              let g = xml.range(of: DocxReadSession.anchorGraphicMark, range: e.upperBound..<xml.endIndex),
              xml.range(of: "<!--", range: g.upperBound..<xml.endIndex) == nil else { return nil }
        return (xml[..<e.lowerBound], xml[e.upperBound..<g.lowerBound], xml[g.upperBound...])
    }
}
