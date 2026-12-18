import XCTest
@testable import KtavCore

final class DocxWriterTests: XCTestCase {

    static func sampleModel() -> DocModel {
        var m = DocModel()
        m.title = "מסמך בדיקה"
        m.page = PageGeometry(paper: .a4)
        m.headerFooter.headerText = "כתב — Ktav"
        m.headerFooter.pageNumberPosition = .footerCenter
        m.headerFooter.pageNumberFormat = "עמוד {page} מתוך {pages}"
        m.rtlSection = true

        var title = DocParagraph(runs: [DocRun("כותרת ראשית")], isRTL: true)
        title.styleId = "Heading1"
        title.runs[0].bold = true; title.runs[0].fontSize = 18; title.runs[0].colorHex = "1F3864"
        m.blocks.append(.paragraph(title))

        var mixed = DocParagraph(runs: [DocRun("שלום עולם, this is English בתוך משפט בעברית 2026.")], isRTL: true)
        mixed.alignment = .justify
        mixed.spaceAfter = 6; mixed.lineHeightMultiple = 1.15
        m.blocks.append(.paragraph(mixed))

        var bold = DocRun("מודגש"); bold.bold = true
        var red = DocRun(" אדום"); red.colorHex = "C00000"
        var hl = DocRun(" מודגש בצהוב"); hl.highlightHex = "FFFF00"
        var link = DocRun(" קישור"); link.link = "https://example.com/?a=1&b=2"
        m.blocks.append(.paragraph(DocParagraph(runs: [bold, red, hl, link], isRTL: true)))

        var english = DocParagraph(runs: [DocRun("An English paragraph, aligned left.\tTabbed\u{2028}new line")], isRTL: false)
        english.alignment = .start
        m.blocks.append(.paragraph(english))

        var list = DocParagraph(runs: [DocRun("\tא.\tפריט ראשון")], isRTL: true)
        list.startIndent = 36; list.firstLineIndent = -36
        list.tabStops = [DocTabStop(position: 12), DocTabStop(position: 36)]
        m.blocks.append(.paragraph(list))

        // 1×1 transparent PNG
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        m.blocks.append(.paragraph(DocParagraph(runs: [DocRun(image: DocImage(data: png, fileExtension: "png", widthPoints: 40, heightPoints: 40))], isRTL: true)))

        var cells: [DocTableCell] = []
        let texts = [["שם", "Name", "כמות"], ["תפוח", "Apple", "3"], ["בננה", "Banana", "12"]]
        for r in 0..<3 { for c in 0..<3 {
            cells.append(DocTableCell(row: r, column: c, paragraphs: [DocParagraph(runs: [DocRun(texts[r][c])], isRTL: BidiDetector.containsRTL(texts[r][c]))]))
        } }
        m.blocks.append(.table(DocTable(numberOfColumns: 3, cells: cells, isRTL: true)))
        m.blocks.append(.paragraph(DocParagraph(runs: [DocRun("\u{000C}עמוד שני & <סימנים> \"מיוחדים\"")], isRTL: true)))
        return m
    }

    func testWritesValidZipWithExpectedParts() throws {
        let data = DocxWriter().write(Self.sampleModel(), now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(data.prefix(4), Data([0x50, 0x4B, 0x03, 0x04]))
        let text = String(decoding: data, as: UTF8.self)   // stored entries on Linux → readable
        for part in ["[Content_Types].xml", "word/document.xml", "word/styles.xml", "word/header1.xml",
                     "word/footer1.xml", "word/media/image1.png", "word/_rels/document.xml.rels"] {
            XCTAssertTrue(text.contains(part), "missing \(part)")
        }
        if let outDir = ProcessInfo.processInfo.environment["KTAV_DOCX_OUT"] {
            try data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("ktav-sample.docx"))
        }
    }

