import Foundation

/// Writes Office Open XML (.docx) files from a `DocModel`.
///
/// Why our own writer instead of Apple's built-in one: Apple's exporter drops headers, footers and
/// page numbers, and does not emit the complex-script properties Word relies on for Hebrew
/// (`<w:bidi/>`, `<w:rtl/>`, `w:cs` fonts, `w:szCs`, `w:bCs`, `w:lang w:bidi`). This writer emits
/// all of them so documents look right when opened in Microsoft Word, Pages, LibreOffice or
/// Google Docs.
///
/// Conventions (ECMA-376 transitional): in a `bidi` paragraph the `left`/`right` values of `w:jc`,
/// `w:ind` and `w:tab` are logical (left = start = right-hand side), so we write logical values.
public struct DocxWriter {
    public init() {}

    static let wNS = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    static let rNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    public func write(_ model: DocModel, now: Date = Date()) -> Data {
        let ctx = Context(model: model)
        let body = bodyXML(model, ctx)
        addNoteParts(ctx)

        var zip = ZipWriter()
        let custom = customXML(model)
        zip.add("[Content_Types].xml", string: contentTypes(ctx, hasCustomProperties: custom != nil))
        zip.add("_rels/.rels", string: rootRels(hasCustomProperties: custom != nil))
        zip.add("docProps/core.xml", string: coreXML(model, now: now))
        zip.add("docProps/app.xml", string: appXML)
        if let custom { zip.add("docProps/custom.xml", string: custom) }
        zip.add("word/document.xml", string: body)
        zip.add("word/styles.xml", string: stylesXML(model))
        zip.add("word/settings.xml", string: settingsXML(model))
        if !ctx.numbering.isEmpty { zip.add("word/numbering.xml", string: numberingXML(ctx)) }
        for part in ctx.relatedParts { zip.add("word/\(part.file)", string: part.xml) }
        zip.add("word/_rels/document.xml.rels", string: documentRels(ctx))
        for img in ctx.images { zip.add("word/media/\(img.name)", data: img.data) }
        return zip.finalize()
    }

    // MARK: - Context

    final class Context {
        struct Rel { var id: String; var type: String; var target: String; var external: Bool }
        struct Image { var name: String; var data: Data }
        struct Part { var file: String; var xml: String; var contentType: String }

        let model: DocModel
        var rels: [Rel] = []
        var images: [Image] = []
        var relatedParts: [Part] = []
        var nextRel = 10
        var nextDocPr = 1
        var notes: [DocNote.Kind: [String]] = [:]
        var linkCache: [String: String] = [:]
        final class NumberingSequence {
            let id: Int
            let item: DocListItem
            let rtl: Bool
            var starts: [Int: Int] = [:]
            var last: [Int: Int] = [:]

            init(id: Int, item: DocListItem, rtl: Bool) {
                self.id = id
                self.item = item
                self.rtl = rtl
            }

            func append(_ entry: DocListItem) {
                starts[entry.level] = starts[entry.level] ?? entry.index
                last = last.filter { $0.key < entry.level }
                last[entry.level] = entry.index
            }
        }
        var numbering: [NumberingSequence] = []
        var activeNumbering: NumberingSequence?

        func numberingID(for paragraph: DocParagraph) -> Int? {
            guard let item = paragraph.listItem else { activeNumbering = nil; return nil }
            if let active = activeNumbering, active.item.kind == item.kind,
               active.rtl == paragraph.isRTL, active.item.bullet == item.bullet,
               item.kind == .bullet || item.index == (active.last[item.level].map { $0 + 1 } ?? active.starts[item.level] ?? item.index) {
                active.append(item)
                return active.id
            }
            if numbering.isEmpty { _ = addRel(type: "numbering", target: "numbering.xml") }
            let sequence = NumberingSequence(id: numbering.count + 1, item: item, rtl: paragraph.isRTL)
            numbering.append(sequence)
            activeNumbering = sequence
            sequence.append(item)
            return sequence.id
        }

