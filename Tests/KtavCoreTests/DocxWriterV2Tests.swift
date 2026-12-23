import XCTest
@testable import KtavCore

/// Word-fidelity features of the writer: styles, numbering, rich headers/footers, notes, tables.
final class DocxWriterV2Tests: XCTestCase {

    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

    static func text(_ s: String, _ configure: (inout DocRun) -> Void = { _ in }) -> DocRun {
        var r = DocRun(s)
        configure(&r)
        return r
    }

    static func para(_ runs: [DocRun], rtl: Bool = true, style: String? = nil,
                     _ configure: (inout DocParagraph) -> Void = { _ in }) -> DocParagraph {
        var p = DocParagraph(runs: runs, isRTL: rtl)
        p.styleId = style
        configure(&p)
        return p
    }

    /// The resolved formatting of a paragraph in `style` (what a reader would produce).
    static func styled(_ m: DocModel, _ style: String, _ runs: [String], rtl: Bool = true) -> DocParagraph {
        let s = m.styles.style(id: style)!
        var p = s.paragraph
        p.styleId = style
        p.isRTL = rtl
        p.runs = runs.map { t in var r = s.run; r.content = .text(t); return r }
        return p
    }

    static func richModel() -> DocModel {
        var m = DocModel()
        m.title = "Rich"
        m.rtlSection = true
        m.defaultFontFamily = "David"
        m.defaultFontSize = 12
        m.defaultLanguage = "he-IL"
        var styles = WordStyles.builtIn(bodyFont: "David", bodySize: 12, rtl: true)
        var boldStyle = DocStyle(id: "BoldBody", name: "Bold Body", kind: .paragraph)
        boldStyle.basedOn = "Normal"
        boldStyle.paragraph = styles.normal!.paragraph
        boldStyle.run = styles.normal!.run
        boldStyle.run.bold = true
        boldStyle.inGallery = true
        styles.append(boldStyle)
        m.styles = styles
        let normal = styles.normal!

        // Lists: Hebrew, decimal continued by a second list (same counter group, restarting at 5),
        // letters with ")" and bullets.
        let hebrew = ListLibrary.numbered(id: 1, style: .hebrewDot)
        var decimal = ListLibrary.numbered(id: 2, style: .decimalDot)
        decimal.counterGroup = 7
        var continued = ListLibrary.numbered(id: 3, style: .decimalDot)
        continued.counterGroup = 7
        continued.startOverrides = [0: 5]
        let letters = ListLibrary.numbered(id: 4, style: .lowerLetterParen)
        let bullets = ListLibrary.bulleted(id: 5)
        m.lists = [hebrew, decimal, continued, letters, bullets]

        func listItem(_ t: String, _ list: DocList, level: Int = 0, rtl: Bool = true) -> DocBlock {
            var p = para([DocRun(t)], rtl: rtl, style: "ListParagraph")
            let s = styles.style(id: "ListParagraph")!
            p.spaceAfter = s.paragraph.spaceAfter
            p.lineHeightMultiple = s.paragraph.lineHeightMultiple
            p.contextualSpacing = true
            p.list = DocListRef(listId: list.id, level: level)
            p.startIndent = list.level(level).indent
            p.firstLineIndent = -list.level(level).hanging
            for i in p.runs.indices { p.runs[i].fontFamily = "David"; p.runs[i].fontSize = 12 }
            return .paragraph(p)
        }

        // Headers and footers: blank first page, even pages with their own footer.
        var headerP = para([DocRun("כותרת עליונה — Ktav"), DocRun("\t"), DocRun(field: DocField(kind: .page))], style: "Header")
        headerP.tabStops = styles.style(id: "Header")!.paragraph.tabStops
        var headerLink = DocRun(" אתר")
        headerLink.link = "https://example.com/כתב?a=1 b"
        headerP.runs.append(headerLink)
        headerP.runs.append(DocRun(image: DocImage(data: png, fileExtension: "png", widthPoints: 12, heightPoints: 12)))
        m.headers.primary = [.paragraph(headerP)]
        m.footers.primary = [.paragraph(para([DocRun("עמוד "), DocRun(field: DocField(kind: .page)), DocRun(" מתוך "),
                                              DocRun(field: DocField(kind: .numPages, result: "2"))], style: "Footer") { $0.alignment = .center })]
        m.footers.even = [.paragraph(para([DocRun("Even page "), DocRun(field: DocField(kind: .page))], rtl: false, style: "Footer"))]
        m.differentFirstPage = true
        m.evenAndOddHeaders = true
        m.pageNumberStart = 3
        m.headerDistance = 30
        m.footerDistance = 28

        var blocks: [DocBlock] = []
        blocks.append(.paragraph(styled(m, "Heading1", ["כותרת ראשית"])))
        // Bold style, run turned off.
        var bodyBold = styled(m, "BoldBody", ["מודגש מהסגנון", " לא מודגש"])
        bodyBold.runs[1].bold = false
        blocks.append(.paragraph(bodyBold))

        // Character formatting.
        func n(_ s: String, _ configure: (inout DocRun) -> Void = { _ in }) -> DocRun {
            var r = normal.run
            r.content = .text(s)
            configure(&r)
            return r
        }
        var formatting = normal.paragraph
        formatting.isRTL = true
        formatting.runs = [
            n("רגיל "),
            n("מודגש ") { $0.bold = true },
            n("נטוי וקו ") { $0.italic = true; $0.underline = true },
            n("קו כפול ") { $0.doubleUnderline = true },
            n("קו חוצה כפול ") { $0.doubleStrikethrough = true },
            n("caps ") { $0.allCaps = true },
            n("small caps ") { $0.smallCaps = true },
            n("מרווח ") { $0.characterSpacing = 1.5 },
            n("מסומן ") { $0.highlightHex = "FFFF00" },
            n("מסומן כתום ") { $0.highlightHex = "FFCC99" },
            n("אדום ") { $0.colorHex = "C00000" },
            n("2") { $0.verticalAlign = 1 },
            n(" קישור") { $0.link = "https://example.com/?a=1&b=2" },
            n(" עוגן") { $0.anchor = "_Toc1" },
            n(" חזק") { $0.styleId = "Strong"; $0.bold = true },
            n(" Arial 14") { $0.fontFamily = "Arial"; $0.fontSize = 14 },
        ]
        blocks.append(.paragraph(formatting))

        // Paragraph properties.
        var props = normal.paragraph
        props.isRTL = true
        props.runs = [n("שמור עם הבא\tנקודות")]
        props.keepWithNext = true
        props.keepLinesTogether = true
        props.contextualSpacing = true
        props.shadingHex = "DDEEFF"
        props.lineSpacingRule = .exact
        props.lineSpacingPoints = 18
        props.alignment = .justify
        props.tabStops = [DocTabStop(position: 200, kind: .end, leader: .dot)]
        var mark = normal.run
        mark.fontSize = 20
        mark.bold = true
        props.markRun = mark
        blocks.append(.paragraph(props))

        // Lists.
        blocks.append(listItem("פריט ראשון", hebrew))
        blocks.append(listItem("פריט שני", hebrew))
        blocks.append(listItem("פריט משנה", hebrew, level: 1))
        blocks.append(listItem("Decimal one", decimal, rtl: false))
        blocks.append(listItem("Decimal two", decimal, rtl: false))
        blocks.append(listItem("Continued at five", continued, rtl: false))
        blocks.append(listItem("Letter one", letters, rtl: false))
        blocks.append(listItem("Letter two", letters, rtl: false))
        blocks.append(listItem("תבליט", bullets))
        var indented = listItem("Indented differently", letters, rtl: false)
        if case .paragraph(var p) = indented { p.startIndent = 72; indented = .paragraph(p) }
        blocks.append(indented)

        // Notes.
        let footnote = DocNote(kind: .footnote, blocks: [.paragraph(para([DocRun("הערת שוליים ראשונה")]))])
        let endnote = DocNote(kind: .endnote, blocks: [.paragraph(para([DocRun("Endnote text")], rtl: false))])
        var noteP = normal.paragraph
        noteP.isRTL = true
        noteP.runs = [n("משפט עם הערה"), DocRun(note: footnote), n(" ועם הערת סיום"), DocRun(note: endnote)]
        blocks.append(.paragraph(noteP))

        // Tables.
        var cells: [DocTableCell] = []
        let texts = [["שם", "Name", "כמות"], ["תפוח", "Apple", "3"], ["בננה", "Banana", "12"]]
        for r in 0..<3 {
            for c in 0..<3 {
                var cell = DocTableCell(row: r, column: c, paragraphs: [para([DocRun(texts[r][c])], rtl: BidiDetector.containsRTL(texts[r][c]))])
                if r == 0 { cell.backgroundHex = "D9E2F3" }
                if c == 2 { cell.verticalAlignment = .center }
                cells.append(cell)
            }
        }
        var nested = DocTable(numberOfColumns: 2, cells: [
            DocTableCell(row: 0, column: 0, paragraphs: [para([DocRun("פנימי")])]),
            DocTableCell(row: 0, column: 1, paragraphs: [para([DocRun("inner")], rtl: false)]),
        ])
        nested.columnWidths = [60, 60]
        cells[4].nestedBlocks = [.table(nested)]
        var table = DocTable(numberOfColumns: 3, cells: cells, isRTL: true)
        table.columnWidths = [120, 200, 80]
        table.headerRowCount = 1
        table.borderColorHex = "4472C4"
        table.borderWidth = 1
        table.alignment = .center
        table.cellPadding = 6
        blocks.append(.table(table))

        var plain = DocTable(numberOfColumns: 2, cells: [
            DocTableCell(row: 0, column: 0, rowSpan: 2, paragraphs: [para([DocRun("ממוזג")])]),
            DocTableCell(row: 0, column: 1, paragraphs: [para([DocRun("א")])]),
            DocTableCell(row: 1, column: 1, paragraphs: [para([DocRun("ב")])]),
        ])
        plain.bordered = false
        blocks.append(.table(plain))

        // Image with alternative text, then a continuous section break.
        var image = DocImage(data: png, fileExtension: "PNG", widthPoints: 40, heightPoints: 40)
        image.altText = "ריבוע \"שקוף\""
        blocks.append(.paragraph(para([DocRun(image: image)]) { $0.sectionBreak = .continuous }))
        blocks.append(.paragraph(para([DocRun("\u{000C}עמוד שני")])))
        m.blocks = blocks
        return m
    }

