import XCTest
@testable import KtavCore

/// Word fields kept as complex fields (TOC, REF, DATE …), layout properties kept verbatim
/// (floating tables, rows that don't split, page borders, line numbers, vertical alignment,
/// rotated pictures), embedded objects, table style borders and pattern shading.
final class DocxFieldsAndLayoutTests: XCTestCase {

    typealias F = DocxFixture

    static func roundTrip(_ m: DocModel) throws -> DocModel { try DocxReader().read(DocxWriter().write(m)) }

    static func fields(_ p: DocParagraph) -> [DocComplexField?] { p.runs.map(\.complexField) }

    /// The paragraphs of a written body, as the names of their field characters and texts.
    static func fieldMarks(_ p: XNode) -> [String] {
        p.all("w:r").compactMap { r in
            if let c = r.child("w:fldChar") { return c["w:fldCharType"] }
            if let i = r.child("w:instrText") { return "instr:" + i.text }
            if let t = r.child("w:t") { return t.text }
            return nil
        }
    }

    // MARK: Fields

    static let tocBody = """
    <w:p><w:pPr><w:pStyle w:val="TOCHeading"/></w:pPr><w:r><w:t>Contents</w:t></w:r></w:p>\
    <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \\o "1-3" \\h \\z \\u </w:instrText></w:r>\
    <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:hyperlink w:anchor="_Toc100" w:history="1"><w:r><w:t>Intro</w:t></w:r>\
    <w:r><w:tab/></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGEREF _Toc100 \\h </w:instrText></w:r>\
    <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:hyperlink></w:p>\
    <w:p><w:hyperlink w:anchor="_Toc101" w:history="1"><w:r><w:t>Body</w:t></w:r><w:r><w:tab/></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r>\
    <w:r><w:instrText xml:space="preserve"> PAGEREF _Toc101 \\h </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
    <w:r><w:t>3</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:hyperlink></w:p>\
    <w:p><w:hyperlink w:anchor="_Toc102" w:history="1"><w:r><w:t>End</w:t></w:r><w:r><w:tab/></w:r>\
    <w:fldSimple w:instr=" PAGEREF _Toc102 \\h "><w:r><w:t>5</w:t></w:r></w:fldSimple></w:hyperlink></w:p>\
    <w:p><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>\
    <w:p><w:r><w:t>After</w:t></w:r></w:p>
    """

