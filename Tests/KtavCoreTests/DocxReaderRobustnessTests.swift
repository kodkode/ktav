import XCTest
@testable import KtavCore

/// Garbage input, deep nesting, strict namespaces, round trips through DocxWriter, speed, and the
/// inspector's feature report.
final class DocxReaderRobustnessTests: XCTestCase {

    typealias F = DocxFixture

    // MARK: Errors and garbage

    func testGarbageInputThrows() {
        XCTAssertThrowsError(try DocxReader().read(Data())) { XCTAssertEqual($0 as? DocxReadError, .notAZip) }
        XCTAssertThrowsError(try DocxReader().read(Data("definitely not a zip file".utf8))) {
            XCTAssertEqual($0 as? DocxReadError, .notAZip)
        }
        var zip = ZipWriter(compress: false)
        zip.add("hello.txt", string: "hi")
        XCTAssertThrowsError(try DocxReader().read(zip.finalize())) { XCTAssertEqual($0 as? DocxReadError, .missingDocumentPart) }

        var bad = ZipWriter(compress: false)
        bad.add("word/document.xml", string: "<w:document xmlns:w=\"x\"><w:body><w:p></w:body>")
        XCTAssertThrowsError(try DocxReader().read(bad.finalize())) {
            XCTAssertEqual($0 as? DocxReadError, .malformedXML(part: "word/document.xml"))
        }
    }

    func testDamagedSecondaryPartsAreIgnored() throws {
        var f = F(body: F.paragraph("still here") + "<w:sectPr><w:headerReference w:type=\"default\" r:id=\"rId9\"/></w:sectPr>")
        f.styles = "<w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:style>"
        f.numbering = "not xml at all <<<"
        f.theme = "<a:theme"
        f.parts = ["word/header1.xml": "<w:hdr><w:p>"]
        f.rels = [("rId9", "header", "header1.xml", false)]
        let m = try f.read()
        XCTAssertEqual(m.blocks.plainText, ["still here"])
        XCTAssertNil(m.headers.primary)
    }

    func testRandomDamageNeverCrashes() {
        var f = F(body: """
            <w:p><w:pPr><w:bidi/><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>\
            <w:r><w:rPr><w:b/><w:rtl/></w:rPr><w:t>שלום</w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r>\
            <w:r><w:instrText>PAGE</w:instrText></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>\
            <w:tbl><w:tblGrid><w:gridCol w:w="100"/><w:gridCol w:w="100"/></w:tblGrid><w:tr><w:tc><w:tcPr><w:gridSpan w:val="2"/>\
            <w:vMerge w:val="restart"/></w:tcPr><w:p/></w:tc></w:tr><w:tr><w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p/></w:tc>\
            <w:tc><w:p/></w:tc></w:tr></w:tbl>\(F.sectPr)
            """)
        f.numbering = F.numberingXML
        let original = [UInt8](f.build())
        var rng = SplitMix64(seed: 0x6B746176)
        for round in 0..<300 {
            var bytes = original
            let flips = 1 + Int(rng.next() % 8)
            for _ in 0..<flips {
                let i = Int(rng.next() % UInt64(bytes.count))
                bytes[i] = UInt8(truncatingIfNeeded: rng.next())
            }
            if round % 10 == 0 { bytes = Array(bytes.prefix(Int(rng.next() % UInt64(bytes.count)))) }
            _ = try? DocxReader().read(Data(bytes))
            _ = DocxInspector.inspect(Data(bytes))
        }
    }

