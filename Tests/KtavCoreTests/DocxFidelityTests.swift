import XCTest
@testable import KtavCore

/// Word fidelity: per-section properties, borders, bookmarks, hidden text, complex-script fonts,
/// shading, field formats, cropped and floating pictures, table rows — read from Word-like XML,
/// written, and read back.
final class DocxFidelityTests: XCTestCase {

    typealias F = DocxFixture

    static func roundTrip(_ m: DocModel) throws -> DocModel { try DocxReader().read(DocxWriter().write(m)) }

    static func assertWellFormed(_ d: WrittenDocx, file: StaticString = #filePath, line: UInt = #line) {
        for part in d.zip.names where part.hasSuffix(".xml") || part.hasSuffix(".rels") {
            guard let node = d.xml(part) else { XCTFail("\(part) is not well-formed", file: file, line: line); continue }
            XCTAssertEqual(SchemaOrder.violations(in: node, part: part), [], file: file, line: line)
        }
    }

    static func part(_ root: String, _ text: String) -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:\(root) \(F.ns)><w:p><w:r><w:t>\(text)</w:t></w:r></w:p></w:\(root)>"
    }

    /// Strips headers and footers (compared separately as text).
    static func layout(_ s: DocSection?) -> DocSection? {
        guard var s else { return nil }
        s.headers = DocHeaderFooterSet()
        s.footers = DocHeaderFooterSet()
        return s
    }

    static func text(_ blocks: [DocBlock]?) -> String? { blocks.map { $0.plainText.joined(separator: "|") } }

    // MARK: Sections

    static func sectionsFixture() -> F {
        let body = """
        \(F.paragraph("Cover page"))\
        <w:p><w:r><w:t>roman</w:t></w:r><w:r><w:br w:type="column"/></w:r><w:r><w:t>after</w:t></w:r></w:p>\
        <w:p><w:pPr><w:sectPr><w:headerReference w:type="default" r:id="rId30"/><w:headerReference w:type="first" r:id="rId31"/>\
        <w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" \
        w:footer="708" w:gutter="0"/><w:pgNumType w:fmt="lowerRoman" w:start="1"/><w:cols w:space="708"/><w:titlePg/>\
        </w:sectPr></w:pPr><w:r><w:t>end of front matter</w:t></w:r></w:p>\
        <w:p><w:r><w:t>left column</w:t></w:r><w:r><w:br w:type="column"/></w:r><w:r><w:t>right column</w:t></w:r></w:p>\
        <w:p><w:pPr><w:sectPr><w:type w:val="continuous"/><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/>\
        <w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/>\
        <w:pgNumType w:start="1"/><w:cols w:num="2" w:space="720" w:sep="1"/></w:sectPr></w:pPr><w:r><w:t>end of landscape</w:t></w:r></w:p>\
        \(F.paragraph("Last section"))\
        <w:sectPr><w:footerReference w:type="default" r:id="rId32"/><w:type w:val="nextPage"/><w:pgSz w:w="11906" w:h="16838"/>\
        <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/>\
        <w:pgNumType w:fmt="hebrew1"/><w:cols w:space="720" w:equalWidth="0"><w:col w:w="3000" w:space="500"/><w:col w:w="5000"/>\
        </w:cols><w:bidi/></w:sectPr>
        """
        var f = F(body: body)
        f.parts = ["word/header1.xml": part("hdr", "Main header"), "word/header2.xml": part("hdr", "Cover header"),
                   "word/footer1.xml": part("ftr", "Body footer")]
        f.rels = [("rId30", "header", "header1.xml", false), ("rId31", "header", "header2.xml", false),
                  ("rId32", "footer", "footer1.xml", false)]
        return f
    }

    func testEverySectionKeepsItsOwnProperties() throws {
        let m = try Self.sectionsFixture().read()
        let ps = m.paragraphs
        XCTAssertEqual(ps.map(\.plainText), ["Cover page", "roman\u{000C}after", "end of front matter",
                                             "left column\u{2028}right column", "end of landscape", "Last section"],
                       "a column break is a page break in one column, a line break in two")
        XCTAssertEqual(ps.map(\.sectionBreak), [nil, nil, .continuous, nil, .nextPage, nil])
        XCTAssertEqual(ps.map { $0.section != nil }, [false, false, true, false, true, false])

        let front = try XCTUnwrap(ps[2].section)
        XCTAssertEqual(front.start, .nextPage)
        XCTAssertEqual(front.page, PageGeometry(paper: .a4))
        XCTAssertEqual(front.headerDistance, 35.4, accuracy: 0.001)
        XCTAssertTrue(front.differentFirstPage)
        XCTAssertEqual(front.pageNumberStart, 1)
        XCTAssertEqual(front.pageNumberFormat, .lowerRoman)
        XCTAssertNil(front.columns, "one column")
        XCTAssertFalse(front.rtl)
        XCTAssertEqual(Self.text(front.headers.primary), "Main header")
        XCTAssertEqual(Self.text(front.headers.first), "Cover header")
        XCTAssertTrue(front.footers.isEmpty)

        let landscape = try XCTUnwrap(ps[4].section)
        XCTAssertEqual(landscape.start, .continuous)
        XCTAssertEqual(landscape.page.orientation, .landscape)
        XCTAssertEqual(landscape.page.margins.top, 56.7, accuracy: 0.001)
        XCTAssertEqual(landscape.headerDistance, 28.35, accuracy: 0.001)
        XCTAssertEqual(landscape.pageNumberStart, 1)
        XCTAssertNil(landscape.pageNumberFormat)
        XCTAssertFalse(landscape.differentFirstPage)
        XCTAssertEqual(landscape.columns, DocColumns(count: 2, space: 36, separator: true))
        XCTAssertEqual(Self.text(landscape.headers.primary), "Main header", "inherited from the previous section")
        XCTAssertEqual(Self.text(landscape.headers.first), "Cover header")

        // The final section is the document's.
        XCTAssertEqual(m.page, PageGeometry(paper: .a4))
        XCTAssertNil(m.pageNumberStart)
        XCTAssertEqual(m.firstPageNumberStart, 1)
        XCTAssertEqual(m.pageNumberFormat, .hebrew1)
        XCTAssertEqual(m.columns, DocColumns(count: 2, space: 25, separator: false, widths: [150, 250]))
        XCTAssertTrue(m.rtlSection)
        XCTAssertFalse(m.differentFirstPage)
        XCTAssertEqual(Self.text(m.headers.primary), "Main header")
        XCTAssertEqual(Self.text(m.footers.primary), "Body footer")
    }

    func testSectionsAreWrittenPerSectionAndReadBack() throws {
        let m = try Self.sectionsFixture().read()
        let d = WrittenDocx(m)
        Self.assertWellFormed(d)
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let sects = doc.all("w:sectPr")
        XCTAssertEqual(sects.count, 3)
        XCTAssertNil(sects[0].child("w:type"))
        XCTAssertNotNil(sects[0].child("w:titlePg"))
        XCTAssertEqual(sects[0].child("w:pgNumType")?.attributes, ["w:fmt": "lowerRoman", "w:start": "1"])
        XCTAssertNil(sects[0].child("w:cols"), "w:cols only for several columns")
        XCTAssertEqual(sects[1].child("w:type")?["w:val"], "continuous")
        XCTAssertEqual(sects[1].child("w:pgSz")?["w:orient"], "landscape")
        XCTAssertEqual(sects[1].child("w:cols")?.attributes, ["w:num": "2", "w:sep": "1", "w:space": "720"])
        XCTAssertNil(sects[1].child("w:titlePg"))
        XCTAssertEqual(sects[2].child("w:type")?["w:val"], "nextPage")
        XCTAssertEqual(sects[2].child("w:pgNumType")?.attributes, ["w:fmt": "hebrew1"])
        XCTAssertEqual(sects[2].child("w:cols")?["w:equalWidth"], "0")
        XCTAssertEqual(sects[2].child("w:cols")?.children.map { $0["w:w"] ?? "" }, ["3000", "5000"])
        XCTAssertNotNil(sects[2].child("w:bidi"))

        // Identical headers share one part; sections without a footer get a blank one.
        func refs(_ s: XNode, _ name: String) -> [String: String] {
            var out: [String: String] = [:]
            for r in s.children where r.name == name { out[r["w:type"] ?? ""] = r["r:id"] }
            return out
        }
        XCTAssertEqual(Set(sects.map { refs($0, "w:headerReference")["default"] ?? "" }).count, 1)
        XCTAssertEqual(Set(sects.map { refs($0, "w:headerReference")["first"] ?? "" }).count, 1)
        XCTAssertEqual(Set(sects.map { refs($0, "w:footerReference")["default"] ?? "" }).count, 2)
        XCTAssertEqual(d.zip.names.filter { $0.hasPrefix("word/header") }.count, 2)
        XCTAssertEqual(d.zip.names.filter { $0.hasPrefix("word/footer") }.count, 2)

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.paragraphs.map(\.sectionBreak), m.paragraphs.map(\.sectionBreak))
        XCTAssertEqual(back.paragraphs.map { Self.layout($0.section) }, m.paragraphs.map { Self.layout($0.section) })
        XCTAssertEqual(back.paragraphs.map { Self.text($0.section?.headers.primary) }, m.paragraphs.map { Self.text($0.section?.headers.primary) })
        XCTAssertEqual(back.paragraphs.map { Self.text($0.section?.headers.first) }, m.paragraphs.map { Self.text($0.section?.headers.first) })
        XCTAssertEqual(Self.text(back.paragraphs[2].section?.footers.primary), "", "blank footer part")
        XCTAssertEqual(back.page, m.page)
        XCTAssertEqual(back.pageNumberStart, m.pageNumberStart)
        XCTAssertEqual(back.pageNumberFormat, m.pageNumberFormat)
        XCTAssertEqual(back.columns, m.columns)
        XCTAssertEqual(back.rtlSection, m.rtlSection)
        XCTAssertEqual(back.differentFirstPage, m.differentFirstPage)
        XCTAssertEqual(Self.text(back.footers.primary), "Body footer")
        XCTAssertEqual(back.paragraphs[3].plainText, "left column\u{2028}right column")
    }

    func testPageNumberStartAndOptionsWithoutHeaders() throws {
        // A model without section properties: the start number is the first page's.
        var legacy = DocModel()
        legacy.differentFirstPage = true
        legacy.evenAndOddHeaders = true
        legacy.pageNumberStart = 5
        var a = DocParagraph(runs: [DocRun("a")])
        a.sectionBreak = .nextPage
        legacy.blocks = [.paragraph(a), .paragraph(DocParagraph(runs: [DocRun("b")]))]
        let d = WrittenDocx(legacy)
        let sects = try XCTUnwrap(d.xml("word/document.xml")).all("w:sectPr")
        XCTAssertEqual(sects.map { $0.child("w:pgNumType")?["w:start"] }, ["5", nil])
        XCTAssertEqual(sects.map { $0.child("w:titlePg") != nil }, [true, true], "titlePg without any header")
        XCTAssertNotNil(try XCTUnwrap(d.xml("word/settings.xml")).child("w:evenAndOddHeaders"))
        let back = try Self.roundTrip(legacy)
        XCTAssertEqual(back.firstPageNumberStart, 5)
        XCTAssertTrue(back.differentFirstPage)
        XCTAssertTrue(back.evenAndOddHeaders)

        // With section properties every section keeps its own start.
        var m = DocModel()
        m.pageNumberStart = 10
        var first = DocParagraph(runs: [DocRun("one")])
        first.sectionBreak = .oddPage
        first.section = DocSection(start: .evenPage, page: PageGeometry(paper: .letter), pageNumberStart: 3, pageNumberFormat: .upperRoman)
        m.blocks = [.paragraph(first), .paragraph(DocParagraph(runs: [DocRun("two")]))]
        let w = try XCTUnwrap(WrittenDocx(m).xml("word/document.xml")).all("w:sectPr")
        XCTAssertEqual(w.map { $0.child("w:type")?["w:val"] }, ["evenPage", "oddPage"])
        let roundTripped = try Self.roundTrip(m)
        XCTAssertEqual(roundTripped.paragraphs[0].section, first.section)
        XCTAssertEqual(roundTripped.paragraphs[0].sectionBreak, .oddPage)
        XCTAssertEqual(roundTripped.pageNumberStart, 10)
        XCTAssertEqual(roundTripped.firstPageNumberStart, 3)

        // Hostile numbers are clamped to Word's 32-bit range.
        XCTAssertEqual(XVal.int("9223372036854775807"), Int(Int32.max))
        XCTAssertEqual(XVal.int("-9223372036854775808"), Int(Int32.min))
        let hostile = try F(body: F.paragraph("x") + "<w:sectPr><w:pgNumType w:start=\"9223372036854775807\"/></w:sectPr>").read()
        XCTAssertEqual(hostile.pageNumberStart, Int(Int32.max))
    }

    // MARK: Borders

    func testParagraphBordersFromStylesAndDirectFormatting() throws {
        var f = F(body: """
            <w:p><w:pPr><w:pBdr><w:top w:val="single" w:sz="4" w:space="1" w:color="FF0000"/>\
            <w:left w:val="dotted" w:sz="8" w:space="4" w:color="auto"/><w:bottom w:val="double" w:sz="12" w:space="1" \
            w:color="auto"/><w:between w:val="single" w:sz="4" w:space="1" w:color="auto"/></w:pBdr></w:pPr>\
            <w:r><w:t>boxed</w:t></w:r></w:p>\
            <w:p><w:pPr><w:pStyle w:val="Ruled"/></w:pPr><w:r><w:t>ruled</w:t></w:r></w:p>\
            <w:p><w:pPr><w:pStyle w:val="Ruled"/><w:pBdr><w:bottom w:val="nil"/></w:pBdr></w:pPr><w:r><w:t>not ruled</w:t></w:r></w:p>
            """ + F.sectPr)
        f.styles = F.wordStyles.replacingOccurrences(of: "</w:styles>", with: """
            <w:style w:type="paragraph" w:styleId="Ruled"><w:name w:val="Ruled"/><w:basedOn w:val="Normal"/><w:qFormat/>\
            <w:pPr><w:pBdr><w:bottom w:val="single" w:sz="8" w:space="1" w:color="4472C4" w:themeColor="accent1"/></w:pBdr></w:pPr></w:style></w:styles>
            """)
        let m = try f.read()
        let ps = m.paragraphs
        var boxed = DocBorders()
        boxed.top = DocBorder(style: "single", width: 0.5, colorHex: "FF0000", space: 1)
        boxed.start = DocBorder(style: "dotted", width: 1, colorHex: nil, space: 4)
        boxed.bottom = DocBorder(style: "double", width: 1.5, colorHex: nil, space: 1)
        boxed.between = DocBorder(style: "single", width: 0.5, colorHex: nil, space: 1)
        XCTAssertEqual(ps[0].borders, boxed)
        var ruled = DocBorders()
        ruled.bottom = DocBorder(style: "single", width: 1, colorHex: "4472C4", space: 1)
        XCTAssertEqual(ps[1].borders, ruled, "from the paragraph style")
        XCTAssertNil(ps[2].borders, "removed by direct formatting")
        XCTAssertEqual(m.styles.style(id: "Ruled")?.paragraph.borders, ruled)

        let d = WrittenDocx(m)
        Self.assertWellFormed(d)
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let first = try XCTUnwrap(doc.all("w:p").first { $0.wordText == "boxed" }?.child("w:pPr")?.child("w:pBdr"))
        XCTAssertEqual(first.childNames, ["w:top", "w:left", "w:bottom", "w:between"])
        XCTAssertEqual(first.child("w:top")?.attributes, ["w:val": "single", "w:sz": "4", "w:space": "1", "w:color": "FF0000"])
        XCTAssertNil(doc.all("w:p").first { $0.wordText == "ruled" }?.first("w:pBdr"), "the style supplies it")
        XCTAssertEqual(doc.all("w:p").first { $0.wordText == "not ruled" }?.first("w:pBdr")?.child("w:bottom")?["w:val"], "nil")
        let style = try XCTUnwrap(d.xml("word/styles.xml")).all("w:style").first { $0["w:styleId"] == "Ruled" }
        XCTAssertEqual(style?.first("w:pBdr")?.child("w:bottom")?["w:color"], "4472C4")

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.paragraphs.map(\.borders), ps.map(\.borders))
        XCTAssertEqual(back.styles.style(id: "Ruled")?.paragraph.borders, ruled)
    }

    func testTableBordersRowHeightsAndGridGaps() throws {
        func cell(_ text: String, tcPr: String = "") -> String { DocxReaderStructureTests.cell(text, tcPr: tcPr) }
        let body = """
        <w:tbl><w:tblPr><w:tblW w:w="0" w:type="auto"/><w:tblBorders>\
        <w:top w:val="single" w:sz="12" w:space="0" w:color="000000"/><w:bottom w:val="single" w:sz="12" w:space="0" w:color="000000"/>\
        <w:insideH w:val="single" w:sz="4" w:space="0" w:color="auto"/></w:tblBorders></w:tblPr>\
        <w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="2000"/><w:gridCol w:w="2000"/></w:tblGrid>\
        <w:tr><w:trPr><w:trHeight w:val="1000" w:hRule="exact"/></w:trPr>\
        \(cell("a", tcPr: "<w:tcBorders><w:top w:val=\"nil\"/><w:bottom w:val=\"dotted\" w:sz=\"8\" w:space=\"0\" w:color=\"auto\"/></w:tcBorders>"))\
        \(cell("b"))\(cell("c"))</w:tr>\
        <w:tr><w:trPr><w:gridBefore w:val="1"/><w:wBefore w:w="2000" w:type="dxa"/><w:trHeight w:val="400"/></w:trPr>\(cell("d"))\(cell("e"))</w:tr>\
        <w:tr><w:trPr><w:gridAfter w:val="1"/><w:wAfter w:w="2000" w:type="dxa"/></w:trPr>\(cell("f"))\(cell("g"))</w:tr></w:tbl><w:p/>
        """
        let m = try F(body: body + F.sectPr).read()
        let t = try XCTUnwrap(m.tables.first)
        var expected = DocBorders()
        expected.top = DocBorder(style: "single", width: 1.5, colorHex: "000000")
        expected.bottom = expected.top
        expected.insideH = DocBorder(style: "single", width: 0.5)
        XCTAssertEqual(t.borders, expected)
        XCTAssertTrue(t.bordered)
        XCTAssertEqual(t.rowHeights, [DocRowHeight(value: 50, exact: true), DocRowHeight(value: 20, exact: false), nil])
        XCTAssertEqual(t.numberOfColumns, 3)
        XCTAssertEqual(t.cells.map { "\($0.row),\($0.column)" }, ["0,0", "0,1", "0,2", "1,1", "1,2", "2,0", "2,1"])
        var a = DocBorders()
        a.bottom = DocBorder(style: "dotted", width: 1)
        XCTAssertEqual(t.cells[0].borders, a, "explicit nil top; start/end resolved from the table (none)")
        XCTAssertNil(t.cells[1].borders)

        let d = WrittenDocx(m)
        Self.assertWellFormed(d)
        let tbl = try XCTUnwrap(d.xml("word/document.xml")?.first("w:tbl"))
        let tb = try XCTUnwrap(tbl.first("w:tblBorders"))
        XCTAssertEqual(tb.children.map { "\($0.name)=\($0["w:val"] ?? "")" },
                       ["w:top=single", "w:left=nil", "w:bottom=single", "w:right=nil", "w:insideH=single", "w:insideV=nil"])
        XCTAssertEqual(tb.child("w:top")?["w:sz"], "12")
        let rows = tbl.children.filter { $0.name == "w:tr" }
        XCTAssertEqual(rows[0].child("w:trPr")?.child("w:trHeight")?.attributes, ["w:val": "1000", "w:hRule": "exact"])
        XCTAssertEqual(rows[1].child("w:trPr")?.childNames, ["w:gridBefore", "w:wBefore", "w:trHeight"])
        XCTAssertEqual(rows[1].child("w:trPr")?.child("w:trHeight")?["w:hRule"], "atLeast")
        XCTAssertEqual(rows[1].children.filter { $0.name == "w:tc" }.count, 2, "no placeholder cell for the gap")
        XCTAssertEqual(rows[2].child("w:trPr")?.child("w:gridAfter")?["w:val"], "1")
        XCTAssertEqual(rows[2].children.filter { $0.name == "w:tc" }.count, 2)
        let tcb = try XCTUnwrap(rows[0].children.first { $0.name == "w:tc" }?.first("w:tcBorders"))
        XCTAssertEqual(tcb.children.map { "\($0.name)=\($0["w:val"] ?? "")" }, ["w:top=nil", "w:left=nil", "w:bottom=dotted", "w:right=nil"])

        let back = try XCTUnwrap(try Self.roundTrip(m).tables.first)
        XCTAssertEqual(back.borders, t.borders)
        XCTAssertEqual(back.rowHeights, t.rowHeights)
        XCTAssertEqual(back.cells.map { "\($0.row),\($0.column)" }, t.cells.map { "\($0.row),\($0.column)" })
        XCTAssertEqual(back.cells.map { $0.borders }, t.cells.map { $0.borders })
        XCTAssertEqual(back.numberOfColumns, 3)

        // A table made in Ktav keeps its uniform grid; switching borders off removes cell borders too.
        var plain = t
        plain.bordered = false
        let off = try XCTUnwrap(WrittenDocx({ var x = DocModel(); x.blocks = [.table(plain)]; return x }()).xml("word/document.xml"))
        XCTAssertEqual(off.first("w:tblBorders")?.children.map { $0["w:val"] ?? "" }, Array(repeating: "nil", count: 6))
        XCTAssertNil(off.first("w:tcBorders"))
    }

    // MARK: Bookmarks

    func testBookmarksAreKeptAndInternalLinksResolve() throws {
        let body = """
        <w:bookmarkStart w:id="0" w:name="_Toc1"/><w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>\
        <w:bookmarkStart w:id="1" w:name="_GoBack"/><w:r><w:t>Intro</w:t></w:r><w:bookmarkEnd w:id="0"/><w:bookmarkEnd w:id="1"/></w:p>\
        <w:p><w:hyperlink w:anchor="_Toc1" w:history="1"><w:r><w:t>Go to intro</w:t></w:r></w:hyperlink>\
        <w:bookmarkStart w:id="2" w:name="target2"/><w:r><w:t> x</w:t></w:r><w:bookmarkEnd w:id="2"/></w:p>\
        <w:bookmarkStart w:id="3" w:name="table"/><w:tbl><w:tblGrid><w:gridCol w:w="2000"/></w:tblGrid>\
        <w:tr>\(DocxReaderStructureTests.cell("cell"))</w:tr></w:tbl><w:bookmarkEnd w:id="3"/>\
        <w:p><w:r><w:t>last</w:t></w:r></w:p><w:bookmarkStart w:id="4" w:name="end"/><w:bookmarkEnd w:id="4"/>
        """
        var m = try F(body: body + F.sectPr).read()
        XCTAssertEqual(m.paragraphs.map(\.bookmarks), [["_Toc1"], ["target2"], ["end"]])
        XCTAssertEqual(m.paragraphs[1].runs.first?.anchor, "_Toc1")
        XCTAssertEqual(m.tables.first?.cells.first?.paragraphs.first?.bookmarks, ["table"], "a bookmark before a table")

        // A duplicate name (after copy and paste) is written once.
        var copy = m.paragraphs[1]
        copy.runs = [DocRun("copy")]
        m.blocks.append(.paragraph(copy))
        let d = WrittenDocx(m)
        Self.assertWellFormed(d)
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let starts = doc.all("w:bookmarkStart")
        XCTAssertEqual(starts.compactMap { $0["w:name"] }, ["_Toc1", "target2", "table", "end"])
        XCTAssertEqual(Set(starts.compactMap { $0["w:id"] }).count, 4)
        XCTAssertEqual(Set(doc.all("w:bookmarkEnd").compactMap { $0["w:id"] }), Set(starts.compactMap { $0["w:id"] }))
        let heading = try XCTUnwrap(doc.all("w:p").first)
        XCTAssertEqual(heading.children.first { $0.name != "w:pPr" }?.name, "w:bookmarkStart")
        XCTAssertEqual(heading.children.last?.name, "w:bookmarkEnd")
        XCTAssertEqual(doc.first("w:hyperlink")?["w:anchor"], "_Toc1")

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.paragraphs.map(\.bookmarks), [["_Toc1"], ["target2"], ["end"], []])
        XCTAssertEqual(back.tables.first?.cells.first?.paragraphs.first?.bookmarks, ["table"])
    }

    // MARK: Runs

    func testHiddenTextShadingAndHighlightRoundTrip() throws {
        var m = DocModel()
        var hidden = DocRun("secret")
        hidden.hidden = true
        var both = DocRun("both")
        both.highlightHex = "FFFF00"
        both.shadingHex = "D9D9D9"
        var shaded = DocRun("shaded")
        shaded.shadingHex = "FFFF00"
        var orange = DocRun("orange")
        orange.highlightHex = "FFCC99"
        m.blocks = [.paragraph(DocParagraph(runs: [DocRun("visible "), hidden, both, shaded, orange]))]
        let d = WrittenDocx(m)
        Self.assertWellFormed(d)
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        func rPr(_ text: String) -> XNode? { doc.all("w:r").first { $0.wordText == text }?.child("w:rPr") }
        XCTAssertNotNil(rPr("secret")?.child("w:vanish"))
        XCTAssertNil(rPr("visible ")?.child("w:vanish"))
        XCTAssertEqual(rPr("both")?.child("w:highlight")?["w:val"], "yellow")
        XCTAssertEqual(rPr("both")?.child("w:shd")?["w:fill"], "D9D9D9")
        XCTAssertNil(rPr("shaded")?.child("w:highlight"), "shading is not turned into a highlight")
        XCTAssertEqual(rPr("shaded")?.child("w:shd")?["w:fill"], "FFFF00")
        XCTAssertEqual(rPr("orange")?.child("w:shd")?["w:fill"], "FFCC99", "a colour Word cannot name as a highlight")

        let runs = try Self.roundTrip(m).paragraphs[0].runs
        XCTAssertEqual(runs.compactMap(\.text), ["visible ", "secret", "both", "shaded", "orange"])
        XCTAssertEqual(runs.map(\.hidden), [false, true, false, false, false])
        XCTAssertEqual(runs.map(\.highlightHex), [nil, nil, "FFFF00", nil, nil])
        XCTAssertEqual(runs.map(\.shadingHex), [nil, nil, "D9D9D9", "FFFF00", "FFCC99"])
    }

    func testComplexScriptFontsOfStylesDefaultsAndRuns() throws {
        var f = F(body: """
            <w:p><w:r><w:t xml:space="preserve">Word </w:t></w:r><w:r><w:rPr><w:rtl/></w:rPr><w:t>עברית</w:t></w:r>\
            <w:r><w:rPr><w:rFonts w:ascii="Georgia" w:hAnsi="Georgia" w:cs="Miriam"/></w:rPr><w:t xml:space="preserve"> direct</w:t></w:r></w:p>
            """ + F.sectPr)
        f.styles = F.wordStyles.replacingOccurrences(
            of: "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/>",
            with: "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/>"
                + "<w:rPr><w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\" w:cs=\"David\"/><w:sz w:val=\"24\"/><w:szCs w:val=\"28\"/></w:rPr>")
        XCTAssertTrue(f.styles?.contains("w:cs=\"David\"") == true, "fixture patched")
        let m = try f.read()
        let normal = try XCTUnwrap(m.styles.normal)
        XCTAssertEqual(normal.run.fontFamily, "Arial")
        XCTAssertEqual(normal.run.csFontFamily, "David")
        XCTAssertEqual(normal.run.fontSize, 12)
        XCTAssertEqual(normal.run.csFontSize, 14)
        let h1 = try XCTUnwrap(m.styles.style(id: "Heading1"))
        XCTAssertEqual(h1.run.fontFamily, "Calibri Light")
        XCTAssertEqual(h1.run.csFontFamily, "Times New Roman", "majorBidi → the theme's Hebrew font")
        XCTAssertNil(h1.run.csFontSize, "szCs equals sz")
        let runs = m.paragraphs[0].runs
        XCTAssertEqual(runs[0].fontFamily, "Arial")
        XCTAssertEqual(runs[0].csFontFamily, "David")
        XCTAssertEqual(runs[1].fontFamily, "David", "right-to-left text is shown in its cs font")
        XCTAssertNil(runs[1].csFontFamily)
        XCTAssertEqual(runs[2].fontFamily, "Georgia")
        XCTAssertEqual(runs[2].csFontFamily, "Miriam")

        let d = WrittenDocx(m)
        Self.assertWellFormed(d)
        let styles = try XCTUnwrap(d.xml("word/styles.xml"))
        let defaults = try XCTUnwrap(styles.first("w:rPrDefault"))
        XCTAssertEqual(defaults.first("w:rFonts")?["w:ascii"], "Arial")
        XCTAssertEqual(defaults.first("w:rFonts")?["w:cs"], "David")
        XCTAssertEqual(defaults.first("w:szCs")?["w:val"], "28")
        XCTAssertNil(styles.all("w:style").first { $0["w:styleId"] == "Normal" }?.first("w:rFonts"))
        let heading = styles.all("w:style").first { $0["w:styleId"] == "Heading1" }?.first("w:rFonts")
        XCTAssertEqual(heading?["w:ascii"], "Calibri Light")
        XCTAssertEqual(heading?["w:cs"], "Times New Roman")
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        XCTAssertNil(doc.all("w:r").first { $0.wordText == "Word " }?.first("w:rFonts"))
        let direct = doc.all("w:r").first { $0.wordText == " direct" }?.first("w:rFonts")
        XCTAssertEqual(direct?["w:ascii"], "Georgia")
        XCTAssertEqual(direct?["w:cs"], "Miriam")

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.styles.normal?.run.csFontFamily, "David")
        XCTAssertEqual(back.styles.normal?.run.csFontSize, 14)
        XCTAssertEqual(back.styles.style(id: "Heading1")?.run.csFontFamily, "Times New Roman")
        XCTAssertEqual(back.paragraphs[0].runs.map(\.csFontFamily), runs.map(\.csFontFamily))
        XCTAssertEqual(back.paragraphs[0].runs.map(\.fontFamily), runs.map(\.fontFamily))
    }

    func testCsHintAppliesComplexPropertiesToNeutralText() throws {
        let rPr = "<w:rFonts w:ascii=\"Times New Roman\" w:hAnsi=\"Times New Roman\" w:cs=\"David\" w:hint=\"cs\"/><w:sz w:val=\"24\"/><w:szCs w:val=\"28\"/><w:bCs/>"
        let body = """
        <w:p><w:pPr><w:bidi/></w:pPr><w:r><w:rPr>\(rPr)</w:rPr><w:t>(2024)</w:t></w:r>\
        <w:r><w:rPr>\(rPr)</w:rPr><w:t xml:space="preserve"> Word</w:t></w:r></w:p>
        """
        let runs = try F(body: body + F.sectPr).read().paragraphs[0].runs
        XCTAssertEqual(runs.first { $0.text == "(2024)" }?.fontFamily, "David")
        XCTAssertEqual(runs.first { $0.text == "(2024)" }?.fontSize, 14)
        XCTAssertEqual(runs.first { $0.text == "(2024)" }?.bold, true)
        XCTAssertEqual(runs.first { $0.text == " Word" }?.fontFamily, "Times New Roman", "strong Latin text keeps the Latin font")
    }

    func testDefaultLatinAndEastAsianLanguagesArePreserved() throws {
        var f = F(body: F.paragraph("Hallo") + F.sectPr)
        f.styles = F.wordStyles.replacingOccurrences(of: "<w:lang w:val=\"en-US\" w:eastAsia=\"en-US\" w:bidi=\"he-IL\"/>",
                                                       with: "<w:lang w:val=\"de-DE\" w:eastAsia=\"ja-JP\" w:bidi=\"ar-SA\"/>")
        let m = try f.read()
        XCTAssertEqual(m.defaultLanguage, "ar-SA")
        XCTAssertEqual(m.defaultLatinLanguage, "de-DE")
        XCTAssertEqual(m.defaultEastAsianLanguage, "ja-JP")
        let lang = try XCTUnwrap(WrittenDocx(m).xml("word/styles.xml")?.first("w:rPrDefault")?.first("w:lang"))
        XCTAssertEqual(lang.attributes, ["w:val": "de-DE", "w:eastAsia": "ja-JP", "w:bidi": "ar-SA"])
        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.defaultLatinLanguage, "de-DE")
        XCTAssertEqual(back.defaultEastAsianLanguage, "ja-JP")
        XCTAssertEqual(back.defaultLanguage, "ar-SA")
    }

    // MARK: Fields

    func testPageNumberFieldFormats() throws {
        let body = """
        <w:p><w:fldSimple w:instr=" PAGE \\* ROMAN "><w:r><w:t>IV</w:t></w:r></w:fldSimple>\
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGE \\* roman \\* MERGEFORMAT </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>iv</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:fldSimple w:instr="NUMPAGES \\* hebrew1"><w:r><w:t>ד</w:t></w:r></w:fldSimple>\
        <w:fldSimple w:instr="PAGE \\* Arabic"><w:r><w:t>4</w:t></w:r></w:fldSimple>\
        <w:fldSimple w:instr="PAGE \\*ALPHABETIC"><w:r><w:t>D</w:t></w:r></w:fldSimple></w:p>
        """
        let m = try F(body: body + F.sectPr).read()
        let fields = m.paragraphs[0].runs.compactMap { r -> DocField? in if case .field(let f) = r.content { return f } else { return nil } }
        XCTAssertEqual(fields.map(\.format), [.upperRoman, .lowerRoman, .hebrew1, nil, .upperLetter])
        XCTAssertEqual(fields.map(\.result), ["IV", "iv", "ד", "4", "D"])

        let doc = try XCTUnwrap(WrittenDocx(m).xml("word/document.xml"))
        XCTAssertEqual(doc.all("w:instrText").map(\.text),
                       [" PAGE \\* ROMAN ", " PAGE \\* roman ", " NUMPAGES \\* hebrew1 ", " PAGE ", " PAGE \\* ALPHABETIC "])
        let back = try Self.roundTrip(m).paragraphs[0].runs.compactMap { r -> DocField? in
            if case .field(let f) = r.content { return f } else { return nil }
        }
        XCTAssertEqual(back, fields)
    }

    // MARK: Pictures

    static func anchorXML(_ rid: String) -> String {
        """
        <w:drawing><wp:anchor distT="0" distB="0" distL="114300" distR="114300" simplePos="0" relativeHeight="251659264" \
        behindDoc="0" locked="0" layoutInCell="1" allowOverlap="1" wp14:anchorId="12AB34CD" wp14:editId="56EF78AB">\
        <wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="page"><wp:posOffset>4000000</wp:posOffset></wp:positionH>\
        <wp:positionV relativeFrom="paragraph"><wp:align>top</wp:align></wp:positionV><wp:extent cx="1270000" cy="635000"/>\
        <wp:effectExtent l="0" t="0" r="0" b="0"/><wp:wrapSquare wrapText="bothSides"/><wp:docPr id="5" name="Logo"/>\
        <wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/>\
        </wp:cNvGraphicFramePr><a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">\
        <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic \
        xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="5" name="logo.png"/>\
        <pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="\(rid)"/><a:srcRect r="50000"/><a:stretch><a:fillRect/>\
        </a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1270000" cy="635000"/></a:xfrm>\
        <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic>\
        <wp14:sizeRelH relativeFrom="margin"><wp14:pctWidth>0</wp14:pctWidth></wp14:sizeRelH></wp:anchor></w:drawing>
        """
    }

    func testFloatingCroppedPicturesAndSharedMedia() throws {
        let body = """
        <w:p><w:r>\(Self.anchorXML("rId40"))</w:r><w:r><w:t>wrapped text</w:t></w:r></w:p>\
        <w:p><w:r>\(DocxReaderStructureTests.inline("rId40"))</w:r><w:r>\(DocxReaderStructureTests.inline("rId41"))</w:r></w:p>
        """
        var f = F(body: body + F.sectPr)
        f.rels = [("rId40", "image", "media/image1.png", false), ("rId41", "image", "media/image2.png", false)]
        f.media = ["word/media/image1.png": F.png, "word/media/image2.png": F.png]
        let m = try f.read()
        guard case .image(let floating)? = m.paragraphs[0].runs.first?.content else { return XCTFail("floating picture") }
        XCTAssertEqual(floating.crop, DocImageCrop(right: 0.5))
        XCTAssertEqual(floating.widthPoints, 100)
        XCTAssertEqual(floating.anchor?.xml, """
            <wp:anchor allowOverlap="1" behindDoc="0" distB="0" distL="114300" distR="114300" distT="0" layoutInCell="1" \
            locked="0" relativeHeight="251659264" simplePos="0"><wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="page">\
            <wp:posOffset>4000000</wp:posOffset></wp:positionH><wp:positionV relativeFrom="paragraph"><wp:align>top</wp:align>\
            </wp:positionV><!--extent--><wp:effectExtent b="0" l="0" r="0" t="0"/><wp:wrapSquare wrapText="bothSides"/>\
            <!--graphic--></wp:anchor>
            """)
        guard case .image(let inline)? = m.paragraphs[1].runs.first?.content else { return XCTFail("inline picture") }
        XCTAssertNil(inline.anchor)
        XCTAssertNil(inline.crop)

        let d = WrittenDocx(m)
        Self.assertWellFormed(d)
        XCTAssertEqual(d.zip.names.filter { $0.hasPrefix("word/media/") }, ["word/media/image1.png"], "identical pictures share one part")
        let doc = try XCTUnwrap(d.xml("word/document.xml"))
        let anchor = try XCTUnwrap(doc.first("wp:anchor"))
        XCTAssertEqual(anchor.childNames, ["wp:simplePos", "wp:positionH", "wp:positionV", "wp:extent", "wp:effectExtent",
                                           "wp:wrapSquare", "wp:docPr", "wp:cNvGraphicFramePr", "a:graphic"])
        XCTAssertEqual(anchor.first("wp:posOffset")?.text, "4000000")
        XCTAssertEqual(anchor["relativeHeight"], "251659264")
        XCTAssertEqual(anchor.first("a:srcRect")?.attributes, ["r": "50000"])
        XCTAssertEqual(doc.all("wp:inline").count, 2)
        XCTAssertEqual(Set(doc.all("a:blip").compactMap { $0["r:embed"] }).count, 1, "one relationship for the shared picture")
        XCTAssertEqual(Set(doc.all("wp:docPr").compactMap { $0["id"] }).count, 3)

        let back = try Self.roundTrip(m)
        guard case .image(let again)? = back.paragraphs[0].runs.first?.content else { return XCTFail("floating picture") }
        XCTAssertEqual(again.anchor, floating.anchor)
        XCTAssertEqual(again.crop, floating.crop)
        XCTAssertEqual(again.data, floating.data)

        // A damaged snapshot falls back to an inline picture.
        var broken = floating
        broken.anchor = DocImageAnchor(xml: "<wp:anchor>no marks</wp:anchor>")
        var model = DocModel()
        model.blocks = [.paragraph(DocParagraph(runs: [DocRun(image: broken)]))]
        let w = try XCTUnwrap(WrittenDocx(model).xml("word/document.xml"))
        XCTAssertNil(w.first("wp:anchor"))
        XCTAssertNotNil(w.first("wp:inline"))
    }

    // MARK: Notes

    func testNotesAreFoundByIdInAnyOrder() throws {
        var f = F(body: """
            <w:p><w:r><w:t>a</w:t></w:r><w:r><w:footnoteReference w:id="3"/></w:r><w:r><w:footnoteReference w:id="1"/></w:r>\
            <w:r><w:footnoteReference w:id="9"/></w:r></w:p>
            """ + F.sectPr)
        f.footnotes = """
            <w:footnotes \(F.ns)><w:footnote w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:footnote>\
            <w:footnote w:id="1"><w:p><w:r><w:t>one</w:t></w:r></w:p></w:footnote>\
            <w:footnote w:id="3"><w:p><w:r><w:t>three</w:t></w:r></w:p></w:footnote>\
            <w:footnote w:id="3"><w:p><w:r><w:t>duplicate</w:t></w:r></w:p></w:footnote></w:footnotes>
            """
        let notes = try f.read().paragraphs[0].runs.compactMap { r -> String? in
            if case .note(let n) = r.content { return n.blocks.plainText.joined() } else { return nil }
        }
        XCTAssertEqual(notes, ["three", "one"], "the first note with an id wins; a missing id is skipped")
    }
}