    func testTableOfContentsAcrossParagraphsKeepsItsField() throws {
        let m = try F(body: Self.tocBody + F.sectPr).read()
        XCTAssertEqual(m.blocks.plainText, ["Contents", "Intro\t1", "Body\t3", "End\t5", "", "After"])
        let toc = DocComplexField(id: 1, instruction: " TOC \\o \"1-3\" \\h \\z \\u ")
        for i in 1...3 {
            XCTAssertEqual(Set(Self.fields(m.paragraphs[i])), [toc], "entry \(i): its nested PAGEREF is plain result text")
        }
        XCTAssertEqual(m.paragraphs[1].runs.first?.anchor, "_Toc100", "the entries keep their links")
        XCTAssertEqual(m.paragraphs[3].runs.last?.anchor, "_Toc102")
        XCTAssertEqual(Self.fields(m.paragraphs[0]), [nil])
        XCTAssertEqual(Self.fields(m.paragraphs[5]), [nil])

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let ps = try XCTUnwrap(d.xml("word/document.xml")?.first("w:body")).children.filter { $0.name == "w:p" }
        XCTAssertEqual(Self.fieldMarks(ps[1]).prefix(4), ["begin", "instr: TOC \\o \"1-3\" \\h \\z \\u ", "separate", "Intro"])
        XCTAssertFalse(Self.fieldMarks(ps[1]).contains("end"), "the field goes on in the next paragraphs")
        XCTAssertEqual(Self.fieldMarks(ps[2]), ["Body", "3"])
        XCTAssertEqual(Self.fieldMarks(ps[3]), ["End", "5", "end"], "the field ends after its last run")
        XCTAssertEqual(ps[1].first("w:hyperlink")?["w:anchor"], "_Toc100")
        XCTAssertNil(ps[1].first("w:hyperlink")?.first("w:fldChar"), "field characters stay outside the hyperlink")

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.blocks.plainText, m.blocks.plainText)
        for i in 0..<6 { XCTAssertEqual(back.paragraphs[i].runs, m.paragraphs[i].runs, "paragraph \(i)") }
    }

    func testReferenceInsideSentenceAndSimpleDateField() throws {
        let body = """
        <w:p><w:r><w:t xml:space="preserve">See </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r>\
        <w:r><w:instrText xml:space="preserve"> REF _Ref1 \\h </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:rPr><w:b/></w:rPr><w:t xml:space="preserve">Table </w:t></w:r><w:r><w:rPr><w:b/><w:noProof/></w:rPr><w:t>1</w:t></w:r>\
        <w:r><w:fldChar w:fldCharType="end"/></w:r><w:r><w:t xml:space="preserve"> for details.</w:t></w:r></w:p>\
        <w:p><w:r><w:t xml:space="preserve">Printed </w:t></w:r><w:fldSimple w:instr=" DATE \\@ &quot;d MMMM yyyy&quot; ">\
        <w:r><w:rPr><w:i/></w:rPr><w:t>1 January 2024</w:t></w:r></w:fldSimple>\
        <w:fldSimple w:instr=" SEQ Table \\* ARABIC "><w:r><w:t>2</w:t></w:r></w:fldSimple></w:p>
        """
        let m = try F(body: body + F.sectPr).read()
        let ref = DocComplexField(id: 1, instruction: " REF _Ref1 \\h ")
        let p0 = m.paragraphs[0]
        XCTAssertEqual(p0.runs.map(\.text), ["See ", "Table 1", " for details."])
        XCTAssertEqual(Self.fields(p0), [nil, ref, nil])
        XCTAssertTrue(p0.runs[1].bold, "the result keeps its formatting")
        let p1 = m.paragraphs[1]
        XCTAssertEqual(p1.runs.map(\.text), ["Printed ", "1 January 2024", "2"])
        XCTAssertEqual(Self.fields(p1), [nil, DocComplexField(id: 2, instruction: " DATE \\@ \"d MMMM yyyy\" "),
                                         DocComplexField(id: 3, instruction: " SEQ Table \\* ARABIC ")])
        XCTAssertTrue(p1.runs[1].italic)

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let ps = try XCTUnwrap(d.xml("word/document.xml")).all("w:p")
        XCTAssertEqual(Self.fieldMarks(ps[0]), ["See ", "begin", "instr: REF _Ref1 \\h ", "separate", "Table 1", "end", " for details."])
        XCTAssertEqual(Self.fieldMarks(ps[1]), ["Printed ", "begin", "instr: DATE \\@ \"d MMMM yyyy\" ", "separate", "1 January 2024",
                                                "end", "begin", "instr: SEQ Table \\* ARABIC ", "separate", "2", "end"])
        let result = try XCTUnwrap(ps[0].all("w:r").first { $0.child("w:t")?.text == "Table 1" })
        XCTAssertNotNil(result.first("w:b"))

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.paragraphs[0].runs, p0.runs)
        XCTAssertEqual(back.paragraphs[1].runs, p1.runs)
    }

    func testFieldsWithoutAWholeInstructionAndFormFields() throws {
        let body = """
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> IF </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> MERGEFIELD Gender </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>«Gender»</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:instrText xml:space="preserve"> = "F" "Ms" "Mr" </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:t>Mr</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:t xml:space="preserve"> </w:t></w:r><w:fldSimple w:instr=" MERGEFIELD Name "><w:r><w:t>«Name»</w:t></w:r></w:fldSimple></w:p>\
        <w:p><w:r><w:fldChar w:fldCharType="begin"><w:ffData><w:checkBox><w:default w:val="1"/></w:checkBox></w:ffData></w:fldChar></w:r>\
        <w:r><w:instrText xml:space="preserve"> FORMCHECKBOX </w:instrText></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:fldChar w:fldCharType="begin"><w:ffData><w:name w:val="Text1"/><w:textInput/></w:ffData></w:fldChar></w:r>\
        <w:r><w:instrText xml:space="preserve"> FORMTEXT </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:t>Dana</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>
        """
        let m = try F(body: body + F.sectPr).read()
        XCTAssertEqual(m.paragraphs[0].plainText, "Mr «Name»")
        XCTAssertEqual(Self.fields(m.paragraphs[0]), [nil, DocComplexField(id: 1, instruction: " MERGEFIELD Name ")],
                       "an IF whose instruction holds a field keeps only its result")
        XCTAssertEqual(m.paragraphs[1].plainText, "☒Dana")
        XCTAssertEqual(Self.fields(m.paragraphs[1]), [nil, DocComplexField(id: 2, instruction: " FORMTEXT ")])
        DocxFidelityTests.assertWellFormed(WrittenDocx(m))
    }

    func testInterruptedAndUnfinishedFieldsAreClosed() throws {
        let toc = DocComplexField(id: 7, instruction: " TOC \\o ")
        let other = DocComplexField(id: 8, instruction: " REF x ")
        func run(_ text: String, _ field: DocComplexField?) -> DocRun {
            var r = DocRun(text)
            r.complexField = field
            return r
        }
        var cell = DocTableCell(row: 0, column: 0)
        cell.paragraphs = [DocParagraph(runs: [run("in cell", toc)]), DocParagraph(runs: [run("cell 2", toc)])]
        var m = DocModel()
        m.blocks = [
            .paragraph(DocParagraph(runs: [run("a", toc), run("plain", nil), run("b", toc), run("c", other)])),
            .paragraph(DocParagraph(runs: [run("d", other)])),
            .paragraph(DocParagraph()),
            .paragraph(DocParagraph(runs: [run("e", other), run("f", toc)])),
            .paragraph(DocParagraph(runs: [run("not continued", nil), run("g", toc)])),
            .table(DocTable(numberOfColumns: 1, cells: [cell])),
            .paragraph(DocParagraph(runs: [run("h", toc)])),
            .paragraph(DocParagraph(runs: [run("blank", DocComplexField(id: 9, instruction: "  "))])),
        ]
        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let body = try XCTUnwrap(d.xml("word/document.xml")?.first("w:body"))
        let ps = body.children.filter { $0.name == "w:p" }
        XCTAssertEqual(Self.fieldMarks(ps[0]), ["begin", "instr: TOC \\o ", "separate", "a", "end", "plain",
                                                "begin", "instr: TOC \\o ", "separate", "b", "end",
                                                "begin", "instr: REF x ", "separate", "c"])
        XCTAssertEqual(Self.fieldMarks(ps[1]), ["d"])
        XCTAssertEqual(Self.fieldMarks(ps[2]), [], "an empty paragraph inside a field")
        XCTAssertEqual(Self.fieldMarks(ps[3]), ["e", "end", "begin", "instr: TOC \\o ", "separate", "f", "end"],
                       "closed: the next paragraph does not continue it")
        XCTAssertEqual(Self.fieldMarks(ps[4]).last, "end", "closed before the table")
        let cellMarks = try XCTUnwrap(body.first("w:tc")).all("w:p").map(Self.fieldMarks)
        XCTAssertEqual(cellMarks, [["begin", "instr: TOC \\o ", "separate", "in cell"], ["cell 2", "end"]])
        XCTAssertEqual(Self.fieldMarks(ps[5]), ["begin", "instr: TOC \\o ", "separate", "h", "end"])
        XCTAssertEqual(Self.fieldMarks(ps[6]), ["blank"], "no field without an instruction")

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.paragraphs[1].runs.first?.complexField?.instruction, " REF x ")
        XCTAssertEqual(back.paragraphs[0].plainText, "aplainbc")
    }

    func testFieldInHeaderAndFootnoteRoundTrip() throws {
        var m = DocModel()
        var date = DocRun("5 May 2025")
        date.complexField = DocComplexField(id: 1, instruction: " DATE ")
        m.headers.primary = [.paragraph(DocParagraph(runs: [date]))]
        var noteRun = DocRun("Fig. 1")
        noteRun.complexField = DocComplexField(id: 2, instruction: " SEQ Figure ")
        let note = DocNote(kind: .footnote, blocks: [.paragraph(DocParagraph(runs: [noteRun]))])
        m.blocks = [.paragraph(DocParagraph(runs: [DocRun("text"), DocRun(note: note)]))]
        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.headers.primary?.first.flatMap { if case .paragraph(let p) = $0 { return p.runs.first?.complexField?.instruction }; return nil }, " DATE ")
        guard case .note(let n)? = back.paragraphs[0].runs.last?.content,
              case .paragraph(let np)? = n.blocks.first else { return XCTFail("footnote") }
        XCTAssertEqual(np.runs.last?.complexField?.instruction, " SEQ Figure ")
        XCTAssertEqual(np.runs.last?.text, "Fig. 1")
    }

    // MARK: Layout properties kept verbatim

    func testFloatingTablePositionAndRowsThatDoNotSplit() throws {
        func cell(_ text: String) -> String { DocxReaderStructureTests.cell(text) }
        let body = """
        <w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblpPr w:leftFromText="180" w:rightFromText="180" \
        w:vertAnchor="text" w:horzAnchor="margin" w:tblpXSpec="right" w:tblpY="120"/><w:tblOverlap w:val="never"/>\
        <w:tblW w:w="0" w:type="auto"/></w:tblPr><w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="2000"/></w:tblGrid>\
        <w:tr><w:trPr><w:cantSplit/></w:trPr>\(cell("a"))\(cell("b"))</w:tr>\
        <w:tr><w:trPr><w:cantSplit w:val="0"/></w:trPr>\(cell("c"))\(cell("d"))</w:tr>\
        <w:tr><w:trPr><w:cantSplit w:val="true"/><w:trHeight w:val="400"/></w:trPr>\(cell("e"))\(cell("f"))</w:tr></w:tbl><w:p/>
        """
        let m = try F(body: body + F.sectPr).read()
        let t = try XCTUnwrap(m.tables.first)
        XCTAssertEqual(t.positionXML, """
            <w:tblpPr w:horzAnchor="margin" w:leftFromText="180" w:rightFromText="180" w:tblpXSpec="right" \
            w:tblpY="120" w:vertAnchor="text"/>
            """)
        XCTAssertEqual(t.cantSplitRows, [0, 2])

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let tbl = try XCTUnwrap(d.xml("word/document.xml")?.first("w:tbl"))
        let tblPr = try XCTUnwrap(tbl.child("w:tblPr"))
        XCTAssertEqual(tblPr.childNames.prefix(2), ["w:tblStyle", "w:tblpPr"])
        XCTAssertEqual(tblPr.child("w:tblpPr")?["w:tblpXSpec"], "right")
        let rows = tbl.children.filter { $0.name == "w:tr" }
        XCTAssertEqual(rows.map { $0.child("w:trPr")?.child("w:cantSplit") != nil }, [true, false, true])
        XCTAssertEqual(rows[2].child("w:trPr")?.childNames, ["w:cantSplit", "w:trHeight"])

        let back = try XCTUnwrap(try Self.roundTrip(m).tables.first)
        XCTAssertEqual(back.positionXML, t.positionXML)
        XCTAssertEqual(back.cantSplitRows, t.cantSplitRows)
    }

    func testSectionPageBordersLineNumbersAndVerticalAlignment() throws {
        let borders = """
        <w:pgBorders w:offsetFrom="page"><w:top w:val="double" w:sz="4" w:space="24" w:color="2F5496" w:themeColor="accent1" w:themeShade="BF"/>\
        <w:left w:val="double" w:sz="4" w:space="24" w:color="2F5496"/><w:bottom w:val="double" w:sz="4" w:space="24" w:color="2F5496"/>\
        <w:right w:val="double" w:sz="4" w:space="24" w:color="2F5496"/></w:pgBorders>
        """
        let body = """
        <w:p><w:pPr><w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" \
        w:left="1440" w:header="708" w:footer="708" w:gutter="0"/>\(borders)<w:cols w:space="708"/><w:vAlign w:val="center"/>\
        <w:titlePg/></w:sectPr></w:pPr><w:r><w:t>Certificate</w:t></w:r></w:p>\
        <w:p><w:r><w:t>Numbered lines</w:t></w:r></w:p>\
        <w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" \
        w:header="708" w:footer="708" w:gutter="0"/><w:pgBorders><w:top w:val="apples" w:sz="20" r:id="rId99"/></w:pgBorders>\
        <w:lnNumType w:countBy="5" w:restart="continuous" w:distance="360"/><w:pgNumType w:start="3"/><w:cols w:space="708"/>\
        <w:vAlign w:val="bottom"/><w:docGrid w:linePitch="360"/></w:sectPr>
        """
        let m = try F(body: body).read()
        let first = try XCTUnwrap(m.paragraphs[0].section)
        XCTAssertEqual(first.extraXML, """
            <w:pgBorders w:offsetFrom="page"><w:top w:color="2F5496" w:space="24" w:sz="4" w:themeColor="accent1" \
            w:themeShade="BF" w:val="double"/><w:left w:color="2F5496" w:space="24" w:sz="4" w:val="double"/>\
            <w:bottom w:color="2F5496" w:space="24" w:sz="4" w:val="double"/><w:right w:color="2F5496" w:space="24" \
            w:sz="4" w:val="double"/></w:pgBorders><w:vAlign w:val="center"/>
            """)
        XCTAssertEqual(m.sectionExtraXML, """
            <w:pgBorders><w:top w:sz="20" w:val="apples"/></w:pgBorders>\
            <w:lnNumType w:countBy="5" w:distance="360" w:restart="continuous"/><w:vAlign w:val="bottom"/>
            """, "relationship ids are dropped")

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let sects = try XCTUnwrap(d.xml("word/document.xml")).all("w:sectPr")
        XCTAssertEqual(sects.count, 2)
        XCTAssertEqual(sects[0].childNames.filter { ["w:pgMar", "w:pgBorders", "w:vAlign", "w:titlePg"].contains($0) },
                       ["w:pgMar", "w:pgBorders", "w:vAlign", "w:titlePg"])
        XCTAssertEqual(sects[0].first("w:pgBorders")?.childNames, ["w:top", "w:left", "w:bottom", "w:right"])
        XCTAssertEqual(sects[1].childNames.filter { ["w:pgBorders", "w:lnNumType", "w:pgNumType", "w:vAlign"].contains($0) },
                       ["w:pgBorders", "w:lnNumType", "w:pgNumType", "w:vAlign"])
        XCTAssertEqual(sects[1].first("w:lnNumType")?["w:countBy"], "5")

        let back = try Self.roundTrip(m)
        XCTAssertEqual(back.paragraphs[0].section?.extraXML, first.extraXML)
        XCTAssertEqual(back.sectionExtraXML, m.sectionExtraXML)
    }

    func testPictureRotationAndMirroring() throws {
        let rotated = DocxReaderStructureTests.inline("rId40")
            .replacingOccurrences(of: "<pic:spPr><a:xfrm>", with: "<pic:spPr><a:xfrm rot=\"-5400000\" flipH=\"1\">")
        let mirrored = DocxReaderStructureTests.inline("rId40")
            .replacingOccurrences(of: "<pic:spPr><a:xfrm>", with: "<pic:spPr><a:xfrm rot=\"1800000\" flipV=\"true\">")
        var f = F(body: "<w:p><w:r>\(rotated)</w:r><w:r>\(mirrored)</w:r><w:r>\(DocxReaderStructureTests.inline("rId40"))</w:r></w:p>" + F.sectPr)
        f.rels = [("rId40", "image", "media/image1.png", false)]
        f.media = ["word/media/image1.png": F.png]
        let m = try f.read()
        let images = m.paragraphs[0].runs.compactMap { r -> DocImage? in if case .image(let i) = r.content { return i }; return nil }
        XCTAssertEqual(images.map(\.rotation), [270, 30, 0])
        XCTAssertEqual(images.map(\.flipHorizontal), [true, false, false])
        XCTAssertEqual(images.map(\.flipVertical), [false, true, false])

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let xfrms = try XCTUnwrap(d.xml("word/document.xml")).all("a:xfrm")
        XCTAssertEqual(xfrms.map { $0.attributes }, [["rot": "16200000", "flipH": "1"], ["rot": "1800000", "flipV": "1"], [:]])

        let back = try Self.roundTrip(m)
        let again = back.paragraphs[0].runs.compactMap { r -> DocImage? in if case .image(let i) = r.content { return i }; return nil }
        XCTAssertEqual(again.map(\.rotation), [270, 30, 0])
        XCTAssertEqual(again.map(\.flipHorizontal), [true, false, false])
        XCTAssertEqual(again.map(\.flipVertical), [false, true, false])
    }

    // MARK: Embedded objects

    func testEmbeddedObjectsAreReportedButPicturesAreNot() throws {
        let object = """
        <w:p><w:r><w:object w:dxaOrig="4320" w:dyaOrig="2160"><v:shape id="_x0000_i1025" type="#_x0000_t75" \
        style="width:216pt;height:108pt" o:ole=""><v:imagedata r:id="rId40" o:title=""/></v:shape>\
        <o:OLEObject Type="Embed" ProgID="Excel.Sheet.12" ShapeID="_x0000_i1025" DrawAspect="Content" ObjectID="_1700000000" \
        r:id="rId41"/></w:object></w:r></w:p>
        """
        var f = F(body: object + F.sectPr)
        f.rels = [("rId40", "image", "media/image1.png", false)]
        f.media = ["word/media/image1.png": F.png]
        let info = try XCTUnwrap(DocxInspector.inspect(f.build()))
        XCTAssertEqual(info.features, [.embeddedObjects])
        let m = try f.read()
        XCTAssertTrue(m.paragraphs[0].runs.contains { if case .image = $0.content { return true }; return false },
                      "the object's picture is kept")

        var plain = F(body: "<w:p><w:r>\(DocxReaderStructureTests.inline("rId40"))</w:r></w:p>" + F.sectPr)
        plain.rels = f.rels
        plain.media = f.media
        XCTAssertEqual(try XCTUnwrap(DocxInspector.inspect(plain.build())).features, [])
    }

    // MARK: Table style borders, pattern shading, internal links

    func testTableStyleConditionalBorders() throws {
        var f = F(body: """
            <w:tbl><w:tblPr><w:tblStyle w:val="LightShading"/><w:tblW w:w="0" w:type="auto"/>\
            <w:tblLook w:val="0060" w:firstRow="1" w:lastRow="1" w:firstColumn="0" w:lastColumn="0" w:noHBand="1" w:noVBand="1"/></w:tblPr>\
            <w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="2000"/></w:tblGrid>\
            <w:tr>\(DocxReaderStructureTests.cell("h1"))\(DocxReaderStructureTests.cell("h2"))</w:tr>\
            <w:tr>\(DocxReaderStructureTests.cell("a"))\(DocxReaderStructureTests.cell("b"))</w:tr>\
            <w:tr>\(DocxReaderStructureTests.cell("t1"))\(DocxReaderStructureTests.cell("t2", tcPr: "<w:tcBorders><w:top w:val=\"dotted\" w:sz=\"4\"/></w:tcBorders>"))</w:tr>\
            </w:tbl><w:p/>
            """ + F.sectPr)
        let style = """
        <w:style w:type="table" w:styleId="LightShading"><w:name w:val="Light Shading"/><w:basedOn w:val="TableNormal"/>\
        <w:tblPr><w:tblBorders><w:top w:val="single" w:sz="8" w:space="0" w:color="000000"/>\
        <w:bottom w:val="single" w:sz="8" w:space="0" w:color="000000"/></w:tblBorders></w:tblPr>\
        <w:tblStylePr w:type="firstRow"><w:rPr><w:b/></w:rPr><w:tblPr/><w:tcPr><w:tcBorders>\
        <w:top w:val="single" w:sz="8" w:space="0" w:color="000000"/><w:left w:val="nil"/>\
        <w:bottom w:val="single" w:sz="8" w:space="0" w:color="000000"/><w:right w:val="nil"/><w:insideH w:val="nil"/>\
        <w:insideV w:val="nil"/></w:tcBorders></w:tcPr></w:tblStylePr>\
        <w:tblStylePr w:type="lastRow"><w:tblPr/><w:tcPr><w:tcBorders><w:top w:val="double" w:sz="4" w:space="0" w:color="000000"/>\
        <w:left w:val="nil"/><w:right w:val="nil"/><w:insideV w:val="single" w:sz="4" w:color="FF0000"/></w:tcBorders></w:tcPr></w:tblStylePr></w:style>
        """
        f.styles = F.wordStyles.replacingOccurrences(of: "</w:styles>", with: style + "</w:styles>")
        let m = try f.read()
        let t = try XCTUnwrap(m.tables.first)
        func cell(_ r: Int, _ c: Int) -> DocTableCell? { t.cells.first { $0.row == r && $0.column == c } }
        let single = DocBorder(style: "single", width: 1, colorHex: "000000")
        XCTAssertEqual(cell(0, 0)?.borders?.bottom, single, "the header row's line")
        XCTAssertEqual(cell(0, 1)?.borders?.top, single)
        XCTAssertNil(cell(0, 1)?.borders?.start, "no inside vertical line in the header row")
        XCTAssertEqual(cell(2, 0)?.borders?.top, DocBorder(style: "double", width: 0.5, colorHex: "000000"), "the total row's line")
        XCTAssertEqual(cell(2, 0)?.borders?.end?.colorHex, "FF0000", "inside vertical edge of the total row")
        XCTAssertEqual(cell(2, 1)?.borders?.top?.style, "dotted", "the cell's own border wins")
        XCTAssertNil(cell(2, 1)?.borders?.end)
        XCTAssertTrue(t.bordered)

        let d = WrittenDocx(m)
        DocxFidelityTests.assertWellFormed(d)
        let back = try XCTUnwrap(try Self.roundTrip(m).tables.first)
        XCTAssertEqual(back.cells.map(\.borders), t.cells.map(\.borders))
    }

    func testPatternShadingBecomesItsBlendedColour() throws {
        let body = """
        <w:p><w:pPr><w:shd w:val="pct10" w:color="auto" w:fill="FFFFFF"/></w:pPr><w:r><w:t>light</w:t></w:r></w:p>\
        <w:p><w:pPr><w:shd w:val="horzStripe" w:color="FF0000" w:fill="FFFFFF"/></w:pPr><w:r><w:t>stripes</w:t></w:r></w:p>\
        <w:tbl><w:tblPr><w:tblW w:w="0" w:type="auto"/></w:tblPr><w:tblGrid><w:gridCol w:w="2000"/></w:tblGrid>\
        <w:tr>\(DocxReaderStructureTests.cell("gray", tcPr: "<w:shd w:val=\"pct25\" w:color=\"auto\" w:fill=\"auto\"/>"))</w:tr></w:tbl>\
        <w:p><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="auto"/></w:pPr><w:r><w:t>none</w:t></w:r></w:p>
        """
        let m = try F(body: body + F.sectPr).read()
        XCTAssertEqual(m.paragraphs[0].shadingHex, "E6E6E6")
        XCTAssertEqual(m.paragraphs[1].shadingHex, "FF8080")
        XCTAssertEqual(m.tables.first?.cells.first?.backgroundHex, "BFBFBF", "Gray-25%")
        XCTAssertNil(m.paragraphs[2].shadingHex)
    }

    func testInternalLinksKeepTheirOwnFormatting() throws {
        var m = DocModel()
        var inside = DocRun("Chapter 1")
        inside.anchor = "_Toc1"
        var hashLink = DocRun("Part 2")
        hashLink.link = "#part2"
        var external = DocRun("site")
        external.link = "https://example.com"
        m.blocks = [.paragraph(DocParagraph(runs: [inside, DocRun(" "), hashLink, DocRun(" "), external]))]
        let doc = try XCTUnwrap(WrittenDocx(m).xml("word/document.xml"))
        let links = doc.all("w:hyperlink")
        XCTAssertEqual(links.count, 3)
        XCTAssertNil(links[0].first("w:rStyle"), "no Hyperlink style on internal links")
        XCTAssertNil(links[1].first("w:rStyle"))
        XCTAssertEqual(links[2].first("w:rStyle")?["w:val"], "Hyperlink")

        let back = try Self.roundTrip(m)
        let runs = back.paragraphs[0].runs
        XCTAssertNil(runs[0].colorHex)
        XCTAssertFalse(runs[0].underline)
        XCTAssertEqual(runs[0].anchor, "_Toc1")
    }
}
