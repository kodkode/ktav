import XCTest
@testable import KtavCore

/// Regression tests for defects found in the writer audit: complex-script fonts lost on save,
/// symbol-font bullets, optional hyphens, list start overrides and attribute escaping.
final class WriterAuditFixTests: XCTestCase {
    typealias F = DocxFixture

    static func roundTrip(_ m: DocModel) throws -> DocModel { try DocxReader().read(DocxWriter().write(m)) }

    /// Word's styles with Normal in Arial 12 (Latin) / David 14 (complex script), plus `extra` styles.
    static func arialDavidStyles(extra: String = "") -> String {
        let normal = "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/>"
        return F.wordStyles
            .replacingOccurrences(of: normal, with: normal
                + "<w:rPr><w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\" w:cs=\"David\"/><w:sz w:val=\"24\"/><w:szCs w:val=\"28\"/></w:rPr>")
            .replacingOccurrences(of: "</w:styles>", with: extra + "</w:styles>")
    }

    static func run(_ p: DocParagraph, containing text: String) -> DocRun? {
        p.runs.first { $0.text?.contains(text) == true }
    }

    // MARK: 1 – complex-script font and size equal to the base's Latin ones

    func testRunComplexScriptFontEqualToStyleLatinFontSurvivesSaving() throws {
        var f = F(body: """
            <w:p><w:pPr><w:bidi/></w:pPr><w:r><w:rPr><w:rFonts w:cs="Arial"/><w:szCs w:val="24"/><w:rtl/></w:rPr>\
            <w:t>שלום</w:t></w:r></w:p>
            """ + F.sectPr)
        f.styles = Self.arialDavidStyles()
        let m = try f.read()
        XCTAssertEqual(m.styles.normal?.run.csFontFamily, "David", "fixture patched")
        let run = try XCTUnwrap(m.paragraphs[0].runs.first)
        XCTAssertEqual(run.fontFamily, "Arial")
        XCTAssertEqual(run.fontSize, 12)

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let back = try XCTUnwrap(try Self.roundTrip(m).paragraphs[0].runs.first)
        XCTAssertEqual(back.fontFamily, "Arial", "the Hebrew text keeps its font instead of the style's cs font")
        XCTAssertEqual(back.fontSize, 12, "and its size instead of the style's szCs")
    }

    func testStyleComplexScriptFontEqualToBaseLatinFontSurvivesSaving() throws {
        var f = F(body: """
            <w:p><w:pPr><w:pStyle w:val="AllArial"/><w:bidi/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>כותרת</w:t></w:r></w:p>
            """ + F.sectPr)
        f.styles = Self.arialDavidStyles(extra: """
            <w:style w:type="paragraph" w:customStyle="1" w:styleId="AllArial"><w:name w:val="All Arial"/>\
            <w:basedOn w:val="Normal"/><w:rPr><w:rFonts w:cs="Arial"/><w:szCs w:val="24"/></w:rPr></w:style>
            """)
        let m = try f.read()
        let style = try XCTUnwrap(m.styles.style(id: "AllArial"))
        XCTAssertEqual(style.run.fontFamily, "Arial")
        XCTAssertNil(style.run.csFontFamily, "cs font = Latin font")
        XCTAssertNil(style.run.csFontSize)
        XCTAssertEqual(m.paragraphs[0].runs.first?.fontFamily, "Arial")

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let back = try Self.roundTrip(m)
        let backStyle = try XCTUnwrap(back.styles.style(id: "AllArial"))
        XCTAssertEqual(backStyle.run.fontFamily, "Arial")
        XCTAssertNil(backStyle.run.csFontFamily, "the style does not fall back to Normal's cs font")
        XCTAssertNil(backStyle.run.csFontSize)
        XCTAssertEqual(back.paragraphs[0].runs.first?.fontFamily, "Arial")
        XCTAssertEqual(back.paragraphs[0].runs.first?.fontSize, 12)
    }