    /// Well-formed XML with WordprocessingML elements nested at random and hostile attribute
    /// values: exercises the reader's logic rather than the XML parser.
    func testRandomlyStructuredDocumentsNeverCrash() {
        let elements = ["w:p", "w:r", "w:t", "w:tbl", "w:tr", "w:tc", "w:tcPr", "w:gridSpan", "w:vMerge", "w:hMerge",
                        "w:trPr", "w:gridBefore", "w:tblHeader", "w:sdt", "w:sdtContent", "w:hyperlink", "w:fldChar",
                        "w:instrText", "w:fldSimple", "w:pPr", "w:rPr", "w:numPr", "w:numId", "w:ilvl", "w:pStyle",
                        "w:rStyle", "w:sectPr", "w:type", "w:footnoteReference", "w:drawing", "wp:inline", "wp:anchor",
                        "wp:extent", "a:graphic", "a:graphicData", "pic:pic", "a:blip", "wps:txbx", "w:txbxContent",
                        "w:br", "w:tab", "w:sym", "m:oMath", "m:f", "m:num", "m:d", "m:t", "w:ins", "w:del",
                        "mc:AlternateContent", "mc:Choice", "mc:Fallback", "w:pict", "v:shape", "v:imagedata", "w:tabs",
                        "w:ind", "w:spacing", "w:jc", "w:bidi", "w:rtl", "w:tblGrid", "w:gridCol", "w:customXml", "w:smartTag"]
        let attributes = ["w:val", "w:fldCharType", "w:instr", "r:id", "r:embed", "w:id", "w:type", "w:char", "w:font",
                          "w:pos", "w:left", "w:hanging", "w:line", "w:lineRule", "w:w", "cx", "cy", "Requires", "w:anchor", "style"]
        let values = ["", "0", "1", "-1", "2147483648", "99999999999999999999", "restart", "continue", "begin", "separate",
                      "end", "page", "PAGE", " HYPERLINK \"x\" \\l \"y\" ", "NUMPAGES", "rId1", "rId40", "w14", "wps", "F0B7",
                      "Symbol", "auto", "exact", "atLeast", "nan", "width:-5pt;height:1e309pt", "1.5in", "\u{05D0}"]
        var rng = SplitMix64(seed: 42)
        func pick<T>(_ a: [T]) -> T { a[Int(rng.next() % UInt64(a.count))] }
        func element(_ depth: Int) -> String {
            let name = pick(elements)
            var x = "<\(name)"
            for _ in 0..<Int(rng.next() % 3) {
                x += " \(pick(attributes))=\"\(pick(values).replacingOccurrences(of: "\"", with: "&quot;"))\""
            }
            let childCount = depth > 9 ? 0 : Int(rng.next() % 4)
            if childCount == 0 && rng.next() % 2 == 0 { return x + "/>" }
            x += ">"
            if rng.next() % 3 == 0 { x += pick(["text", "שלום", " ", "a&amp;b", "\u{F0FC}"]) }
            for _ in 0..<childCount { x += element(depth + 1) }
            return x + "</\(name)>"
        }
        for _ in 0..<400 {
            var body = ""
            for _ in 0..<(1 + Int(rng.next() % 6)) { body += element(0) }
            var f = F(body: body)
            f.numbering = F.numberingXML
            f.media = ["word/media/image1.png": F.png]
            f.rels = [("rId40", "image", "media/image1.png", false), ("rId1", "hyperlink", "https://x", true)]
            f.footnotes = "<w:footnotes \(F.ns)><w:footnote w:id=\"1\"><w:p><w:r><w:footnoteReference w:id=\"1\"/></w:r></w:p></w:footnote></w:footnotes>"
            _ = try? f.read()
        }
    }

    func testHostileValuesAreClamped() throws {
        let body = """
        <w:p><w:pPr><w:spacing w:before="99999999999999999999" w:line="-5" w:lineRule="auto"/><w:ind w:left="NaN" w:hanging="1e400"/>\
        <w:numPr><w:ilvl w:val="4000000000"/><w:numId w:val="-3"/></w:numPr></w:pPr><w:r><w:rPr><w:sz w:val="99999999"/>\
        <w:color w:val="GGGGGG"/></w:rPr><w:t>x</w:t></w:r><w:r><w:sym w:char="ZZZZ"/><w:sym w:font="Symbol" w:char="FFFFFFFFFF"/></w:r></w:p>\
        <w:tbl><w:tblGrid><w:gridCol w:w="-100"/></w:tblGrid><w:tr><w:trPr><w:gridBefore w:val="99999999"/></w:trPr>\
        <w:tc><w:tcPr><w:gridSpan w:val="2147483647"/></w:tcPr><w:p/></w:tc></w:tr></w:tbl>\
        <w:sectPr><w:pgSz w:w="-1" w:h="99999999"/><w:pgMar w:top="abc"/></w:sectPr>
        """
        let m = try F(body: body).read()
        let p = try XCTUnwrap(m.paragraphs.first)
        XCTAssertEqual(p.plainText, "x")
        XCTAssertLessThanOrEqual(p.runs[0].fontSize ?? 0, 1638)
        XCTAssertNil(p.runs[0].colorHex)
        XCTAssertNil(p.list)
        XCTAssertGreaterThan(p.lineHeightMultiple, 0)
        let t = try XCTUnwrap(m.tables.first)
        XCTAssertLessThanOrEqual(t.numberOfColumns, 200)
        XCTAssertLessThanOrEqual(m.page.height, 4000)
    }

    func testDeepNestingIsBounded() throws {
        // Nested content controls and tables far deeper than real documents.
        let depth = 120
        let sdt = String(repeating: "<w:sdt><w:sdtContent>", count: depth) + F.paragraph("deep")
            + String(repeating: "</w:sdtContent></w:sdt>", count: depth)
        let m = try F(body: sdt + F.paragraph("after")).read()
        XCTAssertEqual(m.blocks.plainText.last, "after")

        var tables = F.paragraph("innermost")
        for _ in 0..<60 { tables = "<w:tbl><w:tr><w:tc>\(tables)</w:tc></w:tr></w:tbl>" }
        let m2 = try F(body: tables + F.paragraph("tail")).read()
        XCTAssertEqual(m2.blocks.plainText.last, "tail")

        let inline = "<w:p>" + String(repeating: "<w:smartTag>", count: 140) + "<w:r><w:t>t</w:t></w:r>"
            + String(repeating: "</w:smartTag>", count: 140) + "</w:p>"
        XCTAssertNoThrow(try F(body: inline).read())

        // Beyond libxml2's own limit the part is rejected as malformed, without crashing.
        let insane = "<w:p>" + String(repeating: "<w:smartTag>", count: 5000) + String(repeating: "</w:smartTag>", count: 5000) + "</w:p>"
        _ = try? F(body: insane).read()
    }

    // MARK: Strict Open XML

    func testStrictNamespacesAndUniversalMeasures() throws {
        let strictW = "http://purl.oclc.org/ooxml/wordprocessingml/main"
        let strictR = "http://purl.oclc.org/ooxml/officeDocument/relationships"
        var zip = ZipWriter(compress: false)
        zip.add("_rels/.rels", string: """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="R1" Type="\(strictR)/officeDocument" Target="/word/main.xml"/></Relationships>
            """)
        zip.add("word/main.xml", string: """
            <x:document xmlns:x="\(strictW)" xmlns:rel="\(strictR)"><x:body><x:p><x:pPr><x:bidi x:val="true"/><x:jc x:val="end"/>\
            <x:spacing x:after="12pt"/><x:ind x:start="0.5in"/></x:pPr><x:hyperlink rel:id="L1"><x:r><x:rPr><x:b x:val="true"/>\
            <x:i x:val="false"/></x:rPr><x:t>strict</x:t></x:r></x:hyperlink></x:p>\
            <x:sectPr><x:pgSz x:w="8.5in" x:h="11in"/></x:sectPr></x:body></x:document>
            """)
        zip.add("word/_rels/main.xml.rels", string: """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="L1" Type="\(strictR)/hyperlink" Target="https://strict.example" TargetMode="External"/></Relationships>
            """)
        let m = try DocxReader().read(zip.finalize())
        let p = try XCTUnwrap(m.paragraphs.first)
        XCTAssertTrue(p.isRTL)
        XCTAssertEqual(p.alignment, .end)
        XCTAssertEqual(p.spaceAfter, 12)
        XCTAssertEqual(p.startIndent, 36)
        XCTAssertEqual(p.runs.first?.text, "strict")
        XCTAssertEqual(p.runs.first?.bold, true)
        XCTAssertEqual(p.runs.first?.italic, false)
        XCTAssertEqual(p.runs.first?.link, "https://strict.example")
        XCTAssertEqual(m.page.paper, .letter)
    }

    func testDefaultNamespaceAndUnqualifiedAttributes() throws {
        var zip = ZipWriter(compress: false)
        zip.add("word/document.xml", string: """
            <?xml version="1.0" encoding="UTF-8"?>
            <document xmlns="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><body>\
            <p><pPr><jc val="center"/></pPr><r><rPr><b/><sz val="30"/></rPr><t>plain XML</t></r></p></body></document>
            """)
        let m = try DocxReader().read(zip.finalize())
        let p = try XCTUnwrap(m.paragraphs.first)
        XCTAssertEqual(p.alignment, .center)
        XCTAssertEqual(p.runs.first?.text, "plain XML")
        XCTAssertEqual(p.runs.first?.bold, true)
        XCTAssertEqual(p.runs.first?.fontSize, 15)
    }

    func testLatinDeclaredEncodingIsConverted() throws {
        var zip = ZipWriter(compress: false)
        let xml = "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>caf\u{E9}</w:t></w:r></w:p></w:body></w:document>"
        zip.add("word/document.xml", data: xml.data(using: .isoLatin1)!)
        XCTAssertEqual(try DocxReader().read(zip.finalize()).paragraphs.first?.plainText, "café")
    }

    // MARK: Round trip through DocxWriter

    func testRoundTripThroughDocxWriter() throws {
        let model = DocxWriterTests.sampleModel()
        let read = try DocxReader().read(DocxWriter().write(model))

        XCTAssertEqual(read.title, model.title)
        XCTAssertEqual(read.page, model.page)
        XCTAssertTrue(read.rtlSection)
        XCTAssertEqual(read.headerFooter, model.headerFooter)
        XCTAssertEqual(read.defaultFontFamily, model.defaultFontFamily)
        XCTAssertEqual(read.defaultFontSize, model.defaultFontSize)
        XCTAssertEqual(read.blocks.count, model.blocks.count)

        let originalParagraphs = model.paragraphs
        let paragraphs = read.paragraphs
        XCTAssertEqual(paragraphs.map(\.plainText), originalParagraphs.map(\.plainText))
        XCTAssertEqual(paragraphs.map(\.isRTL), originalParagraphs.map(\.isRTL))

        let title = paragraphs[0]
        XCTAssertEqual(title.styleId, "Heading1")
        XCTAssertEqual(title.runs.first?.bold, true)
        XCTAssertEqual(title.runs.first?.fontSize, 18)
        XCTAssertEqual(title.runs.first?.colorHex, "1F3864")

        let mixed = paragraphs[1]
        XCTAssertEqual(mixed.alignment, .justify)
        XCTAssertEqual(mixed.spaceAfter, 6)
        XCTAssertEqual(mixed.lineHeightMultiple, 1.15, accuracy: 0.001)
        XCTAssertEqual(mixed.runs.compactMap(\.fontFamily).first, "Arial")

        let formatted = paragraphs[2].runs
        XCTAssertEqual(formatted.first { $0.text == "מודגש" }?.bold, true)
        XCTAssertEqual(formatted.first { $0.text == " אדום" }?.colorHex, "C00000")
        XCTAssertEqual(formatted.first { $0.text == " מודגש בצהוב" }?.highlightHex, "FFFF00")
        XCTAssertEqual(formatted.first { $0.text == " קישור" }?.link, "https://example.com/?a=1&b=2")

        XCTAssertEqual(paragraphs[3].alignment, .natural, ".start is written as w:jc=left, the start edge")
        XCTAssertEqual(paragraphs[4].startIndent, 36)
        XCTAssertEqual(paragraphs[4].firstLineIndent, -36)
        XCTAssertEqual(paragraphs[4].tabStops, originalParagraphs[4].tabStops)

        guard case .image(let img)? = paragraphs[5].runs.first?.content,
              case .image(let original)? = originalParagraphs[5].runs.first?.content else { return XCTFail("image") }
        XCTAssertEqual(img.data, original.data)
        XCTAssertEqual(img.fileExtension, "png")
        XCTAssertEqual(img.widthPoints, 40)
        XCTAssertEqual(img.heightPoints, 40)

        let table = try XCTUnwrap(read.tables.first)
        let originalTable = try XCTUnwrap(model.tables.first)
        XCTAssertEqual(table.numberOfColumns, 3)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertTrue(table.isRTL)
        XCTAssertTrue(table.bordered)
        XCTAssertEqual(table.cells.map { $0.paragraphs.map(\.plainText) }, originalTable.cells.map { $0.paragraphs.map(\.plainText) })
        XCTAssertEqual(table.cells.map(\.row), originalTable.cells.map(\.row))
        XCTAssertEqual(table.cells.map(\.column), originalTable.cells.map(\.column))
    }

    func testRoundTripOfSpansAndRichHeadersAsWritten() throws {
        var m = DocModel()
        var cells = [DocTableCell(row: 0, column: 0, rowSpan: 2, columnSpan: 1, paragraphs: [DocParagraph(runs: [DocRun("tall")])]),
                     DocTableCell(row: 0, column: 1, rowSpan: 1, columnSpan: 2, paragraphs: [DocParagraph(runs: [DocRun("wide")])])]
        cells[1].backgroundHex = "FFEE00"
        cells.append(DocTableCell(row: 1, column: 1, paragraphs: [DocParagraph(runs: [DocRun("b")])]))
        cells.append(DocTableCell(row: 1, column: 2, paragraphs: [DocParagraph(runs: [DocRun("c")])]))
        m.blocks = [.table(DocTable(numberOfColumns: 3, cells: cells))]
        let read = try DocxReader().read(DocxWriter().write(m))
        let t = try XCTUnwrap(read.tables.first)
        XCTAssertEqual(t.cells.count, 4)
        XCTAssertEqual(t.cells[0].rowSpan, 2)
        XCTAssertEqual(t.cells[1].columnSpan, 2)
        XCTAssertEqual(t.cells[1].backgroundHex, "FFEE00")
        XCTAssertEqual(t.cells.map { $0.paragraphs.first?.plainText ?? "" }, ["tall", "wide", "b", "c"])
    }

    // MARK: Speed

    func testLargeDocumentReadsQuickly() throws {
        var body = ""
        body.reserveCapacity(6_000_000)
        for i in 0..<6000 {
            body += """
            <w:p w:rsidR="00A\(i % 10)" w:rsidRDefault="00B1" w:rsidP="00C2"><w:pPr><w:bidi/><w:spacing w:after="120"/><w:jc w:val="both"/></w:pPr>\
            <w:r w:rsidRPr="00D3"><w:rPr><w:rFonts w:cs="David"/><w:rtl/></w:rPr><w:t xml:space="preserve">פסקה מספר \(i) עם טקסט עברי ארוך למדי </w:t></w:r>\
            <w:proofErr w:type="spellStart"/><w:r><w:rPr><w:b/><w:bCs/></w:rPr><w:t>Word</w:t></w:r><w:proofErr w:type="spellEnd"/>\
            <w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve"> ועוד מילים כדי למלא את השורה ואת העמוד כולו.</w:t></w:r></w:p>
            """
            if i % 200 == 0 {
                body += "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/></w:tblPr><w:tblGrid><w:gridCol w:w=\"2000\"/><w:gridCol w:w=\"2000\"/></w:tblGrid>"
                for r in 0..<10 { body += "<w:tr><w:tc><w:p><w:r><w:t>\(r)</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>תא</w:t></w:r></w:p></w:tc></w:tr>" }
                body += "</w:tbl>"
            }
        }
        let data = F(body: body + F.sectPr).build()
        let start = Date()
        let m = try DocxReader().read(data)
        let elapsed = Date().timeIntervalSince(start)
        print("DocxReader: \(data.count / 1024) KB, \(m.blocks.count) blocks in \(String(format: "%.2f", elapsed)) s")
        XCTAssertEqual(m.paragraphs.count, 6000)
        XCTAssertEqual(m.tables.count, 30)
        XCTAssertLessThan(elapsed, 20, "debug builds on Linux are far slower than the app")
    }

    // MARK: Inspector

    func testInspectorReportsOnlyWhatTheReaderCannotKeep() throws {
        let rich = """
        <w:p><w:commentRangeStart w:id="0"/><w:ins w:id="1" w:author="A"><w:r><w:t>new</w:t></w:r></w:ins>\
        <w:commentRangeEnd w:id="0"/><w:r><w:commentReference w:id="0"/></w:r>\
        <m:oMath><m:r><m:t>x</m:t></m:r></m:oMath></w:p>\
        <w:p><w:r><mc:AlternateContent><mc:Choice Requires="wps"><w:drawing><wp:anchor><wp:extent cx="1" cy="1"/><wp:docPr id="1" name="s"/>\
        <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="x"><wps:wsp><wps:spPr/>\
        <wps:bodyPr/></wps:wsp></a:graphicData></a:graphic></wp:anchor></w:drawing></mc:Choice><mc:Fallback><w:pict>\
        <v:rect style="width:1pt"><v:textbox><w:txbxContent><w:p/></w:txbxContent></v:textbox></v:rect></w:pict></mc:Fallback>\
        </mc:AlternateContent></w:r></w:p>
        """
        var f = F(body: rich + F.sectPr)
        f.parts = ["word/comments.xml": "<w:comments \(F.ns)><w:comment w:id=\"0\" w:author=\"A\"><w:p/></w:comment></w:comments>"]
        let info = try XCTUnwrap(DocxInspector.inspect(f.build()))
        // One archive shared by the inspector and the reader gives the same results.
        let zip = try XCTUnwrap(ZipReader(data: f.build()))
        XCTAssertEqual(DocxInspector.inspect(zip: zip), info)
        XCTAssertEqual(try DocxReader().read(zip: zip), try DocxReader().read(f.build()))
        XCTAssertEqual(info.features, [.comments, .trackedChanges, .equations, .drawings])
        XCTAssertEqual(info.application, "Microsoft Office Word")
        XCTAssertEqual(info.defaultFontFamily, "Calibri", "theme font resolved")
        XCTAssertEqual(info.defaultFontSize, 11)

        // Footnotes, fields, content controls, sections, headers and pictures are all kept.
        let kept = """
        <w:sdt><w:sdtContent><w:p><w:r><w:footnoteReference w:id="1"/></w:r><w:fldSimple w:instr="PAGE"><w:r><w:t>1</w:t></w:r></w:fldSimple>\
        </w:p></w:sdtContent></w:sdt><w:p><w:pPr><w:sectPr/></w:pPr></w:p>\
        <w:p><w:r>\(DocxReaderStructureTests.inline("rId40"))</w:r><w:r><w:pict><v:shape style="width:1pt;height:1pt">\
        <v:imagedata r:id="rId40"/></v:shape></w:pict></w:r></w:p>\(F.sectPr)
        """
        var g = F(body: kept)
        g.parts = ["word/header1.xml": "<w:hdr \(F.ns)><w:p/></w:hdr>"]
        XCTAssertEqual(try XCTUnwrap(DocxInspector.inspect(g.build())).features, [])

        // A text box: Choice (wps) with its text, VML fallback ignored.
        let box = """
        <w:p><w:r><mc:AlternateContent><mc:Choice Requires="wps"><w:drawing><wp:anchor><wp:extent cx="1" cy="1"/>\
        <wp:docPr id="1" name="t"/><a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="x">\
        <wps:wsp><wps:txbx><w:txbxContent><w:p/></w:txbxContent></wps:txbx></wps:wsp></a:graphicData></a:graphic></wp:anchor>\
        </w:drawing></mc:Choice><mc:Fallback><w:pict><v:shape><v:path/></v:shape></w:pict></mc:Fallback></mc:AlternateContent></w:r></w:p>
        """
        XCTAssertEqual(try XCTUnwrap(DocxInspector.inspect(F(body: box).build())).features, [.textBoxes])

        // A VML watermark (WordArt) in a header is a lost shape; deleted text in a footnote is a change.
        var h = F(body: F.paragraph("x"))
        h.parts = ["word/header2.xml": "<w:hdr \(F.ns)><w:p><w:r><w:pict><v:shapetype id=\"t136\"><v:path/></v:shapetype>"
            + "<v:shape type=\"#t136\"><v:textpath string=\"DRAFT\"/></v:shape></w:pict></w:r></w:p></w:hdr>"]
        h.footnotes = "<w:footnotes \(F.ns)><w:footnote w:id=\"1\"><w:p><w:del w:id=\"3\"><w:r><w:delText>x</w:delText></w:r></w:del></w:p></w:footnote></w:footnotes>"
        XCTAssertEqual(try XCTUnwrap(DocxInspector.inspect(h.build())).features, [.trackedChanges, .drawings])
    }
}

/// Deterministic random numbers for the damage test.
struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