    func testHebrewPropertiesEmitted() {
        let ctx = DocxWriter.Context(model: Self.sampleModel())
        let xml = DocxWriter().bodyXML(Self.sampleModel(), ctx)
        XCTAssertTrue(xml.contains("<w:bidi/>"))
        XCTAssertTrue(xml.contains("<w:rtl/>"))
        XCTAssertTrue(xml.contains("w:bidi=\"he-IL\""))
        XCTAssertTrue(xml.contains("<w:bidiVisual/>"))
        XCTAssertTrue(xml.contains("<w:br w:type=\"page\"/>"))
        XCTAssertTrue(xml.contains("&amp; &lt;סימנים&gt; &quot;מיוחדים&quot;"))
        XCTAssertTrue(xml.contains("<w:jc w:val=\"both\"/>"))
        XCTAssertTrue(xml.contains("w:hanging=\"720\""))
        XCTAssertTrue(xml.hasSuffix("</w:sectPr></w:body></w:document>"))
        // The English run inside the Hebrew paragraph is not marked RTL; the spaces around it are.
        XCTAssertTrue(xml.contains("<w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\" w:eastAsia=\"Arial\" w:cs=\"Arial\"/></w:rPr><w:t xml:space=\"preserve\">this is English</w:t>") ||
                      xml.contains("<w:t xml:space=\"preserve\">this is English</w:t>"))
        XCTAssertTrue(xml.contains("<w:tab w:val=\"left\" w:pos=\"240\"/>"))
    }

    func testInspectorReadsKtavOwnFile() throws {
        var model = Self.sampleModel()
        model.headerFooter.startNumber = 3
        let data = DocxWriter().write(model)
        let info = try XCTUnwrap(DocxInspector.inspect(data))
        XCTAssertTrue(info.writtenByKtav)
        XCTAssertEqual(info.headerFooter, model.headerFooter)
        XCTAssertEqual(info.defaultFontFamily, "Arial")
        XCTAssertEqual(info.defaultFontSize, 12)
        XCTAssertEqual(info.features, [.headersFooters])
    }

    func testInspectorFlagsWordFeatures() throws {
        var zip = ZipWriter(compress: false)
        zip.add("word/document.xml", string: """
            <w:document><w:body><w:p><w:ins w:id="1"><w:r><w:t>x</w:t></w:r></w:ins>\
            <w:r><w:footnoteReference w:id="2"/></w:r><w:commentReference w:id="0"/></w:p>\
            <w:p><w:pPr><w:sectPr/></w:pPr></w:p><w:sectPr/></w:body></w:document>
            """)
        zip.add("word/comments.xml", string: "<w:comments/>")
        zip.add("word/footer1.xml", string: "<w:ftr/>")
        zip.add("docProps/app.xml", string: "<Properties><Application>Microsoft Office Word</Application></Properties>")
        let info = try XCTUnwrap(DocxInspector.inspect(zip.finalize()))
        XCTAssertFalse(info.writtenByKtav)
        XCTAssertEqual(Set(info.features), [.comments, .trackedChanges, .footnotes, .headersFooters, .multipleSections])
        XCTAssertNil(info.headerFooter)
    }

    func testZipRoundTripAndGarbage() throws {
        var zip = ZipWriter(compress: false)
        zip.add("a.txt", string: "שלום")
        zip.add("dir/b.bin", data: Data([0, 1, 2, 255]))
        let reader = try XCTUnwrap(ZipReader(data: zip.finalize()))
        XCTAssertEqual(reader.contents(of: "a.txt").map { String(decoding: $0, as: UTF8.self) }, "שלום")
        XCTAssertEqual(reader.contents(of: "dir/b.bin"), Data([0, 1, 2, 255]))
        XCTAssertNil(reader.contents(of: "missing"))
        XCTAssertNil(ZipReader(data: Data("not a zip at all, definitely".utf8)))
        XCTAssertNil(ZipReader(data: Data()))
        XCTAssertNil(DocxInspector.inspect(Data([0x50, 0x4B, 0x05, 0x06] + [UInt8](repeating: 0, count: 18))))
    }

    func testTableCellsBeyondDeclaredColumnsAreKept() {
        var m = DocModel()
        let cells = [DocTableCell(row: 0, column: 0, paragraphs: [DocParagraph(runs: [DocRun("a")])]),
                     DocTableCell(row: 0, column: 2, paragraphs: [DocParagraph(runs: [DocRun("KEEP")])])]
        m.blocks = [.table(DocTable(numberOfColumns: 2, cells: cells))]
        let xml = DocxWriter().bodyXML(m, DocxWriter.Context(model: m))
        XCTAssertTrue(xml.contains("KEEP"))
        XCTAssertEqual(xml.components(separatedBy: "<w:gridCol ").count - 1, 3)
    }

    func testEscaping() {
        XCTAssertEqual(DocxWriter.esc("a&b<c>\"\u{0001}"), "a&amp;b&lt;c&gt;&quot;")
    }

    func testEmptyDocument() {
        let data = DocxWriter().write(DocModel())
        XCTAssertGreaterThan(data.count, 500)
    }
}