    // MARK: - Package

    func testRichModelWritesAllParts() throws {
        let d = WrittenDocx(Self.richModel())
        for part in ["word/numbering.xml", "word/footnotes.xml", "word/endnotes.xml", "word/header1.xml",
                     "word/footer1.xml", "word/footer2.xml", "word/_rels/header1.xml.rels", "word/media/image1.png"] {
            XCTAssertTrue(d.zip.contains(part), "missing \(part)")
        }
        let types = try XCTUnwrap(d.string("[Content_Types].xml"))
        for override in ["/word/numbering.xml", "/word/footnotes.xml", "/word/endnotes.xml", "/word/header1.xml"] {
            XCTAssertTrue(types.contains("PartName=\"\(override)\""), override)
        }
        let rels = try XCTUnwrap(d.xml("word/_rels/document.xml.rels"))
        let targets = rels.all("Relationship").compactMap { $0["Target"] }
        XCTAssertTrue(targets.contains("numbering.xml"))
        XCTAssertTrue(targets.contains("footnotes.xml"))
        XCTAssertTrue(targets.contains("endnotes.xml"))
        // Every r:id used in a part resolves in that part's relationships.
        for (part, relsPart) in [("word/document.xml", "word/_rels/document.xml.rels"),
                                 ("word/header1.xml", "word/_rels/header1.xml.rels")] {
            let xml = try XCTUnwrap(d.string(part))
            let ids = Set(try XCTUnwrap(d.xml(relsPart)).all("Relationship").compactMap { $0["Id"] })
            for id in Self.matches(#"r:(?:id|embed)="([^"]+)""#, in: xml) {
                XCTAssertTrue(ids.contains(id), "\(part): \(id) has no relationship")
            }
        }
        XCTAssertEqual(try XCTUnwrap(d.xml("docProps/app.xml")).first("Application")?.text, "Ktav")
        if let outDir = ProcessInfo.processInfo.environment["KTAV_DOCX_OUT"] {
            try d.data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("ktav-rich.docx"))
            // Four pages without endnotes, to render the odd/even/first headers and the fields.
            var pages = Self.richModel()
            pages.blocks = pages.blocks.map { block in
                guard case .paragraph(var p) = block else { return block }
                p.runs.removeAll { if case .note(let n) = $0.content { return n.kind == .endnote }; return false }
                return .paragraph(p)
            }
            for i in 3...4 { pages.blocks.append(.paragraph(DocParagraph(runs: [DocRun("\u{000C}עמוד \(i)")], isRTL: true))) }
            try DocxWriter().write(pages).write(to: URL(fileURLWithPath: outDir).appendingPathComponent("ktav-rich-pages.docx"))
        }
    }

    func testAllPartsParseAndFollowSchemaOrder() throws {
        let d = WrittenDocx(Self.richModel())
        for part in d.zip.names where part.hasSuffix(".xml") || part.hasSuffix(".rels") {
            let node = try XCTUnwrap(d.xml(part), "\(part) is not well-formed XML")
            let errors = SchemaOrder.violations(in: node, part: part)
            XCTAssertEqual(errors, [], part)
        }
    }

    func testElementOrderOfParagraphWithManyProperties() throws {
        let d = WrittenDocx(Self.richModel())
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let p = try XCTUnwrap(doc.all("w:p").first { $0.wordText.hasPrefix("שמור עם הבא") })
        let ppr = try XCTUnwrap(p.child("w:pPr"))
        XCTAssertEqual(ppr.childNames, ["w:keepNext", "w:keepLines", "w:shd", "w:tabs", "w:bidi", "w:spacing",
                                        "w:contextualSpacing", "w:jc", "w:rPr"])
        XCTAssertEqual(ppr.child("w:spacing")?["w:line"], "360")
        XCTAssertEqual(ppr.child("w:spacing")?["w:lineRule"], "exact")
        XCTAssertEqual(ppr.child("w:shd")?["w:fill"], "DDEEFF")
        let tab = try XCTUnwrap(ppr.child("w:tabs")?.child("w:tab"))
        XCTAssertEqual(tab["w:leader"], "dot")
        XCTAssertEqual(tab["w:val"], "right")
        XCTAssertEqual(ppr.child("w:rPr")?.childNames, ["w:b", "w:bCs", "w:sz", "w:szCs", "w:rtl"])

        // A run with many properties.
        let rich = try XCTUnwrap(doc.all("w:r").first { $0.wordText == "נטוי וקו " })
        XCTAssertEqual(rich.child("w:rPr")?.childNames, ["w:i", "w:iCs", "w:u", "w:rtl", "w:lang"])
        // Mixed text is split into script runs: "Arial" is the left-to-right part of " Arial 14".
        let arial = try XCTUnwrap(doc.all("w:r").first { $0.wordText == "Arial" })
        XCTAssertEqual(arial.child("w:rPr")?.childNames, ["w:rFonts", "w:sz", "w:szCs"])
    }

    // MARK: - Styles

    func testStylesXML() throws {
        let d = WrittenDocx(Self.richModel())
        let styles = try XCTUnwrap(d.xml("word/styles.xml"))
        let defaults = try XCTUnwrap(styles.child("w:docDefaults"))
        XCTAssertEqual(defaults.first("w:rFonts")?["w:ascii"], "David")
        XCTAssertEqual(defaults.first("w:rFonts")?["w:cs"], "David")
        XCTAssertEqual(defaults.first("w:sz")?["w:val"], "24")
        XCTAssertEqual(defaults.first("w:szCs")?["w:val"], "24")
        XCTAssertEqual(defaults.first("w:lang")?["w:bidi"], "he-IL")
        XCTAssertEqual(defaults.child("w:pPrDefault")?.first("w:spacing")?["w:after"], "160")
        XCTAssertEqual(defaults.child("w:pPrDefault")?.first("w:spacing")?["w:line"], "259")

        var byId: [String: XNode] = [:]
        for s in styles.all("w:style") { byId[s["w:styleId"]!] = s }
        for id in ["Normal", "DefaultParagraphFont", "TableNormal", "TableGrid", "Hyperlink", "FootnoteText",
                   "FootnoteReference", "EndnoteText", "EndnoteReference", "Header", "Footer", "ListParagraph"] {
            XCTAssertNotNil(byId[id], "missing style \(id)")
        }
        XCTAssertEqual(byId["Normal"]?["w:default"], "1")
        XCTAssertEqual(byId["DefaultParagraphFont"]?["w:default"], "1")
        XCTAssertEqual(byId["TableNormal"]?["w:default"], "1")
        XCTAssertEqual(byId["TableNormal"]?["w:type"], "table")
        XCTAssertNil(byId["Heading1"]?["w:default"])
        // Normal: right-to-left, nothing else (font, size and spacing are in docDefaults).
        XCTAssertEqual(byId["Normal"]?.child("w:pPr")?.childNames, ["w:bidi"])
        XCTAssertNil(byId["Normal"]?.child("w:rPr"))

        let h1 = try XCTUnwrap(byId["Heading1"])
        XCTAssertEqual(h1.child("w:name")?["w:val"], "heading 1")
        XCTAssertEqual(h1.child("w:basedOn")?["w:val"], "Normal")
        XCTAssertEqual(h1.child("w:next")?["w:val"], "Normal")
        XCTAssertNotNil(h1.child("w:qFormat"))
        XCTAssertEqual(h1.child("w:uiPriority")?["w:val"], "9")
        XCTAssertEqual(h1.first("w:outlineLvl")?["w:val"], "0")
        XCTAssertNotNil(h1.first("w:keepNext"))
        XCTAssertNotNil(h1.first("w:keepLines"))
        XCTAssertEqual(h1.first("w:color")?["w:val"], "2F5496")
        XCTAssertEqual(h1.first("w:sz")?["w:val"], "35")
        XCTAssertEqual(h1.first("w:spacing")?["w:before"], "240")
        XCTAssertEqual(h1.first("w:spacing")?["w:after"], "0")
        XCTAssertEqual(byId["Heading2"]?.first("w:outlineLvl")?["w:val"], "1")
        XCTAssertNil(byId["Heading4"]?.child("w:qFormat"))

        XCTAssertEqual(byId["FootnoteReference"]?.first("w:vertAlign")?["w:val"], "superscript")
        XCTAssertEqual(byId["FootnoteReference"]?.child("w:basedOn")?["w:val"], "DefaultParagraphFont")
        XCTAssertNotNil(byId["EndnoteText"]?.child("w:semiHidden"))
        XCTAssertEqual(byId["EndnoteText"]?.first("w:sz")?["w:val"], "22")
        XCTAssertEqual(byId["Hyperlink"]?.first("w:color")?["w:val"], "0563C1")
        XCTAssertEqual(byId["Hyperlink"]?.first("w:u")?["w:val"], "single")
        XCTAssertEqual(byId["Strong"]?.child("w:rPr")?.childNames, ["w:b", "w:bCs"])
        XCTAssertNil(byId["DefaultParagraphFont"]?.child("w:rPr"))
        XCTAssertNotNil(byId["DefaultParagraphFont"]?.child("w:semiHidden"))
        XCTAssertEqual(byId["TableGrid"]?.first("w:tblBorders")?.childNames,
                       ["w:top", "w:left", "w:bottom", "w:right", "w:insideH", "w:insideV"])
        XCTAssertEqual(byId["ListParagraph"]?.first("w:ind")?["w:left"], "720")
        XCTAssertNotNil(byId["ListParagraph"]?.first("w:contextualSpacing"))
        XCTAssertEqual(byId["BoldBody"]?.child("w:rPr")?.childNames, ["w:b", "w:bCs"])
    }

    func testEmptyStylesFallBackToBuiltInAndHebrewWordIdsAreRespected() throws {
        // Hebrew Word uses localized style ids ("a" = Normal, "a0" = Default Paragraph Font …).
        var m = DocModel()
        var normal = DocStyle(id: "a", name: "Normal", kind: .paragraph)
        normal.isDefault = true
        normal.run.fontFamily = "Arial"
        normal.run.fontSize = 11
        var dpf = DocStyle(id: "a0", name: "Default Paragraph Font", kind: .character)
        dpf.isDefault = true
        dpf.run.fontFamily = "Arial"
        dpf.run.fontSize = 11
        var link = DocStyle(id: "Hyperlink1", name: "Hyperlink", kind: .character)
        link.basedOn = "a0"
        link.run = dpf.run
        link.run.colorHex = "0000FF"
        link.run.underline = true
        m.styles = [normal, dpf, link]
        var run = DocRun("x")
        run.link = "https://example.com"
        m.blocks = [.paragraph(DocParagraph(runs: [run]))]
        let d = WrittenDocx(m)
        let styles = try XCTUnwrap(d.xml("word/styles.xml"))
        let ids = styles.all("w:style").compactMap { $0["w:styleId"] }
        XCTAssertFalse(ids.contains("Normal"))
        XCTAssertFalse(ids.contains("DefaultParagraphFont"))
        XCTAssertFalse(ids.contains("Hyperlink"))
        XCTAssertTrue(ids.contains("FootnoteText"))
        XCTAssertEqual(styles.all("w:style").first { $0["w:styleId"] == "FootnoteText" }?.child("w:basedOn")?["w:val"], "a")
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        XCTAssertEqual(doc.first("w:hyperlink")?.first("w:rStyle")?["w:val"], "Hyperlink1")

        // No styles at all: Word's built-in set.
        let empty = WrittenDocx(DocModel())
        let builtIn = try XCTUnwrap(empty.xml("word/styles.xml")).all("w:style").compactMap { $0["w:styleId"] }
        for id in ["Normal", "Heading1", "Title", "Strong", "TableGrid", "FootnoteReference"] {
            XCTAssertTrue(builtIn.contains(id), id)
        }
    }

    func testUnknownStyleIdsGetDefinitions() throws {
        var m = DocModel()
        var p = DocParagraph(runs: [DocRun("x")])
        p.styleId = "Code"
        p.runs[0].styleId = "MyChar"
        var t = DocTable(numberOfColumns: 1, cells: [DocTableCell(row: 0, column: 0)])
        t.styleId = "FancyTable"
        m.blocks = [.paragraph(p), .table(t)]
        let d = WrittenDocx(m)
        let styles = try XCTUnwrap(d.xml("word/styles.xml")).all("w:style")
        XCTAssertEqual(styles.first { $0["w:styleId"] == "Code" }?["w:type"], "paragraph")
        XCTAssertEqual(styles.first { $0["w:styleId"] == "MyChar" }?["w:type"], "character")
        XCTAssertEqual(styles.first { $0["w:styleId"] == "FancyTable" }?["w:type"], "table")
        let doc = try XCTUnwrap(d.string("word/document.xml"))
        XCTAssertTrue(doc.contains("<w:pStyle w:val=\"Code\"/>"))
        XCTAssertTrue(doc.contains("<w:rStyle w:val=\"MyChar\"/>"))
        XCTAssertTrue(doc.contains("<w:tblStyle w:val=\"FancyTable\"/>"))
    }

    // MARK: - Run and paragraph properties relative to styles

    func testRunPropertiesAreRelativeToStyles() throws {
        let d = WrittenDocx(Self.richModel())
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        func run(_ text: String) -> XNode? { doc.all("w:r").first { $0.wordText == text } }

        // A heading run with exactly the style's formatting: only the script properties.
        XCTAssertEqual(run("כותרת ראשית")?.child("w:rPr")?.childNames, ["w:rtl", "w:lang"])
        let h1 = try XCTUnwrap(doc.all("w:p").first { $0.wordText == "כותרת ראשית" })
        XCTAssertEqual(h1.child("w:pPr")?.childNames, ["w:pStyle", "w:bidi"])

        // Bold from the paragraph style, turned off on the run.
        XCTAssertEqual(run("מודגש מהסגנון")?.child("w:rPr")?.childNames, ["w:rtl", "w:lang"])
        let off = try XCTUnwrap(run(" לא מודגש")?.child("w:rPr"))
        XCTAssertEqual(off.child("w:b")?["w:val"], "0")
        XCTAssertEqual(off.child("w:bCs")?["w:val"], "0")

        // Plain Normal text: no font or size (they come from docDefaults).
        XCTAssertEqual(run("רגיל ")?.child("w:rPr")?.childNames, ["w:rtl", "w:lang"])
        XCTAssertEqual(run("מודגש ")?.child("w:rPr")?.childNames, ["w:b", "w:bCs", "w:rtl", "w:lang"])
        XCTAssertEqual(run("קו כפול ")?.first("w:u")?["w:val"], "double")
        XCTAssertNotNil(run("קו חוצה כפול ")?.first("w:dstrike"))
        XCTAssertNotNil(run("caps")?.first("w:caps"))
        XCTAssertNotNil(run("small caps")?.first("w:smallCaps"))
        XCTAssertEqual(run("מרווח ")?.first("w:spacing")?["w:val"], "30")
        XCTAssertEqual(run("אדום ")?.first("w:color")?["w:val"], "C00000")
        XCTAssertEqual(run("2")?.first("w:vertAlign")?["w:val"], "superscript")

        // Character style: w:rStyle, its bold not repeated.
        XCTAssertEqual(run(" חזק")?.child("w:rPr")?.childNames, ["w:rStyle", "w:rtl", "w:lang"])
        XCTAssertEqual(run(" חזק")?.first("w:rStyle")?["w:val"], "Strong")

        // Links: Hyperlink style implied, colour and underline inherited from it.
        let link = try XCTUnwrap(doc.all("w:hyperlink").first { $0["r:id"] != nil })
        XCTAssertEqual(link.first("w:rPr")?.childNames, ["w:rStyle", "w:rtl", "w:lang"])
        XCTAssertEqual(link.first("w:rStyle")?["w:val"], "Hyperlink")
        XCTAssertEqual(link["w:history"], "1")
        let anchor = try XCTUnwrap(doc.all("w:hyperlink").first { $0["w:anchor"] != nil })
        XCTAssertEqual(anchor["w:anchor"], "_Toc1")
        XCTAssertNil(anchor["r:id"])
    }

    func testColorAndToggleOverrides() throws {
        var m = DocModel()
        m.styles = WordStyles.builtIn(bodyFont: "Arial", bodySize: 11)
        var styles = m.styles
        // A bold heading containing a Strong run: both styles set bold, so the run states it.
        var h = styles.style(id: "Heading1")!
        h.run.bold = true
        styles[styles.firstIndex { $0.id == "Heading1" }!] = h
        m.styles = styles
        var p = h.paragraph
        p.styleId = "Heading1"
        var auto = h.run
        auto.content = .text("black")
        auto.colorHex = nil
        var strong = h.run
        strong.content = .text("strong")
        strong.styleId = "Strong"
        p.runs = [auto, strong]
        m.blocks = [.paragraph(p)]
        let doc = try XCTUnwrap(WrittenDocx(m).xml("word/document.xml"))
        let black = try XCTUnwrap(doc.all("w:r").first { $0.wordText == "black" })
        XCTAssertEqual(black.first("w:color")?["w:val"], "auto")
        let s = try XCTUnwrap(doc.all("w:r").first { $0.wordText == "strong" })
        XCTAssertEqual(s.child("w:rPr")?.childNames, ["w:rStyle", "w:b", "w:bCs"])
        XCTAssertNil(s.first("w:b")?["w:val"])
    }

    func testInternalLinksAndDerivedStyleToggles() throws {
        var m = DocModel()
        var styles = WordStyles.builtIn(bodyFont: "Arial", bodySize: 11)
        var boldHeading = styles.style(id: "Heading1")!
        boldHeading.run.bold = true
        styles[styles.firstIndex { $0.id == "Heading1" }!] = boldHeading
        var plainChild = DocStyle(id: "PlainHeading", name: "Plain Heading", kind: .paragraph)
        plainChild.basedOn = "Heading1"
        plainChild.headingLevel = 1
        plainChild.paragraph = boldHeading.paragraph
        plainChild.run = boldHeading.run
        plainChild.run.bold = false
        styles.append(plainChild)
        m.styles = styles
        var hash = DocRun("toc")
        hash.link = "#_Toc42"
        m.blocks = [.paragraph(DocParagraph(runs: [hash]))]
        let d = WrittenDocx(m)
        let style = try XCTUnwrap(d.xml("word/styles.xml")).all("w:style").first { $0["w:styleId"] == "PlainHeading" }
        XCTAssertEqual(style?.child("w:rPr")?.childNames, ["w:b", "w:bCs"])
        XCTAssertEqual(style?.first("w:b")?["w:val"], "0")
        XCTAssertNil(style?.first("w:outlineLvl"))   // same level as its parent
        let link = try XCTUnwrap(d.xml("word/document.xml")?.first("w:hyperlink"))
        XCTAssertEqual(link["w:anchor"], "_Toc42")
        XCTAssertNil(link["r:id"])
        XCTAssertFalse(try XCTUnwrap(d.string("word/_rels/document.xml.rels")).contains("hyperlink"))
    }

    func testHighlightMapping() throws {
        let doc = try XCTUnwrap(WrittenDocx(Self.richModel()).xml("word/document.xml"))
        let yellow = try XCTUnwrap(doc.all("w:r").first { $0.wordText == "מסומן " })
        XCTAssertEqual(yellow.first("w:highlight")?["w:val"], "yellow")
        XCTAssertNil(yellow.first("w:shd"))
        let orange = try XCTUnwrap(doc.all("w:r").first { $0.wordText == "מסומן כתום " })
        XCTAssertNil(orange.first("w:highlight"))
        XCTAssertEqual(orange.first("w:shd")?["w:fill"], "FFCC99")
        for (hex, name) in [("00ff00", "green"), ("#000080", "darkBlue"), ("C0C0C0", "lightGray"), ("808000", "darkYellow")] {
            var r = DocRun("x")
            r.highlightHex = hex
            let xml = DocxWriter().runPropertyElements(r, base: DocxWriter.RunBase(run: DocRun("")))
            XCTAssertEqual(xml, "<w:highlight w:val=\"\(name)\"/>")
        }
        var bad = DocRun("x")
        bad.colorHex = "not a colour"
        XCTAssertEqual(DocxWriter().runPropertyElements(bad, base: DocxWriter.RunBase(run: DocRun(""))), "")
    }

    func testListParagraphIndentsAreRelativeToTheLevel() throws {
        let doc = try XCTUnwrap(WrittenDocx(Self.richModel()).xml("word/document.xml"))
        let first = try XCTUnwrap(doc.all("w:p").first { $0.wordText == "פריט ראשון" })
        let ppr = try XCTUnwrap(first.child("w:pPr"))
        XCTAssertEqual(ppr.childNames, ["w:pStyle", "w:numPr", "w:bidi"])
        XCTAssertEqual(ppr.first("w:ilvl")?["w:val"], "0")
        XCTAssertEqual(ppr.first("w:numId")?["w:val"], "1")
        let sub = try XCTUnwrap(doc.all("w:p").first { $0.wordText == "פריט משנה" })
        XCTAssertEqual(sub.first("w:ilvl")?["w:val"], "1")
        XCTAssertNil(sub.first("w:ind"))
        let english = try XCTUnwrap(doc.all("w:p").first { $0.wordText == "Decimal one" })
        XCTAssertEqual(english.first("w:bidi")?["w:val"], "0")
        let indented = try XCTUnwrap(doc.all("w:p").first { $0.wordText == "Indented differently" })
        XCTAssertEqual(indented.first("w:ind")?.attributes, ["w:left": "1440"])
    }

    // MARK: - Numbering

    func testNumberingXML() throws {
        let d = WrittenDocx(Self.richModel())
        let numbering = try XCTUnwrap(d.xml("word/numbering.xml"))
        let abstracts = numbering.all("w:abstractNum")
        // hebrew, decimal+continued (one counter group), letters, bullets.
        XCTAssertEqual(abstracts.count, 4)
        XCTAssertEqual(numbering.childNames.filter { $0 == "w:abstractNum" }.count, 4)
        let nums = numbering.all("w:num")
        XCTAssertEqual(nums.map { $0["w:numId"]! }, ["1", "2", "3", "4", "5"])
        let abstractOf = Dictionary(uniqueKeysWithValues: nums.map { ($0["w:numId"]!, $0.child("w:abstractNumId")!["w:val"]!) })
        XCTAssertEqual(abstractOf["2"], abstractOf["3"])
        XCTAssertNotEqual(abstractOf["1"], abstractOf["2"])
        let continued = try XCTUnwrap(nums.first { $0["w:numId"] == "3" })
        XCTAssertEqual(continued.child("w:lvlOverride")?["w:ilvl"], "0")
        XCTAssertEqual(continued.first("w:startOverride")?["w:val"], "5")

        func levels(_ numId: String) -> [XNode] {
            let a = abstractOf[numId]!
            return abstracts.first { $0["w:abstractNumId"] == a }!.children.filter { $0.name == "w:lvl" }
        }
        let hebrew = levels("1")
        XCTAssertEqual(hebrew.count, 9)
        XCTAssertEqual(hebrew[0].child("w:numFmt")?["w:val"], "hebrew1")
        XCTAssertEqual(hebrew[0].child("w:lvlText")?["w:val"], "%1.")
        XCTAssertEqual(hebrew[0].child("w:start")?["w:val"], "1")
        XCTAssertEqual(hebrew[0].child("w:lvlJc")?["w:val"], "left")
        XCTAssertEqual(hebrew[0].first("w:ind")?["w:left"], "720")
        XCTAssertEqual(hebrew[0].first("w:ind")?["w:hanging"], "360")
        XCTAssertEqual(hebrew[2].child("w:numFmt")?["w:val"], "hebrew2")
        XCTAssertEqual(levels("4")[0].child("w:lvlText")?["w:val"], "%1)")
        XCTAssertEqual(levels("4")[0].child("w:numFmt")?["w:val"], "lowerLetter")
        XCTAssertEqual(levels("4")[2].child("w:lvlJc")?["w:val"], "right")
        let bullet = levels("5")[0]
        XCTAssertEqual(bullet.child("w:numFmt")?["w:val"], "bullet")
        XCTAssertEqual(bullet.child("w:lvlText")?["w:val"], "•")
        XCTAssertNil(bullet.first("w:rFonts"))   // real Unicode bullet in the paragraph's font
        XCTAssertNotNil(abstracts.first?.child("w:nsid"))
        XCTAssertNotNil(abstracts.first?.child("w:multiLevelType"))
    }

    func testNumberingEdgeCases() throws {
        var m = DocModel()
        var legal = ListLibrary.numbered(id: 9, style: .legal)
        legal.levels[1].restartAfterLevel = 0
        legal.levels[1].suffix = .space
        legal.levels[1].isLegal = true
        legal.levels[0].markerFont = "Symbol"
        legal.levels[2].markerFont = "Segoe UI Symbol"
        var short = DocList(id: 0, levels: [DocListLevel(format: .none, text: "<&>", start: 1)])
        short.counterGroup = nil
        var dup = ListLibrary.bulleted(id: 9)
        dup.levels[0].text = "X"
        m.lists = [legal, short, dup]
        var p = DocParagraph(runs: [DocRun("x")])
        p.list = DocListRef(listId: 0, level: 12)
        var missing = DocParagraph(runs: [DocRun("y")])
        missing.list = DocListRef(listId: 42, level: 0)
        m.blocks = [.paragraph(p), .paragraph(missing)]
        let d = WrittenDocx(m)
        let numbering = try XCTUnwrap(d.xml("word/numbering.xml"))
        XCTAssertEqual(numbering.all("w:num").map { $0["w:numId"]! }, ["9", "10"])
        let lvls = numbering.all("w:abstractNum")[0].children.filter { $0.name == "w:lvl" }
        XCTAssertEqual(lvls[1].child("w:lvlRestart")?["w:val"], "0")
        XCTAssertEqual(lvls[1].child("w:suff")?["w:val"], "space")
        XCTAssertNotNil(lvls[1].child("w:isLgl"))
        XCTAssertNil(lvls[0].first("w:rFonts"))             // Symbol dropped
        XCTAssertEqual(lvls[2].first("w:rFonts")?["w:ascii"], "Segoe UI Symbol")
        XCTAssertEqual(numbering.all("w:abstractNum")[0].child("w:multiLevelType")?["w:val"], "multilevel")
        XCTAssertTrue(try XCTUnwrap(d.string("word/numbering.xml")).contains("w:val=\"&lt;&amp;&gt;\""))
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let paragraphs = doc.all("w:p")
        XCTAssertEqual(paragraphs[0].first("w:numId")?["w:val"], "10")
        XCTAssertEqual(paragraphs[0].first("w:ilvl")?["w:val"], "8")
        XCTAssertNil(paragraphs[1].first("w:numPr"))
        XCTAssertEqual(SchemaOrder.violations(in: numbering), [])
    }

    func testNumberedParagraphStyle() throws {
        var m = DocModel()
        var styles = WordStyles.builtIn(bodyFont: "Arial", bodySize: 11)
        var listBullet = DocStyle(id: "ListBullet", name: "List Bullet", kind: .paragraph)
        listBullet.basedOn = "Normal"
        listBullet.paragraph = styles.normal!.paragraph
        listBullet.paragraph.list = DocListRef(listId: 3, level: 0)
        listBullet.paragraph.startIndent = 36
        listBullet.paragraph.firstLineIndent = -18
        listBullet.run = styles.normal!.run
        styles.append(listBullet)
        m.styles = styles
        m.lists = [ListLibrary.bulleted(id: 3)]
        var inList = listBullet.paragraph
        inList.styleId = "ListBullet"
        inList.runs = [DocRun("bullet")]
        var notInList = inList
        notInList.list = nil
        notInList.runs = [DocRun("plain")]
        m.blocks = [.paragraph(inList), .paragraph(notInList)]
        let d = WrittenDocx(m)
        let style = try XCTUnwrap(d.xml("word/styles.xml")).all("w:style").first { $0["w:styleId"] == "ListBullet" }
        XCTAssertEqual(style?.first("w:numId")?["w:val"], "3")
        XCTAssertEqual(style?.first("w:ind")?["w:left"], "720")
        XCTAssertEqual(style?.first("w:ind")?["w:hanging"], "360")
        let paragraphs = try XCTUnwrap(d.xml("word/document.xml")).all("w:p")
        XCTAssertEqual(paragraphs[0].first("w:numId")?["w:val"], "3")
        XCTAssertNil(paragraphs[0].first("w:ind"))
        XCTAssertEqual(paragraphs[1].first("w:numId")?["w:val"], "0")
        XCTAssertNil(paragraphs[1].first("w:ind"))
    }

    func testNoNumberingPartWithoutLists() throws {
        let d = WrittenDocx(DocxWriterTests.sampleModel())
        XCTAssertFalse(d.zip.contains("word/numbering.xml"))
        XCTAssertFalse(try XCTUnwrap(d.string("[Content_Types].xml")).contains("numbering"))
        XCTAssertFalse(try XCTUnwrap(d.string("word/_rels/document.xml.rels")).contains("numbering"))
        XCTAssertFalse(d.zip.contains("word/footnotes.xml"))
    }

    // MARK: - Headers and footers

    func testRichHeadersAndFooters() throws {
        let d = WrittenDocx(Self.richModel())
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let body = try XCTUnwrap(doc.child("w:body"))
        let sectPr = try XCTUnwrap(body.children.last)
        XCTAssertEqual(sectPr.name, "w:sectPr")
        let rels = try XCTUnwrap(d.xml("word/_rels/document.xml.rels")).all("Relationship")
        func target(_ id: String?) -> String? { rels.first { $0["Id"] == id }?["Target"] }
        let headers = sectPr.children.filter { $0.name == "w:headerReference" }
        let footers = sectPr.children.filter { $0.name == "w:footerReference" }
        XCTAssertEqual(Set(headers.compactMap { $0["w:type"] }), ["default", "even", "first"])
        XCTAssertEqual(Set(footers.compactMap { $0["w:type"] }), ["default", "even", "first"])
        XCTAssertNotNil(sectPr.child("w:titlePg"))
        XCTAssertNotNil(sectPr.child("w:bidi"))
        XCTAssertEqual(sectPr.child("w:pgMar")?["w:header"], "600")
        XCTAssertEqual(sectPr.child("w:pgMar")?["w:footer"], "560")
        XCTAssertNil(sectPr.child("w:pgNumType"))   // only in the first section
        let firstSection = try XCTUnwrap(doc.all("w:sectPr").first)
        XCTAssertEqual(firstSection.child("w:pgNumType")?["w:start"], "3")

        // The first-page header is blank; the default header has text, a PAGE field, a link and an image.
        let firstHeader = try XCTUnwrap(target(headers.first { $0["w:type"] == "first" }?["r:id"]))
        XCTAssertEqual(try XCTUnwrap(d.xml("word/\(firstHeader)")).wordText, "")
        let mainFile = try XCTUnwrap(target(headers.first { $0["w:type"] == "default" }?["r:id"]))
        let main = try XCTUnwrap(d.xml("word/\(mainFile)"))
        XCTAssertEqual(main.name, "w:hdr")
        XCTAssertTrue(main.wordText.contains("כותרת עליונה"))
        XCTAssertEqual(main.first("w:pStyle")?["w:val"], "Header")
        let headerRels = try XCTUnwrap(d.xml("word/_rels/\(mainFile).rels")).all("Relationship")
        XCTAssertEqual(headerRels.count, 2)
        let link = try XCTUnwrap(headerRels.first { $0["TargetMode"] == "External" })
        XCTAssertEqual(link["Target"], "https://example.com/%D7%9B%D7%AA%D7%91?a=1%20b")
        XCTAssertEqual(headerRels.first { $0["TargetMode"] == nil }?["Target"], "media/image1.png")

        // Complex PAGE field.
        let fieldRuns = main.all("w:r").filter { $0.child("w:fldChar") != nil || $0.child("w:instrText") != nil }
        XCTAssertEqual(fieldRuns.map { $0.child("w:fldChar")?["w:fldCharType"] ?? "instr" }, ["begin", "instr", "separate", "end"])
        XCTAssertEqual(main.first("w:instrText")?.text, " PAGE ")
        XCTAssertEqual(main.first("w:instrText")?["xml:space"], "preserve")

        let footerFile = try XCTUnwrap(target(footers.first { $0["w:type"] == "default" }?["r:id"]))
        let footer = try XCTUnwrap(d.string("word/\(footerFile)"))
        XCTAssertTrue(footer.contains("<w:instrText xml:space=\"preserve\"> NUMPAGES </w:instrText>"))
        XCTAssertTrue(footer.contains("<w:jc w:val=\"center\"/>"))

        let settings = try XCTUnwrap(d.xml("word/settings.xml"))
        XCTAssertNotNil(settings.child("w:evenAndOddHeaders"))
        XCTAssertFalse(d.zip.contains("docProps/custom.xml"))
    }

    func testLegacyHeaderFooterPathIsKept() throws {
        let d = WrittenDocx(DocxWriterTests.sampleModel())
        let header = try XCTUnwrap(d.string("word/header1.xml"))
        XCTAssertTrue(header.contains(">כתב — </w:t>"))
        XCTAssertTrue(header.contains(">Ktav</w:t>"))
        let footer = try XCTUnwrap(d.string("word/footer1.xml"))
        XCTAssertTrue(footer.contains("<w:fldSimple w:instr=\" PAGE \">"))
        XCTAssertTrue(footer.contains("<w:fldSimple w:instr=\" NUMPAGES \">"))
        XCTAssertTrue(footer.contains("<w:bidi/>"))
        XCTAssertTrue(d.zip.contains("docProps/custom.xml"))
        XCTAssertNil(try XCTUnwrap(d.xml("word/settings.xml")).child("w:evenAndOddHeaders"))
    }

    func testRichHeadersWinOverLegacySettings() throws {
        var m = DocxWriterTests.sampleModel()
        m.headers.primary = [.paragraph(DocParagraph(runs: [DocRun("Rich header")]))]
        let d = WrittenDocx(m)
        XCTAssertTrue(try XCTUnwrap(d.string("word/header1.xml")).contains("Rich header"))
        XCTAssertFalse(d.zip.contains("word/header2.xml"))
        XCTAssertFalse(d.zip.contains("word/footer1.xml"))
        // The legacy settings are still stored for older Ktav versions.
        XCTAssertTrue(d.zip.contains("docProps/custom.xml"))
    }

    // MARK: - Notes

    func testFootnotesAndEndnotes() throws {
        let d = WrittenDocx(Self.richModel())
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let ref = try XCTUnwrap(doc.all("w:r").first { $0.child("w:footnoteReference") != nil })
        XCTAssertEqual(ref.child("w:footnoteReference")?["w:id"], "1")
        XCTAssertEqual(ref.child("w:rPr")?.childNames, ["w:rStyle"])
        XCTAssertEqual(ref.first("w:rStyle")?["w:val"], "FootnoteReference")
        let endRef = try XCTUnwrap(doc.all("w:r").first { $0.child("w:endnoteReference") != nil })
        XCTAssertEqual(endRef.child("w:endnoteReference")?["w:id"], "1")
        XCTAssertEqual(endRef.first("w:rStyle")?["w:val"], "EndnoteReference")

        let notes = try XCTUnwrap(d.xml("word/footnotes.xml"))
        let footnotes = notes.children.filter { $0.name == "w:footnote" }
        XCTAssertEqual(footnotes.map { $0["w:id"]! }, ["-1", "0", "1"])
        XCTAssertEqual(footnotes[0]["w:type"], "separator")
        XCTAssertNotNil(footnotes[0].first("w:separator"))
        XCTAssertEqual(footnotes[1]["w:type"], "continuationSeparator")
        XCTAssertNotNil(footnotes[1].first("w:continuationSeparator"))
        let note = footnotes[2]
        XCTAssertEqual(note.first("w:pStyle")?["w:val"], "FootnoteText")
        let firstRun = try XCTUnwrap(note.first("w:p")?.children.first { $0.name == "w:r" })
        XCTAssertNotNil(firstRun.child("w:footnoteRef"))
        XCTAssertEqual(firstRun.first("w:rStyle")?["w:val"], "FootnoteReference")
        XCTAssertEqual(note.wordText, "הערת שוליים ראשונה")

        let endnotes = try XCTUnwrap(d.xml("word/endnotes.xml")).children.filter { $0.name == "w:endnote" }
        XCTAssertEqual(endnotes.map { $0["w:id"]! }, ["-1", "0", "1"])
        XCTAssertEqual(endnotes[2].first("w:pStyle")?["w:val"], "EndnoteText")
        XCTAssertNotNil(endnotes[2].first("w:endnoteRef"))

        let settings = try XCTUnwrap(d.xml("word/settings.xml"))
        XCTAssertEqual(settings.child("w:footnotePr")?.children.map { $0["w:id"]! }, ["-1", "0"])
        XCTAssertEqual(settings.child("w:endnotePr")?.children.map { $0["w:id"]! }, ["-1", "0"])
    }

    func testNoteWithTableAndImageHasItsOwnRelationships() throws {
        var m = DocModel()
        let table = DocTable(numberOfColumns: 1, cells: [DocTableCell(row: 0, column: 0, paragraphs: [DocParagraph(runs: [DocRun("cell")])])])
        let note = DocNote(kind: .footnote, blocks: [.table(table),
                                                     .paragraph(DocParagraph(runs: [DocRun(image: DocImage(data: Self.png, fileExtension: "png", widthPoints: 5, heightPoints: 5))]))])
        let nestedNote = DocNote(kind: .footnote, blocks: [])
        var inHeader = DocParagraph(runs: [DocRun("h"), DocRun(note: nestedNote)])
        inHeader.styleId = nil
        m.headers.primary = [.paragraph(inHeader)]
        m.blocks = [.paragraph(DocParagraph(runs: [DocRun("a"), DocRun(note: note), DocRun(note: DocNote(kind: .footnote, blocks: []))]))]
        let d = WrittenDocx(m)
        let notes = try XCTUnwrap(d.xml("word/footnotes.xml")).children.filter { $0.name == "w:footnote" }
        XCTAssertEqual(notes.count, 4)
        // The mark goes into a paragraph before the table; the image's relationship is in footnotes.xml.rels.
        XCTAssertEqual(notes[2].children.first?.name, "w:p")
        XCTAssertNotNil(notes[2].children.first?.first("w:footnoteRef"))
        XCTAssertEqual(notes[2].children[1].name, "w:tbl")
        XCTAssertEqual(notes[3].children.count, 1)   // empty note: the mark alone
        let rels = try XCTUnwrap(d.xml("word/_rels/footnotes.xml.rels")).all("Relationship")
        XCTAssertEqual(rels.first?["Target"], "media/image1.png")
        XCTAssertFalse(try XCTUnwrap(d.string("word/header1.xml")).contains("footnoteReference"))
    }

    // MARK: - Tables

    func testTableGridAndProperties() throws {
        let doc = try XCTUnwrap(WrittenDocx(Self.richModel()).xml("word/document.xml"))
        let tables = try XCTUnwrap(doc.child("w:body")).children.filter { $0.name == "w:tbl" }
        XCTAssertEqual(tables.count, 2)
        let t = tables[0]
        let tblPr = try XCTUnwrap(t.child("w:tblPr"))
        XCTAssertEqual(tblPr.childNames, ["w:tblStyle", "w:bidiVisual", "w:tblW", "w:jc", "w:tblBorders",
                                          "w:tblLayout", "w:tblCellMar"])
        XCTAssertEqual(tblPr.child("w:tblStyle")?["w:val"], "TableGrid")
        XCTAssertEqual(tblPr.child("w:tblW")?["w:w"], "8000")
        XCTAssertEqual(tblPr.child("w:tblW")?["w:type"], "dxa")
        XCTAssertEqual(tblPr.child("w:jc")?["w:val"], "center")
        XCTAssertEqual(tblPr.first("w:top")?["w:sz"], "8")
        XCTAssertEqual(tblPr.first("w:top")?["w:color"], "4472C4")
        XCTAssertEqual(tblPr.child("w:tblCellMar")?.child("w:left")?["w:w"], "120")
        XCTAssertEqual(t.child("w:tblGrid")?.children.map { $0["w:w"]! }, ["2400", "4000", "1600"])
        let rows = t.children.filter { $0.name == "w:tr" }
        XCTAssertNotNil(rows[0].child("w:trPr")?.child("w:tblHeader"))
        XCTAssertNil(rows[1].child("w:trPr"))
        let header = rows[0].children.filter { $0.name == "w:tc" }
        XCTAssertEqual(header[0].first("w:tcW")?["w:w"], "2400")
        XCTAssertEqual(header[0].first("w:shd")?["w:fill"], "D9E2F3")
        XCTAssertEqual(header[2].first("w:vAlign")?["w:val"], "center")
        // Nested table in the middle cell, followed by the paragraph Word requires.
        let middle = rows[1].children.filter { $0.name == "w:tc" }[1]
        XCTAssertEqual(middle.children.map(\.name), ["w:tcPr", "w:p", "w:tbl", "w:p"])
        XCTAssertEqual(middle.child("w:tbl")?.child("w:tblGrid")?.children.map { $0["w:w"]! }, ["1200", "1200"])
        for tc in t.all("w:tc") { XCTAssertNotNil(tc.child("w:p"), "cell without paragraph") }

        let plain = tables[1]
        XCTAssertNil(plain.first("w:tblStyle"))
        XCTAssertEqual(plain.first("w:tblBorders")?.children.map { $0["w:val"]! }, Array(repeating: "nil", count: 6))
        XCTAssertEqual(plain.first("w:tblW")?["w:type"], "pct")
        let merged = plain.children.filter { $0.name == "w:tr" }.map { $0.children.filter { $0.name == "w:tc" }[0] }
        XCTAssertEqual(merged[0].first("w:vMerge")?["w:val"], "restart")
        XCTAssertNotNil(merged[1].first("w:vMerge"))
        XCTAssertNil(merged[1].first("w:vMerge")?["w:val"])
    }

    func testPartialColumnWidthsAndCellWidths() throws {
        var m = DocModel()
        var cell = DocTableCell(row: 0, column: 0, paragraphs: [DocParagraph(runs: [DocRun("a")])])
        cell.widthPoints = 50
        var t = DocTable(numberOfColumns: 3, cells: [cell])
        t.columnWidths = [100]
        m.blocks = [.table(t)]
        let doc = try XCTUnwrap(WrittenDocx(m).xml("word/document.xml"))
        let grid = try XCTUnwrap(doc.first("w:tblGrid")).children.map { Int($0["w:w"]!)! }
        XCTAssertEqual(grid.count, 3)
        XCTAssertEqual(grid[0], 2000)
        XCTAssertEqual(grid[1], grid[2])
        XCTAssertEqual(grid.reduce(0, +), DocxWriter.twWidth(m.page.contentWidth), accuracy: 2)
        XCTAssertEqual(doc.first("w:tcW")?["w:w"], "1000")
        // Body ends with a paragraph after the final table.
        XCTAssertEqual(doc.child("w:body")?.childNames.suffix(2), ["w:p", "w:sectPr"])
    }

    // MARK: - Sections and images

    func testSectionBreakWritesSectPrInParagraph() throws {
        let doc = try XCTUnwrap(WrittenDocx(Self.richModel()).xml("word/document.xml"))
        let sections = doc.all("w:sectPr")
        XCTAssertEqual(sections.count, 2)
        let inner = sections[0]
        XCTAssertEqual(inner.parent?.name, "w:pPr")
        XCTAssertEqual(inner.parent?.children.last?.name, "w:sectPr")
        XCTAssertNil(inner.child("w:type"))
        XCTAssertEqual(inner.children.filter { $0.name == "w:headerReference" }.count, 3)
        XCTAssertNotNil(inner.child("w:pgSz"))
        // The break after the paragraph is continuous: that is the next section's start type.
        XCTAssertEqual(sections[1].child("w:type")?["w:val"], "continuous")
        XCTAssertEqual(inner.children.filter { $0.name == "w:headerReference" }.map { $0["r:id"]! },
                       sections[1].children.filter { $0.name == "w:headerReference" }.map { $0["r:id"]! })
    }

    func testImageAltTextAndContentTypes() throws {
        var m = DocModel()
        var emf = DocImage(data: Data([1, 0, 0, 0] + [UInt8](repeating: 0, count: 36) + [0x20, 0x45, 0x4D, 0x46]), fileExtension: "", widthPoints: 10, heightPoints: 10)
        emf.altText = "a < b"
        let tiff = DocImage(data: Data([0x49, 0x49, 0x2A, 0x00]), fileExtension: "tif", widthPoints: 10, heightPoints: 10)
        let bmp = DocImage(data: Data([0x42, 0x4D]), fileExtension: "bmp", widthPoints: 10, heightPoints: 10)
        let wmf = DocImage(data: Data([0xD7, 0xCD, 0xC6, 0x9A]), fileExtension: "WMF", widthPoints: 10, heightPoints: 10)
        let jpg = DocImage(data: Data([0xFF, 0xD8, 0xFF]), fileExtension: "jpg", widthPoints: 10, heightPoints: 10)
        m.blocks = [.paragraph(DocParagraph(runs: [emf, tiff, bmp, wmf, jpg].map { DocRun(image: $0) }))]
        let d = WrittenDocx(m)
        for name in ["image1.emf", "image2.tiff", "image3.bmp", "image4.wmf", "image5.jpeg"] {
            XCTAssertTrue(d.zip.contains("word/media/\(name)"), name)
        }
        let types = try XCTUnwrap(d.string("[Content_Types].xml"))
        for t in ["Extension=\"emf\" ContentType=\"image/x-emf\"", "Extension=\"tiff\" ContentType=\"image/tiff\"",
                  "Extension=\"bmp\" ContentType=\"image/bmp\"", "Extension=\"wmf\" ContentType=\"image/x-wmf\"",
                  "Extension=\"jpeg\" ContentType=\"image/jpeg\""] {
            XCTAssertTrue(types.contains(t), t)
        }
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        XCTAssertEqual(doc.first("wp:docPr")?["descr"], "a < b")
        XCTAssertEqual(Set(doc.all("wp:docPr").compactMap { $0["id"] }).count, 5)
    }

    func testDocPrIdsAreUniqueAcrossParts() throws {
        let d = WrittenDocx(Self.richModel())
        var ids: [String] = []
        for part in d.zip.names where part.hasPrefix("word/") && part.hasSuffix(".xml") {
            ids += try XCTUnwrap(d.xml(part)).all("wp:docPr").compactMap { $0["id"] }
        }
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testLanguages() {
        XCTAssertEqual(DocxWriter.StyleSheet.languages(nil).latin, "en-US")
        XCTAssertEqual(DocxWriter.StyleSheet.languages(nil).bidi, "he-IL")
        XCTAssertEqual(DocxWriter.StyleSheet.languages("ar-SA").bidi, "ar-SA")
        XCTAssertEqual(DocxWriter.StyleSheet.languages("en-GB").latin, "en-GB")
        XCTAssertEqual(DocxWriter.StyleSheet.languages("en-GB").bidi, "he-IL")
    }

    func testNonFiniteValuesDoNotCrash() throws {
        var m = DocModel()
        var p = DocParagraph(runs: [DocRun("x")])
        p.spaceBefore = .nan
        p.startIndent = .infinity
        p.lineHeightMultiple = -.infinity
        p.runs[0].fontSize = .nan
        p.runs[0].characterSpacing = .infinity
        var t = DocTable(numberOfColumns: 1, cells: [DocTableCell(row: 0, column: 0)])
        t.columnWidths = [.nan]
        t.borderWidth = .infinity
        m.blocks = [.paragraph(p), .table(t)]
        m.headerDistance = .nan
        let d = WrittenDocx(m)
        XCTAssertNotNil(d.xml("word/document.xml"))
    }

    /// Edge-case documents: every part must parse and follow the schema order (and, with
    /// KTAV_DOCX_OUT set, they are written out for external validation).
    func testEdgeCaseDocumentsAreWellFormed() throws {
        var samples: [(String, DocModel)] = [("empty", DocModel()), ("legacy", DocxWriterTests.sampleModel())]

        var lists = DocModel()
        var legal = ListLibrary.numbered(id: 9, style: .legal)
        legal.levels[1].isLegal = true
        legal.levels[1].restartAfterLevel = 0
        legal.levels[1].suffix = .nothing
        var shared = ListLibrary.numbered(id: 10, style: .upperRoman)
        shared.counterGroup = 1
        var sharedOther = ListLibrary.numbered(id: 11, style: .hebrewParen)
        sharedOther.counterGroup = 1
        sharedOther.startOverrides = [0: 3, 2: 7]
        lists.lists = [legal, shared, sharedOther, DocList(id: -4, levels: [])]
        lists.blocks = [9, 10, 11, -4].map { id in
            var p = DocParagraph(runs: [DocRun("item \(id)")])
            p.list = DocListRef(listId: id, level: 1)
            return .paragraph(p)
        }
        samples.append(("lists", lists))

        var notes = DocModel()
        let table = DocTable(numberOfColumns: 2, cells: [DocTableCell(row: 0, column: 1, rowSpan: 3, columnSpan: 2)])
        notes.blocks = [.paragraph(DocParagraph(runs: [DocRun(note: DocNote(kind: .endnote, blocks: [.table(table)])),
                                                       DocRun(note: DocNote(kind: .footnote, blocks: []))])),
                        .table(table)]
        notes.headers.even = [.table(table)]
        notes.footers.first = []
        notes.differentFirstPage = true
        notes.evenAndOddHeaders = true
        samples.append(("notes", notes))

        var breaks = DocModel()
        breaks.page = PageGeometry(paper: .letter, orientation: .landscape, margins: .narrow)
        breaks.blocks = [DocSectionBreak.nextPage, .evenPage, .oddPage].map { kind in
            var p = DocParagraph(runs: [DocRun("section \(kind.rawValue)")])
            p.sectionBreak = kind
            p.pageBreakBefore = true
            return .paragraph(p)
        }
        breaks.headerFooter.differentFirstPage = true
        breaks.headerFooter.startNumber = 0
        samples.append(("sections", breaks))

        for (name, model) in samples {
            let d = WrittenDocx(model)
            for part in d.zip.names where part.hasSuffix(".xml") || part.hasSuffix(".rels") {
                let node = try XCTUnwrap(d.xml(part), "\(name): \(part) is not well-formed")
                XCTAssertEqual(SchemaOrder.violations(in: node, part: "\(name):\(part)"), [])
            }
            if let outDir = ProcessInfo.processInfo.environment["KTAV_DOCX_OUT"] {
                try d.data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("edge-\(name).docx"))
            }
        }
    }

    static func matches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }
}