        init(model: DocModel) {
            self.model = model
            rels.append(Rel(id: "rId1", type: "\(DocxWriter.rNS)/styles", target: "styles.xml", external: false))
            rels.append(Rel(id: "rId2", type: "\(DocxWriter.rNS)/settings", target: "settings.xml", external: false))
        }

        func addRel(type: String, target: String, external: Bool = false) -> String {
            let id = "rId\(nextRel)"; nextRel += 1
            rels.append(Rel(id: id, type: "\(DocxWriter.rNS)/\(type)", target: target, external: external))
            return id
        }

        func addImage(_ img: DocImage) -> String {
            let ext = img.fileExtension.lowercased() == "jpg" ? "jpeg" : img.fileExtension.lowercased()
            let name = "image\(images.count + 1).\(ext)"
            images.append(Image(name: name, data: img.data))
            return addRel(type: "image", target: "media/\(name)")
        }

        func addLink(_ url: String) -> String {
            if let id = linkCache[url] { return id }
            let id = addRel(type: "hyperlink", target: url, external: true)
            linkCache[url] = id
            return id
        }

        func docPrId() -> Int { defer { nextDocPr += 1 }; return nextDocPr }
    }

    // MARK: - Escaping

    static func esc(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                let v = u.value
                // XML 1.0 forbids most C0 controls and U+FFFE/U+FFFF.
                if (v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D) || v == 0xFFFE || v == 0xFFFF { continue }
                out.unicodeScalars.append(u)
            }
        }
        return out
    }

    // AppKit can supply numeric attributes from imported documents. Bound conversions before
    // converting to Int; non-finite or wildly out-of-range values must never trap during save.
    private static func boundedInteger(_ value: Double, min lower: Int, max upper: Int, fallback: Int) -> Int {
        guard value.isFinite else { return fallback }
        return Int(Swift.max(Double(lower), Swift.min(Double(upper), value.rounded())))
    }
    static func tw(_ points: Double) -> Int { boundedInteger(points * 20, min: -288_000, max: 288_000, fallback: 0) }
    static func halfPoints(_ points: Double) -> Int { boundedInteger(points * 2, min: 2, max: 3276, fallback: 24) }
    static func emu(_ points: Double) -> Int { boundedInteger(points * 12700, min: 1, max: 182_880_000, fallback: 1) }

    // MARK: - document.xml

    func bodyXML(_ model: DocModel, _ ctx: Context) -> String {
        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="\(Self.wNS)" xmlns:r="\(Self.rNS)" \
        xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>
        """
        var lastWasTable = false
        if model.blocks.isEmpty { x += "<w:p/>" }
        func isContents(_ index: Int) -> Bool {
            guard model.blocks.indices.contains(index), case .paragraph(let p) = model.blocks[index] else { return false }
            return p.styleId == "KtavContents"
        }
        for (index, block) in model.blocks.enumerated() {
            switch block {
            case .paragraph(let p):
                // Keep the visible contents as the cached result of a Word TOC field.
                // Leave the title outside the field so updating it in Word keeps the title.
                let entry = isContents(index) && isContents(index - 1)
                x += paragraphXML(p, ctx, contentWidth: model.page.contentWidth,
                                  startContents: entry && !isContents(index - 2),
                                  endContents: entry && !isContents(index + 1))
                lastWasTable = false
            case .table(let t):
                ctx.activeNumbering = nil
                x += tableXML(t, ctx, contentWidth: model.page.contentWidth)
                ctx.activeNumbering = nil
                lastWasTable = true
            }
        }
        if lastWasTable { x += "<w:p/>" }   // Word requires a paragraph after a final table
        x += sectionXML(model, ctx)
        x += "</w:body></w:document>"
        return x
    }

    func paragraphXML(_ p: DocParagraph, _ ctx: Context, contentWidth: Double, startContents: Bool = false, endContents: Bool = false) -> String {
        let numID = ctx.numberingID(for: p)
        var x = "<w:p>" + paragraphProperties(p, numID: numID)
        if startContents {
            x += #"<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \o "1-3" \h </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>"#
        }
        let style = p.styleId.flatMap { StyleCatalog.style(id: $0) }
        var i = 0
        while i < p.runs.count {
            if let link = p.runs[i].link {
                var j = i
                var inner = ""
                while j < p.runs.count, p.runs[j].link == link {
                    inner += runXML(p.runs[j], ctx, paragraphRTL: p.isRTL, linkStyle: true, style: style)
                    j += 1
                }
                x += "<w:hyperlink r:id=\"\(ctx.addLink(link))\" w:history=\"1\">\(inner)</w:hyperlink>"
                i = j
            } else {
                x += runXML(p.runs[i], ctx, paragraphRTL: p.isRTL, linkStyle: false, style: style)
                i += 1
            }
        }
        if endContents { x += #"<w:r><w:fldChar w:fldCharType="end"/></w:r>"# }
        return x + "</w:p>"
    }

    func paragraphProperties(_ p: DocParagraph, numID: Int? = nil) -> String {
        var x = ""
        if let s = p.styleId { x += "<w:pStyle w:val=\"\(Self.esc(s))\"/>" }
        if let numID { x += "<w:numPr><w:ilvl w:val=\"\(p.listItem?.level ?? 0)\"/><w:numId w:val=\"\(numID)\"/></w:numPr>" }
        if numID != nil {
            // List labels are generated by Word; keep one text tab at the hanging indent.
            let pos = max(20, Self.tw(p.startIndent > 0 ? p.startIndent : 36))
            x += "<w:tabs><w:tab w:val=\"num\" w:pos=\"\(pos)\"/></w:tabs>"
        } else if !p.tabStops.isEmpty {
            // In a bidi paragraph "left"/"right" are logical (start/end), like jc and ind.
            x += "<w:tabs>" + p.tabStops.map { tab -> String in
                let val: String
                switch tab.kind {
                case .start: val = "left"
                case .end: val = "right"
                case .center: val = "center"
                case .decimal: val = "decimal"
                }
                let pos = max(-31680, min(31680, Self.tw(tab.position)))
                return "<w:tab w:val=\"\(val)\" w:pos=\"\(pos)\"/>"
            }.joined() + "</w:tabs>"
        }
        if p.isRTL { x += "<w:bidi/>" }
        let line = Self.boundedInteger(240 * (p.lineHeightMultiple > 0 ? p.lineHeightMultiple : 1), min: 1, max: 31680, fallback: 240)
        x += "<w:spacing w:before=\"\(Self.tw(p.spaceBefore))\" w:after=\"\(Self.tw(p.spaceAfter))\" w:line=\"\(line)\" w:lineRule=\"auto\"/>"
        if let _ = numID {
            let indent = max(20, Self.tw(p.startIndent > 0 ? p.startIndent : 36))
            let hanging = min(indent, max(20, Self.tw(p.firstLineIndent < 0 ? -p.firstLineIndent : 24)))
            x += "<w:ind w:left=\"\(indent)\" w:right=\"\(Self.tw(p.endIndent))\" w:hanging=\"\(hanging)\"/>"
        } else if p.startIndent != 0 || p.endIndent != 0 || p.firstLineIndent != 0 {
            var ind = "<w:ind w:left=\"\(Self.tw(p.startIndent))\" w:right=\"\(Self.tw(p.endIndent))\""
            if p.firstLineIndent > 0 { ind += " w:firstLine=\"\(Self.tw(p.firstLineIndent))\"" }
            else if p.firstLineIndent < 0 { ind += " w:hanging=\"\(Self.tw(-p.firstLineIndent))\"" }
            x += ind + "/>"
        }
        switch p.alignment {
        case .natural: break
        case .start: x += "<w:jc w:val=\"left\"/>"
        case .end: x += "<w:jc w:val=\"right\"/>"
        case .center: x += "<w:jc w:val=\"center\"/>"
        case .justify: x += "<w:jc w:val=\"both\"/>"
        }
        return x.isEmpty ? "" : "<w:pPr>\(x)</w:pPr>"
    }

    func runProperties(_ r: DocRun, rtl: Bool, hebrew: Bool, linkStyle: Bool, style: ParagraphStyleDefinition? = nil) -> String {
        var x = ""
        if linkStyle { x += "<w:rStyle w:val=\"Hyperlink\"/>" }
        if let f = r.fontFamily {
            let e = Self.esc(f)
            x += "<w:rFonts w:ascii=\"\(e)\" w:hAnsi=\"\(e)\" w:eastAsia=\"\(e)\" w:cs=\"\(e)\"/>"
        }
        // Explicit off values prevent a named paragraph style (e.g. Heading1) from
        // reapplying bold/italic after the user intentionally turned them off.
        if r.bold { x += "<w:b/><w:bCs/>" }
        else if style?.bold == true { x += "<w:b w:val=\"0\"/><w:bCs w:val=\"0\"/>" }
        if r.italic { x += "<w:i/><w:iCs/>" }
        else if style?.italic == true { x += "<w:i w:val=\"0\"/><w:iCs w:val=\"0\"/>" }
        if r.strikethrough { x += "<w:strike/>" }
        if let c = r.colorHex { x += "<w:color w:val=\"\(c)\"/>" }
        else if linkStyle { x += "<w:color w:val=\"0563C1\"/>" }
        if let s = r.fontSize { let hp = Self.halfPoints(s); x += "<w:sz w:val=\"\(hp)\"/><w:szCs w:val=\"\(hp)\"/>" }
        if r.underline || linkStyle { x += "<w:u w:val=\"single\"/>" }
        if let h = r.highlightHex { x += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(h)\"/>" }
        if r.verticalAlign > 0 { x += "<w:vertAlign w:val=\"superscript\"/>" }
        else if r.verticalAlign < 0 { x += "<w:vertAlign w:val=\"subscript\"/>" }
        if rtl { x += "<w:rtl/>" }
        if hebrew { x += "<w:lang w:bidi=\"he-IL\"/>" }
        return x.isEmpty ? "" : "<w:rPr>\(x)</w:rPr>"
    }

    func runXML(_ run: DocRun, _ ctx: Context, paragraphRTL: Bool, linkStyle: Bool, style: ParagraphStyleDefinition? = nil) -> String {
        if let note = run.note {
            ctx.notes[note.kind, default: []].append(note.text)
            let id = ctx.notes[note.kind]?.count ?? 1
            return "<w:r><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr><w:\(note.kind.rawValue)Reference w:id=\"\(id)\"/></w:r>"
        }
        switch run.content {
        case .image(let img):
            return "<w:r>\(runProperties(run, rtl: false, hebrew: false, linkStyle: false, style: style))\(drawingXML(img, ctx))</w:r>"
        case .text(let text):
            var out = ""
            var buffer = ""
            let plainProps = runProperties(run, rtl: paragraphRTL, hebrew: false, linkStyle: linkStyle, style: style)
            func flush() {
                guard !buffer.isEmpty else { return }
                for sr in BidiDetector.scriptRuns(buffer, paragraphIsRTL: paragraphRTL) {
                    let props = runProperties(run, rtl: sr.isRTL, hebrew: sr.isRTL && BidiDetector.containsHebrew(sr.text), linkStyle: linkStyle, style: style)
                    out += "<w:r>\(props)<w:t xml:space=\"preserve\">\(Self.esc(sr.text))</w:t></w:r>"
                }
                buffer = ""
            }
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 0x09: flush(); out += "<w:r>\(plainProps)<w:tab/></w:r>"
                case 0x2028, 0x0A, 0x0D, 0x0B: flush(); out += "<w:r>\(plainProps)<w:br/></w:r>"
                case 0x0C: flush(); out += "<w:r>\(plainProps)<w:br w:type=\"page\"/></w:r>"
                case 0xFFFC: flush()   // stray attachment placeholder without data
                default: buffer.unicodeScalars.append(scalar)
                }
            }
            flush()
            return out
        }
    }

    func drawingXML(_ img: DocImage, _ ctx: Context) -> String {
        let rid = ctx.addImage(img)
        let id = ctx.docPrId()
        let cx = Self.emu(max(1, img.widthPoints)), cy = Self.emu(max(1, img.heightPoints))
        return """
        <w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(cx)" cy="\(cy)"/>\
        <wp:docPr id="\(id)" name="Picture \(id)"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>\
        <a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        <pic:pic><pic:nvPicPr><pic:cNvPr id="\(id)" name="Picture \(id)"/><pic:cNvPicPr/></pic:nvPicPr>\
        <pic:blipFill><a:blip r:embed="\(rid)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
        <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>\
        </pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>
        """
    }

    // MARK: - Tables

    enum Slot { case empty, origin(Int), verticalContinuation(Int), horizontallyCovered }

    func tableXML(_ t: DocTable, _ ctx: Context, contentWidth: Double) -> String {
        let cols = max(1, t.numberOfColumns, t.cells.map { $0.column + max(1, $0.columnSpan) }.max() ?? 0)
        let rows = max(1, t.numberOfRows)
        var grid = Array(repeating: Array(repeating: Slot.empty, count: cols), count: rows)
        for (idx, c) in t.cells.enumerated() {
            guard c.row < rows, c.column < cols else { continue }
            for r in c.row..<min(rows, c.row + max(1, c.rowSpan)) {
                for col in c.column..<min(cols, c.column + max(1, c.columnSpan)) {
                    if r == c.row && col == c.column { grid[r][col] = .origin(idx) }
                    else if col == c.column { grid[r][col] = .verticalContinuation(idx) }
                    else { grid[r][col] = .horizontallyCovered }
                }
            }
        }
        let total = Self.tw(contentWidth)
        let weights = t.columnWeights
        let sum = weights.reduce(0, +)
        let colWidths: [Int]
        if weights.count == cols, weights.allSatisfy({ $0.isFinite && $0 > 0 }), sum.isFinite, sum > 0 {
            colWidths = weights.map { max(1, Int((Double(total) * ($0 / sum)).rounded())) }
        } else {
            colWidths = Array(repeating: max(200, total / cols), count: cols)
        }
        func cellWidth(_ col: Int, _ span: Int = 1) -> Int {
            colWidths[col..<(col + span)].reduce(0, +)
        }
        let border = "w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\""
        var x = "<w:tbl><w:tblPr>"
        if t.isRTL { x += "<w:bidiVisual/>" }
        x += "<w:tblW w:w=\"5000\" w:type=\"pct\"/>"
        if t.bordered {
            x += "<w:tblBorders><w:top \(border)/><w:left \(border)/><w:bottom \(border)/><w:right \(border)/><w:insideH \(border)/><w:insideV \(border)/></w:tblBorders>"
        }
        x += "<w:tblLayout w:type=\"fixed\"/>"
        x += "<w:tblCellMar><w:left w:w=\"85\" w:type=\"dxa\"/><w:right w:w=\"85\" w:type=\"dxa\"/></w:tblCellMar>"
        x += "</w:tblPr><w:tblGrid>"
        x += colWidths.map { "<w:gridCol w:w=\"\($0)\"/>" }.joined()
        x += "</w:tblGrid>"

        for r in 0..<rows {
            x += "<w:tr>"
            for col in 0..<cols {
                switch grid[r][col] {
                case .horizontallyCovered:
                    continue
                case .empty:
                    x += "<w:tc><w:tcPr><w:tcW w:w=\"\(cellWidth(col))\" w:type=\"dxa\"/></w:tcPr><w:p/></w:tc>"
                case .origin(let idx):
                    let c = t.cells[idx]
                    let span = min(cols - col, max(1, c.columnSpan))
                    x += "<w:tc><w:tcPr><w:tcW w:w=\"\(cellWidth(col, span))\" w:type=\"dxa\"/>"
                    if span > 1 { x += "<w:gridSpan w:val=\"\(span)\"/>" }
                    if c.rowSpan > 1 { x += "<w:vMerge w:val=\"restart\"/>" }
                    if let bg = c.backgroundHex { x += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(bg)\"/>" }
                    x += "</w:tcPr>"
                    if c.paragraphs.isEmpty { x += "<w:p/>" }
                    ctx.activeNumbering = nil
                    for p in c.paragraphs { x += paragraphXML(p, ctx, contentWidth: Double(cellWidth(col, span)) / 20) }
                    ctx.activeNumbering = nil
                    x += "</w:tc>"
                case .verticalContinuation(let idx):
                    let c = t.cells[idx]
                    let span = min(cols - col, max(1, c.columnSpan))
                    x += "<w:tc><w:tcPr><w:tcW w:w=\"\(cellWidth(col, span))\" w:type=\"dxa\"/>"
                    if span > 1 { x += "<w:gridSpan w:val=\"\(span)\"/>" }
                    x += "<w:vMerge/></w:tcPr><w:p/></w:tc>"
                }
            }
            x += "</w:tr>"
        }
        return x + "</w:tbl>"
    }

    // MARK: - Section, headers and footers

    func sectionXML(_ model: DocModel, _ ctx: Context) -> String {
        let hf = model.headerFooter
        var refs = ""
        if !hf.isEmpty {
            let hasHeader = !hf.headerText.isEmpty || hf.pageNumberPosition.isHeader
            let hasFooter = !hf.footerText.isEmpty || hf.pageNumberPosition.isFooter
            if hasHeader {
                let id = addHeaderFooterPart(header: true, first: false, model, ctx)
                refs += "<w:headerReference w:type=\"default\" r:id=\"\(id)\"/>"
            }
            if hasFooter {
                let id = addHeaderFooterPart(header: false, first: false, model, ctx)
                refs += "<w:footerReference w:type=\"default\" r:id=\"\(id)\"/>"
            }
            if hf.differentFirstPage {
                let h = addHeaderFooterPart(header: true, first: true, model, ctx)
                let f = addHeaderFooterPart(header: false, first: true, model, ctx)
                refs += "<w:headerReference w:type=\"first\" r:id=\"\(h)\"/><w:footerReference w:type=\"first\" r:id=\"\(f)\"/>"
            }
        }
        let g = model.page
        var x = "<w:sectPr>" + refs
        x += "<w:pgSz w:w=\"\(Self.tw(g.width))\" w:h=\"\(Self.tw(g.height))\""
        if g.orientation == .landscape { x += " w:orient=\"landscape\"" }
        x += "/>"
        let top = Self.tw(g.margins.top), bottom = Self.tw(g.margins.bottom)
        x += "<w:pgMar w:top=\"\(top)\" w:right=\"\(Self.tw(g.margins.right))\" w:bottom=\"\(bottom)\" w:left=\"\(Self.tw(g.margins.left))\" w:header=\"\(min(708, top / 2))\" w:footer=\"\(min(708, bottom / 2))\" w:gutter=\"0\"/>"
        if hf.startNumber != 1 { x += "<w:pgNumType w:start=\"\(hf.startNumber)\"/>" }
        if hf.differentFirstPage { x += "<w:titlePg/>" }
        if model.rtlSection { x += "<w:bidi/>" }
        return x + "</w:sectPr>"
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

    func addHeaderFooterPart(header: Bool, first: Bool, _ model: DocModel, _ ctx: Context) -> String {
        let kind = header ? "header" : "footer"
        let n = ctx.relatedParts.filter { $0.file.hasPrefix(kind) }.count + 1
        let file = "\(kind)\(n).xml"
        let root = header ? "w:hdr" : "w:ftr"
        let slots = first ? ["", "", ""] : Self.slotTemplates(model.headerFooter, header: header)
        let width = model.page.contentWidth
        let size = max(8, model.defaultFontSize - 2)
        var run = DocRun("")
        run.fontFamily = model.defaultFontFamily
        run.fontSize = size

        // Hebrew header/footer text goes into a right-to-left paragraph so that fields (page
        // numbers) are ordered correctly by every consumer. In a bidi paragraph the logical order
        // runs from the right edge, so the visual slots are written right → center → left.
        let rtl = slots.contains { BidiDetector.containsRTL($0) }
        let ordered = rtl ? Array(slots.reversed()) : slots
        var p = "<w:p><w:pPr><w:tabs><w:tab w:val=\"center\" w:pos=\"\(Self.tw(width / 2))\"/><w:tab w:val=\"right\" w:pos=\"\(Self.tw(width))\"/></w:tabs>\(rtl ? "<w:bidi/>" : "")<w:spacing w:before=\"0\" w:after=\"0\"/></w:pPr>"
        for (i, template) in ordered.enumerated() {
            if i > 0 { p += "<w:r><w:tab/></w:r>" }
            for piece in HeaderFooterSettings.pieces(template) {
                switch piece {
                case .text(let t):
                    var r = run; r.content = .text(t)
                    p += runXML(r, ctx, paragraphRTL: rtl, linkStyle: false)
                case .pageField:
                    p += "<w:fldSimple w:instr=\" PAGE \"><w:r>\(runProperties(run, rtl: false, hebrew: false, linkStyle: false))<w:t>1</w:t></w:r></w:fldSimple>"
                case .pageCountField:
                    p += "<w:fldSimple w:instr=\" NUMPAGES \"><w:r>\(runProperties(run, rtl: false, hebrew: false, linkStyle: false))<w:t>1</w:t></w:r></w:fldSimple>"
                }
            }
        }
        p += "</w:p>"
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <\(root) xmlns:w="\(Self.wNS)" xmlns:r="\(Self.rNS)">\(p)</\(root)>
        """
        let contentType = "application/vnd.openxmlformats-officedocument.wordprocessingml.\(kind)+xml"
        ctx.relatedParts.append(.init(file: file, xml: xml, contentType: contentType))
        return ctx.addRel(type: kind, target: file)
    }

    // MARK: - Package parts

    func contentTypes(_ ctx: Context, hasCustomProperties: Bool) -> String {
        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Default Extension="png" ContentType="image/png"/>\
        <Default Extension="jpeg" ContentType="image/jpeg"/>\
        <Default Extension="gif" ContentType="image/gif"/>\
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
        <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
        <Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>\
        <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>\
        <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
        """
        if !ctx.numbering.isEmpty {
            x += "<Override PartName=\"/word/numbering.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml\"/>"
        }
        for part in ctx.relatedParts {
            x += "<Override PartName=\"/word/\(part.file)\" ContentType=\"\(part.contentType)\"/>"
        }
        if hasCustomProperties {
            x += "<Override PartName=\"/docProps/custom.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.custom-properties+xml\"/>"
        }
        return x + "</Types>"
    }

    func rootRels(hasCustomProperties: Bool) -> String {
        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>\
        <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
        <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
        """
        if hasCustomProperties {
            x += "<Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/custom-properties\" Target=\"docProps/custom.xml\"/>"
        }
        return x + "</Relationships>"
    }

    /// Name of the custom document property that stores Ktav's header/footer settings, so a .docx
    /// keeps them when it is emailed or synced (Word preserves custom properties as well).
    public static let headerFooterProperty = "KtavHeaderFooter"

    func customXML(_ model: DocModel) -> String? {
        guard !model.headerFooter.isDefault,
              let json = try? JSONEncoder().encode(model.headerFooter),
              let text = String(data: json, encoding: .utf8) else { return nil }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/custom-properties" \
        xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">\
        <property fmtid="{D5CDD505-2E9C-101B-9397-08002B2CF9AE}" pid="2" name="\(Self.headerFooterProperty)">\
        <vt:lpwstr>\(Self.esc(text))</vt:lpwstr></property></Properties>
        """
    }

    func documentRels(_ ctx: Context) -> String {
        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        """
        for r in ctx.rels {
            x += "<Relationship Id=\"\(r.id)\" Type=\"\(r.type)\" Target=\"\(Self.esc(r.target))\""
            if r.external { x += " TargetMode=\"External\"" }
            x += "/>"
        }
        return x + "</Relationships>"
    }

    func coreXML(_ model: DocModel, now: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let stamp = f.string(from: now)
        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
        xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
        """
        if let t = model.title, !t.isEmpty { x += "<dc:title>\(Self.esc(t))</dc:title>" }
        if let a = model.author, !a.isEmpty { x += "<dc:creator>\(Self.esc(a))</dc:creator>" }
        x += "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:created>"
        x += "<dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:modified>"
        return x + "</cp:coreProperties>"
    }

    let appXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>Ktav</Application></Properties>
    """

    func settingsXML(_ model: DocModel) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:settings xmlns:w="\(Self.wNS)"><w:defaultTabStop w:val="720"/>\
        <w:characterSpacingControl w:val="doNotCompress"/>\
        <w:compat><w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat>\
        </w:settings>
        """
    }

    func stylesXML(_ model: DocModel) -> String {
        let f = Self.esc(model.defaultFontFamily)
        let hp = Self.halfPoints(model.defaultFontSize)
        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="\(Self.wNS)"><w:docDefaults><w:rPrDefault><w:rPr>\
        <w:rFonts w:ascii="\(f)" w:hAnsi="\(f)" w:eastAsia="\(f)" w:cs="\(f)"/>\
        <w:sz w:val="\(hp)"/><w:szCs w:val="\(hp)"/><w:lang w:val="en-US" w:eastAsia="en-US" w:bidi="he-IL"/>\
        </w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>\
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>\
        <w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"><w:name w:val="Default Paragraph Font"/><w:uiPriority w:val="1"/><w:semiHidden/><w:unhideWhenUsed/></w:style>\
        <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:basedOn w:val="DefaultParagraphFont"/><w:rPr><w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr></w:style>
        """
        x += "<w:style w:type=\"paragraph\" w:styleId=\"KtavContents\"><w:name w:val=\"Ktav Contents\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/></w:style>"
        for s in StyleCatalog.all where s.id != "Normal" {
            let builtInName: String
            switch s.id {
            case "Heading1": builtInName = "heading 1"
            case "Heading2": builtInName = "heading 2"
            case "Heading3": builtInName = "heading 3"
            default: builtInName = s.name
            }
            let size = Self.halfPoints(s.fontSize(base: model.defaultFontSize))
            x += "<w:style w:type=\"paragraph\" w:styleId=\"\(s.id)\"><w:name w:val=\"\(builtInName)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr>"
            if s.headingLevel > 0 { x += "<w:keepNext/>" }
            x += "<w:spacing w:before=\"\(Self.tw(s.spaceBefore))\" w:after=\"\(Self.tw(s.spaceAfter))\"/>"
            if s.headingLevel > 0 { x += "<w:outlineLvl w:val=\"\(s.headingLevel - 1)\"/>" }
            x += "</w:pPr><w:rPr>"
            if s.bold { x += "<w:b/><w:bCs/>" }
            if s.italic { x += "<w:i/><w:iCs/>" }
            if let c = s.colorHex { x += "<w:color w:val=\"\(c)\"/>" }
            x += "<w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/></w:rPr></w:style>"
        }
        return x + "</w:styles>"
    }
}