    func testRunComplexScriptFontUnderCharacterStyleThatSetsTheFont() throws {
        var f = F(body: """
            <w:p><w:r><w:rPr><w:rStyle w:val="Mono"/><w:rFonts w:cs="David"/><w:szCs w:val="28"/></w:rPr><w:t>abc</w:t></w:r></w:p>
            """ + F.sectPr)
        f.styles = Self.arialDavidStyles(extra: """
            <w:style w:type="character" w:customStyle="1" w:styleId="Mono"><w:name w:val="Mono"/>\
            <w:basedOn w:val="DefaultParagraphFont"/><w:rPr><w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" \
            w:cs="Courier New"/><w:sz w:val="20"/><w:szCs w:val="20"/></w:rPr></w:style>
            """)
        let m = try f.read()
        let run = try XCTUnwrap(m.paragraphs[0].runs.first)
        XCTAssertEqual(run.fontFamily, "Courier New")
        XCTAssertEqual(run.csFontFamily, "David")
        XCTAssertEqual(run.fontSize, 10)
        XCTAssertEqual(run.csFontSize, 14)

        DocxFidelityTests.assertWellFormed(WrittenDocx(m))
        let back = try XCTUnwrap(try Self.roundTrip(m).paragraphs[0].runs.first)
        XCTAssertEqual(back.fontFamily, "Courier New")
        XCTAssertEqual(back.csFontFamily, "David", "the character style's cs font is the base, not the paragraph style's")
        XCTAssertEqual(back.fontSize, 10)
        XCTAssertEqual(back.csFontSize, 14)
    }

    // MARK: 2 – digits and neutral text flagged w:rtl keep the run's font

    func testDigitsOfLatinRunsInRightToLeftParagraphsKeepFontAndSize() throws {
        var f = F(body: """
            <w:p><w:pPr><w:bidi/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve">מחיר </w:t></w:r>\
            <w:r><w:t>2026</w:t></w:r></w:p>\
            <w:p><w:pPr><w:bidi/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve">גרסת </w:t></w:r>\
            <w:r><w:t>Word 2016</w:t></w:r></w:p>
            """ + F.sectPr)
        f.styles = Self.arialDavidStyles()
        let m = try f.read()
        let digits = try XCTUnwrap(Self.run(m.paragraphs[0], containing: "2026"))
        XCTAssertEqual(digits.fontFamily, "Arial")
        XCTAssertEqual(digits.fontSize, 12)
        XCTAssertEqual(digits.csFontFamily, "David")

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        // Direction is written as before: the digits follow the paragraph.
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let written = try XCTUnwrap(doc.all("w:r").first { $0.wordText == "2026" })
        XCTAssertNotNil(written.first("w:rtl"))

        let back = try Self.roundTrip(m)
        let backDigits = try XCTUnwrap(Self.run(back.paragraphs[0], containing: "2026"))
        XCTAssertEqual(backDigits.fontFamily, "Arial", "digits are not switched to the cs font")
        XCTAssertEqual(backDigits.fontSize, 12)
        let version = try XCTUnwrap(Self.run(back.paragraphs[1], containing: "2016"))
        XCTAssertEqual(version.fontFamily, "Arial")
        XCTAssertEqual(version.fontSize, 12)
        let word = try XCTUnwrap(Self.run(back.paragraphs[1], containing: "Word"))
        XCTAssertEqual(word.fontFamily, "Arial")
        XCTAssertEqual(word.fontSize, 12)
        // Hebrew text still uses the complex-script font and size.
        let hebrew = try XCTUnwrap(Self.run(back.paragraphs[0], containing: "מחיר"))
        XCTAssertEqual(hebrew.fontFamily, "David")
        XCTAssertEqual(hebrew.fontSize, 14)
    }

    // MARK: 3 – symbol-font bullets the reader could not convert

    func testUnmappedSymbolFontBulletsKeepTheirFont() throws {
        func level(_ i: Int, _ text: String, _ font: String) -> String {
            """
            <w:lvl w:ilvl="\(i)"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="\(text)"/>\
            <w:lvlJc w:val="left"/><w:pPr><w:ind w:left="\(720 * (i + 1))" w:hanging="360"/></w:pPr>\
            <w:rPr><w:rFonts w:ascii="\(font)" w:hAnsi="\(font)" w:hint="default"/></w:rPr></w:lvl>
            """
        }
        var f = F(body: F.paragraph("done", pPr: "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr>") + F.sectPr)
        f.numbering = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:numbering \(F.ns)><w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>\
            \(level(0, "\u{F052}", "Wingdings 2"))\(level(1, "R", "Wingdings 2"))\(level(2, "\u{F0B7}", "Symbol"))\
            </w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>
            """
        let m = try f.read()
        let levels = try XCTUnwrap(m.lists.first?.levels)
        XCTAssertEqual(levels.map(\.text), ["\u{F052}", "R", "•"])
        XCTAssertEqual(levels.map(\.markerFont), ["Wingdings 2", "Wingdings 2", nil])

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let numbering = try XCTUnwrap(d.xml("word/numbering.xml"))
        let lvls = numbering.all("w:abstractNum")[0].children.filter { $0.name == "w:lvl" }
        XCTAssertEqual(lvls[0].first("w:rFonts")?["w:ascii"], "Wingdings 2", "a private-use bullet needs its symbol font")
        XCTAssertEqual(lvls[1].first("w:rFonts")?["w:ascii"], "Wingdings 2", "so does an unconverted character code")
        XCTAssertNil(lvls[2].first("w:rFonts"), "a bullet converted to Unicode has no symbol font")

        let back = try XCTUnwrap(try Self.roundTrip(m).lists.first?.levels)
        XCTAssertEqual(Array(back.prefix(3)).map(\.text), ["\u{F052}", "R", "•"])
        XCTAssertEqual(Array(back.prefix(3)).map(\.markerFont), ["Wingdings 2", "Wingdings 2", nil])
    }

    func testSymbolFontOfUnicodeMarkersIsStillDropped() {
        var converted = DocListLevel(format: .bullet, text: "•")
        converted.markerFont = "Symbol"
        XCTAssertNil(converted.effectiveMarkerFont)
        var numbered = DocListLevel(format: .decimal, text: "%1.")
        numbered.markerFont = "Wingdings"
        XCTAssertNil(numbered.effectiveMarkerFont)
        var plain = DocListLevel(format: .bullet, text: "o")
        plain.markerFont = "Courier New"
        XCTAssertEqual(plain.effectiveMarkerFont, "Courier New")
        var unmapped = DocListLevel(format: .bullet, text: "\u{F0A8}")
        unmapped.markerFont = "Webdings"
        XCTAssertEqual(unmapped.effectiveMarkerFont, "Webdings")
    }

    // MARK: 4 – optional and non-breaking hyphens

    func testSoftAndNonBreakingHyphensAreWrittenAsElements() throws {
        var m = DocModel()
        m.blocks = [.paragraph(DocParagraph(runs: [DocRun("co\u{00AD}operate re\u{2011}enter")])),
                    .paragraph(DocParagraph(runs: [DocRun("מילה ארו\u{00AD}כה A\u{2011}B")], isRTL: true))]
        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let paragraphs = doc.all("w:p")
        XCTAssertEqual(paragraphs[0].all("w:softHyphen").count, 1)
        XCTAssertEqual(paragraphs[0].all("w:noBreakHyphen").count, 1)
        XCTAssertEqual(paragraphs[1].all("w:softHyphen").count, 1)
        XCTAssertEqual(paragraphs[1].all("w:noBreakHyphen").count, 1)
        XCTAssertEqual(paragraphs[0].wordText, "cooperate reenter", "no literal U+00AD / U+2011 in w:t")
        // The hyphens stay inside their script run (same direction as the text around them).
        let first = try XCTUnwrap(paragraphs[0].all("w:r").first)
        XCTAssertEqual(first.childNames.filter { $0 != "w:rPr" }, ["w:t", "w:softHyphen", "w:t", "w:noBreakHyphen", "w:t"])
        let latin = try XCTUnwrap(paragraphs[1].all("w:r").first { $0.wordText == "AB" })
        XCTAssertNil(latin.first("w:rtl"))
        XCTAssertNotNil(latin.child("w:noBreakHyphen"))

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.blocks.plainText, ["co\u{00AD}operate re\u{2011}enter", "מילה ארו\u{00AD}כה A\u{2011}B"])
    }

    // MARK: 5 – start overrides of several levels

    func testStartOverridesOfAllLevelsApplyInLevelOrder() {
        let levels = (0..<9).map { DocListLevel(format: .decimal, text: "%\($0 + 1).", start: 1) }
        var list = DocList(id: 1, levels: levels)
        for i in 0..<9 { list.startOverrides[i] = 10 + i }
        // Deepest level first: a paragraph restarts only the levels below its own, so every level
        // still has its override when it is first used.
        let items = (0..<9).reversed().map { ListNumbering.Item(list: list, level: $0) as ListNumbering.Item? }
        XCTAssertEqual(ListNumbering.markers(for: items), (0..<9).reversed().map { "\(10 + $0)." })
        // A deeper level used before a shallower one (the order must not depend on hashing).
        var two = DocList(id: 2, levels: levels)
        two.startOverrides = [0: 3, 2: 7]
        XCTAssertEqual(ListNumbering.markers(for: [ListNumbering.Item(list: two, level: 2), ListNumbering.Item(list: two, level: 0)]),
                       ["7.", "3."])
    }

    // MARK: 6 – line breaks and tabs in attribute values

    func testAlternativeTextKeepsLineBreaksAndTabs() throws {
        var image = DocImage(data: F.png, fileExtension: "png", widthPoints: 20, heightPoints: 20)
        image.altText = "First line\nSecond\tline\r\"quoted\" & <tagged>"
        var m = DocModel()
        m.blocks = [.paragraph(DocParagraph(runs: [DocRun(image: image)]))]
        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let xml = try XCTUnwrap(d.string("word/document.xml"))
        XCTAssertTrue(xml.contains("descr=\"First line&#10;Second&#9;line&#13;&quot;quoted&quot; &amp; &lt;tagged&gt;\""))
        let back = try Self.roundTrip(m)
        guard case .image(let img)? = back.paragraphs.first?.runs.first?.content else { return XCTFail("no image") }
        XCTAssertEqual(img.altText, image.altText)
        XCTAssertEqual(DocxWriter.esc("a\tb\nc"), "a\tb\nc", "element text is unchanged")
    }

    // MARK: Tables whose only borders are on some cells

    func testTableWithOnlyCellBordersGetsNoGrid() throws {
        let line = "w:val=\"single\" w:sz=\"8\" w:space=\"0\" w:color=\"000000\""
        let f = F(body: """
            <w:tbl><w:tblPr><w:tblW w:w="0" w:type="auto"/></w:tblPr><w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="2000"/></w:tblGrid>\
            <w:tr><w:tc><w:tcPr><w:tcW w:w="2000" w:type="dxa"/><w:tcBorders><w:bottom \(line)/></w:tcBorders></w:tcPr>\(F.paragraph("Name"))</w:tc>\
            <w:tc><w:tcPr><w:tcW w:w="2000" w:type="dxa"/></w:tcPr>\(F.paragraph("plain"))</w:tc></w:tr>\
            <w:tr><w:tc><w:tcPr><w:tcW w:w="2000" w:type="dxa"/></w:tcPr>\(F.paragraph("a"))</w:tc>\
            <w:tc><w:tcPr><w:tcW w:w="2000" w:type="dxa"/></w:tcPr>\(F.paragraph("b"))</w:tc></w:tr></w:tbl>
            """ + F.paragraph("after") + F.sectPr)
        let m = try f.read()
        let table = try XCTUnwrap(m.tables.first)
        XCTAssertTrue(table.bordered)
        XCTAssertNil(table.borders, "the table itself has no borders")
        XCTAssertNotNil(table.cells[0].borders?.bottom)
        XCTAssertNil(table.cells[1].borders)

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let tableBorders = try XCTUnwrap(doc.first("w:tblBorders"))
        XCTAssertEqual(Set(tableBorders.children.compactMap { $0["w:val"] }), ["nil"], "no grid appears on the other cells")
        let back = try XCTUnwrap(try Self.roundTrip(m).tables.first)
        XCTAssertTrue((back.borders ?? DocBorders()).isEmpty)
        XCTAssertNotNil(back.cells[0].borders?.bottom)
        XCTAssertNil(back.cells[0].borders?.top)
    }
}
