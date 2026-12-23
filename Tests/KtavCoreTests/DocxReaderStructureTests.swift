import XCTest
@testable import KtavCore

/// Structure: tables, sections, headers and footers, notes, images, text boxes, equations.
final class DocxReaderStructureTests: XCTestCase {

    typealias F = DocxFixture

    static func cell(_ text: String, tcPr: String = "", pPr: String = "") -> String {
        "<w:tc><w:tcPr>\(tcPr)</w:tcPr>\(F.paragraph(text, pPr: pPr))</w:tc>"
    }

    // MARK: Tables

    func testTableGridSpansMergesShadingAndNesting() throws {
        let nested = """
        <w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="0" w:type="auto"/></w:tblPr>\
        <w:tblGrid><w:gridCol w:w="1000"/></w:tblGrid><w:tr>\(Self.cell("inner"))</w:tr></w:tbl>
        """
        let body = """
        <w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:bidiVisual/><w:tblW w:w="5000" w:type="pct"/><w:jc w:val="center"/>\
        <w:tblInd w:w="113" w:type="dxa"/><w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="1" \
        w:lastColumn="0" w:noHBand="0" w:noVBand="1"/></w:tblPr>\
        <w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="3000"/><w:gridCol w:w="4000"/></w:tblGrid>\
        <w:tr w:rsidR="00AA" w14:paraId="1A2B3C4D" w14:textId="77777777"><w:trPr><w:tblHeader/></w:trPr>\
        \(Self.cell("H1", tcPr: "<w:tcW w:w=\"5000\" w:type=\"dxa\"/><w:gridSpan w:val=\"2\"/><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"D9E2F3\"/>"))\
        \(Self.cell("H2", tcPr: "<w:tcW w:w=\"4000\" w:type=\"dxa\"/><w:vAlign w:val=\"center\"/>"))</w:tr>\
        <w:tr><w:trPr><w:tblHeader/></w:trPr>\(Self.cell("A", tcPr: "<w:vMerge w:val=\"restart\"/>"))\(Self.cell("B"))\
        <w:sdt><w:sdtPr/><w:sdtContent>\(Self.cell("C"))</w:sdtContent></w:sdt></w:tr>\
        <w:tr>\(Self.cell("", tcPr: "<w:vMerge/>"))\(Self.cell("D"))\
        <w:tc><w:tcPr><w:tcW w:w="4000" w:type="dxa"/><w:vAlign w:val="bottom"/></w:tcPr>\(F.paragraph("before"))\(nested)\
        \(F.paragraph("after"))</w:tc></w:tr>\
        <w:tr><w:trPr><w:gridBefore w:val="1"/><w:tblHeader/></w:trPr>\(Self.cell("E"))\(Self.cell("F", tcPr: "<w:vMerge w:val=\"continue\"/>"))</w:tr>\
        </w:tbl><w:p/>
        """
        let m = try F(body: body + F.sectPr).read()
        let t = try XCTUnwrap(m.tables.first)
        XCTAssertEqual(t.numberOfColumns, 3)
        XCTAssertEqual(t.numberOfRows, 4)
        XCTAssertEqual(t.columnWidths, [100, 150, 200])
        XCTAssertTrue(t.isRTL)
        XCTAssertTrue(t.bordered, "Table Grid has borders")
        XCTAssertEqual(t.borderWidth, 0.5)
        XCTAssertNil(t.borderColorHex)
        XCTAssertEqual(t.alignment, .center)
        XCTAssertEqual(t.indent, 5.65, accuracy: 0.001)
        XCTAssertEqual(t.cellPadding, 5.4)
        XCTAssertEqual(t.headerRowCount, 2, "only leading header rows count")
        XCTAssertEqual(t.styleId, "TableGrid")

        func cell(_ r: Int, _ c: Int) -> DocTableCell? { t.cells.first { $0.row == r && $0.column == c } }
        let h1 = try XCTUnwrap(cell(0, 0))
        XCTAssertEqual(h1.columnSpan, 2)
        XCTAssertEqual(h1.backgroundHex, "D9E2F3")
        XCTAssertEqual(h1.widthPoints, 250)
        XCTAssertEqual(h1.paragraphs.first?.plainText, "H1")
        XCTAssertEqual(h1.paragraphs.first?.spaceAfter, 0, "table style paragraph properties")
        XCTAssertEqual(cell(0, 2)?.verticalAlignment, .center)
        let a = try XCTUnwrap(cell(1, 0))
        XCTAssertEqual(a.rowSpan, 2)
        XCTAssertEqual(a.paragraphs.map(\.plainText), ["A"], "the empty continuation adds nothing")
        XCTAssertEqual(cell(1, 2)?.paragraphs.first?.plainText, "C", "cell inside a content control")
        XCTAssertNil(cell(2, 0), "merged away")
        let nestedCell = try XCTUnwrap(cell(2, 2))
        XCTAssertEqual(nestedCell.verticalAlignment, .bottom)
        XCTAssertEqual(nestedCell.paragraphs.map(\.plainText), ["before"])
        XCTAssertEqual(nestedCell.nestedBlocks.count, 2)
        guard case .table(let inner) = nestedCell.nestedBlocks[0], case .paragraph(let after) = nestedCell.nestedBlocks[1] else {
            return XCTFail("nested table then paragraph expected")
        }
        XCTAssertEqual(inner.cells.first?.paragraphs.first?.plainText, "inner")
        XCTAssertEqual(after.plainText, "after")
        XCTAssertEqual(cell(3, 1)?.paragraphs.first?.plainText, "E", "gridBefore skips a column")
        XCTAssertEqual(cell(3, 2)?.paragraphs.first?.plainText, "F", "vMerge continue without a restart above stays a cell")
        XCTAssertEqual(m.paragraphs.count, 1)
    }

    func testTableStylesBordersAndConditionalFormatting() throws {
        let body = """
        <w:tbl><w:tblPr><w:tblW w:w="0" w:type="auto"/><w:tblLook w:val="04A0"/></w:tblPr>\
        <w:tblGrid><w:gridCol w:w="4675"/><w:gridCol w:w="4675"/></w:tblGrid><w:tr>\(Self.cell("plain"))\(Self.cell("x"))</w:tr></w:tbl>\
        <w:p/>\
        <w:tbl><w:tblPr><w:tblStyle w:val="GridTable4-Accent1"/><w:tblW w:w="0" w:type="auto"/><w:tblLook w:val="04A0" \
        w:firstRow="1" w:lastRow="0" w:firstColumn="1" w:lastColumn="0" w:noHBand="0" w:noVBand="1"/></w:tblPr>\
        <w:tblGrid><w:gridCol w:w="4675"/><w:gridCol w:w="4675"/></w:tblGrid>\
        <w:tr>\(Self.cell("Head"))\(Self.cell("Head2"))</w:tr><w:tr>\(Self.cell("r1"))\(Self.cell("r1b"))</w:tr>\
        <w:tr>\(Self.cell("r2"))\(Self.cell("r2b", tcPr: "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"auto\"/>"))</w:tr></w:tbl>\
        <w:p/>\
        <w:tbl><w:tblPr><w:tblBorders><w:top w:val="nil"/><w:left w:val="nil"/><w:bottom w:val="nil"/><w:right w:val="nil"/>\
        <w:insideH w:val="nil"/><w:insideV w:val="nil"/></w:tblBorders></w:tblPr><w:tblGrid><w:gridCol w:w="2000"/></w:tblGrid>\
        <w:tr><w:tc><w:tcPr><w:tcBorders><w:bottom w:val="double" w:sz="12" w:space="0" w:color="FF0000"/></w:tcBorders></w:tcPr>\
        <w:p/></w:tc></w:tr></w:tbl><w:p/>
        """
        let tables = try F(body: body + F.sectPr).read().tables
        XCTAssertEqual(tables.count, 3)
        XCTAssertFalse(tables[0].bordered, "default table style (Normal Table) has no borders")
        XCTAssertEqual(tables[0].cells.first?.paragraphs.first?.spaceAfter, 8)

        let styled = tables[1]
        XCTAssertTrue(styled.bordered)
        XCTAssertEqual(styled.borderColorHex, "8EAADB")
        let head = try XCTUnwrap(styled.cells.first { $0.row == 0 && $0.column == 0 })
        XCTAssertEqual(head.backgroundHex, "4472C4")
        XCTAssertEqual(head.paragraphs.first?.runs.first?.bold, true, "firstRow conditional formatting")
        XCTAssertEqual(head.paragraphs.first?.runs.first?.colorHex, "FFFFFF")
        let band1 = try XCTUnwrap(styled.cells.first { $0.row == 1 && $0.column == 1 })
        XCTAssertEqual(band1.backgroundHex, "D9E2F3")
        XCTAssertEqual(band1.paragraphs.first?.runs.first?.bold, false)
        XCTAssertNil(styled.cells.first { $0.row == 2 && $0.column == 0 }?.backgroundHex, "band2 has no shading")
        XCTAssertNil(styled.cells.first { $0.row == 2 && $0.column == 1 }?.backgroundHex, "explicit auto fill")

        XCTAssertTrue(tables[2].bordered, "a visible cell border makes the table bordered")
        XCTAssertEqual(tables[2].borderWidth, 1.5)
        XCTAssertEqual(tables[2].borderColorHex, "FF0000")
    }

    // MARK: Sections, headers and footers

    func testSectionsHeadersAndFooters() throws {
        let header1 = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:hdr \(F.ns)><w:p><w:pPr><w:pStyle w:val="Header"/><w:jc w:val="center"/></w:pPr>\
        <w:r><w:t xml:space="preserve">Report — </w:t></w:r><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">\
        <wp:extent cx="254000" cy="127000"/><wp:docPr id="7" name="Logo" descr="Company logo"/><a:graphic \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        <pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="7" name="logo.png"/><pic:cNvPicPr/></pic:nvPicPr>\
        <pic:blipFill><a:blip r:embed="rId1"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr/></pic:pic>\
        </a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p></w:hdr>
        """
        let footer1 = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:ftr \(F.ns)><w:sdt><w:sdtPr><w:id w:val="98381352"/><w:docPartObj><w:docPartGallery w:val="Page Numbers (Bottom of Page)"/>\
        <w:docPartUnique/></w:docPartObj></w:sdtPr><w:sdtContent><w:p><w:pPr><w:pStyle w:val="Footer"/><w:bidi/><w:jc w:val="center"/></w:pPr>\
        <w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve">עמוד </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r>\
        <w:r><w:instrText xml:space="preserve"> PAGE   \\* MERGEFORMAT </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:rPr><w:noProof/></w:rPr><w:t>2</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve"> מתוך </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r>\
        <w:r><w:instrText xml:space="preserve"> NUMPAGES </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:t>5</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p></w:sdtContent></w:sdt></w:ftr>
        """
        let firstHeader = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:hdr \(F.ns)><w:p><w:pPr><w:pStyle w:val="Header"/></w:pPr></w:p></w:hdr>
        """
        let evenHeader = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:hdr \(F.ns)><w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/></w:tblPr><w:tblGrid><w:gridCol w:w="2000"/></w:tblGrid>\
        <w:tr><w:tc><w:p><w:r><w:t>even</w:t></w:r></w:p></w:tc></w:tr></w:tbl><w:p/></w:hdr>
        """
        let body = """
        \(F.paragraph("Cover"))\
        <w:p><w:pPr><w:sectPr w:rsidR="00AB"><w:headerReference w:type="default" r:id="rId30"/>\
        <w:headerReference w:type="first" r:id="rId31"/><w:headerReference w:type="even" r:id="rId33"/>\
        <w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" \
        w:footer="708" w:gutter="0"/><w:cols w:space="708"/><w:titlePg/><w:docGrid w:linePitch="360"/></w:sectPr></w:pPr>\
        <w:r><w:t>end of section 1</w:t></w:r></w:p>\
        \(F.paragraph("Section 2"))\
        <w:p><w:pPr><w:sectPr><w:type w:val="evenPage"/><w:pgSz w:w="11906" w:h="16838"/></w:sectPr></w:pPr></w:p>\
        \(F.paragraph("Section 3"))\
        <w:sectPr w:rsidR="00FC693F"><w:footerReference w:type="default" r:id="rId32"/><w:type w:val="continuous"/>\
        <w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/><w:pgMar w:top="1134" w:right="851" w:bottom="-1418" w:left="1701" \
        w:header="567" w:footer="397" w:gutter="567"/><w:pgNumType w:start="3"/><w:cols w:space="708"/><w:titlePg/><w:bidi/>\
        <w:docGrid w:linePitch="360"/></w:sectPr>
        """
        var f = F(body: body)
        f.settings = F.settings(evenAndOdd: true)
        f.parts = ["word/header1.xml": header1, "word/header2.xml": firstHeader, "word/footer1.xml": footer1,
                   "word/header3.xml": evenHeader]
        f.rels = [("rId30", "header", "header1.xml", false), ("rId31", "header", "header2.xml", false),
                  ("rId32", "footer", "/word/footer1.xml", false), ("rId33", "header", "header3.xml", false)]
        f.partRels = ["word/header1.xml": [("rId1", "image", "media/image9.png", false)]]
        f.media = ["word/media/image9.png": F.png]
        let m = try f.read()

        // Section breaks: the paragraph carrying section N's properties gets section N+1's type.
        XCTAssertEqual(m.blocks.plainText, ["Cover", "end of section 1", "Section 2", "", "Section 3"])
        XCTAssertEqual(m.paragraphs.map(\.sectionBreak), [nil, .evenPage, nil, .continuous, nil])

        // Page setup from the last section.
        XCTAssertEqual(m.page.width, PaperSize.a4.portraitSize.height, "snapped to the exact A4 size")
        XCTAssertEqual(m.page.height, PaperSize.a4.portraitSize.width)
        XCTAssertEqual(m.page.orientation, .landscape)
        XCTAssertEqual(m.page.paper, .a4)
        XCTAssertEqual(m.page.margins.top, 56.7, accuracy: 0.001)
        XCTAssertEqual(m.page.margins.bottom, 70.9, accuracy: 0.001)
        XCTAssertEqual(m.page.margins.left, 85.05 + 28.35, accuracy: 0.001, "gutter added to the left margin")
        XCTAssertEqual(m.page.margins.right, 42.55, accuracy: 0.001)
        XCTAssertEqual(m.headerDistance, 28.35, accuracy: 0.001)
        XCTAssertEqual(m.footerDistance, 19.85, accuracy: 0.001)
        XCTAssertEqual(m.pageNumberStart, 3)
        XCTAssertTrue(m.differentFirstPage)
        XCTAssertTrue(m.rtlSection)
        XCTAssertTrue(m.evenAndOddHeaders)

        // Headers are inherited from section 1; the footer is the last section's own.
        let header = try XCTUnwrap(m.headers.primary)
        guard case .paragraph(let hp) = header.first else { return XCTFail("header paragraph") }
        XCTAssertEqual(hp.alignment, .center)
        XCTAssertEqual(hp.styleId, "Header")
        XCTAssertEqual(hp.plainText, "Report — ")
        guard case .image(let logo)? = hp.runs.last?.content else { return XCTFail("header image") }
        XCTAssertEqual(logo.data, F.png)
        XCTAssertEqual(logo.fileExtension, "png")
        XCTAssertEqual(logo.widthPoints, 20)
        XCTAssertEqual(logo.heightPoints, 10)
        XCTAssertEqual(logo.altText, "Company logo")
        XCTAssertEqual(m.headers.first?.count, 1)
        XCTAssertEqual(m.headers.first?.plainText, [""])
        guard case .table? = m.headers.even?.first else { return XCTFail("even header table") }

        let footer = try XCTUnwrap(m.footers.primary)
        guard case .paragraph(let fp) = footer.first else { return XCTFail("footer paragraph") }
        XCTAssertTrue(fp.isRTL)
        XCTAssertEqual(fp.plainText, "עמוד 2 מתוך 5")
        let fields = fp.runs.compactMap { r -> DocField.Kind? in if case .field(let f) = r.content { return f.kind } else { return nil } }
        XCTAssertEqual(fields, [.page, .numPages])
        XCTAssertNil(m.footers.first)
    }

    func testDefaultPageWhenNoSection() throws {
        let m = try F(body: F.paragraph("x")).read()
        XCTAssertEqual(m.page, DocModel().page)
        XCTAssertTrue(m.headers.isEmpty)
    }

    // MARK: Notes

    func testFootnotesAndEndnotes() throws {
        var f = F(body: """
            <w:p><w:r><w:t>Claim</w:t></w:r><w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr><w:footnoteReference w:id="1"/></w:r>\
            <w:r><w:t xml:space="preserve"> and more</w:t></w:r><w:r><w:rPr><w:rStyle w:val="EndnoteReference"/></w:rPr><w:endnoteReference w:id="2"/></w:r>\
            <w:r><w:footnoteReference w:id="0"/></w:r><w:r><w:footnoteReference w:id="42"/></w:r></w:p>
            """)
        f.footnotes = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:footnotes \(F.ns)><w:footnote w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:footnote>\
            <w:footnote w:type="continuationSeparator" w:id="0"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:footnote>\
            <w:footnote w:id="1"><w:p><w:pPr><w:pStyle w:val="FootnoteText"/></w:pPr><w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr>\
            <w:footnoteRef/></w:r><w:r><w:t xml:space="preserve"> See </w:t></w:r><w:hyperlink r:id="rId1"><w:r><w:t>source</w:t></w:r></w:hyperlink>\
            <w:r><w:footnoteReference w:id="1"/></w:r></w:p></w:footnote></w:footnotes>
            """
        f.partRels = ["word/footnotes.xml": [("rId1", "hyperlink", "https://example.com/src", true)]]
        f.endnotes = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:endnotes \(F.ns)><w:endnote w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:endnote>\
            <w:endnote w:id="2"><w:p><w:r><w:endnoteRef/></w:r><w:r><w:t xml:space="preserve"> End note.</w:t></w:r></w:p></w:endnote></w:endnotes>
            """
        let p = try f.read().paragraphs[0]
        let notes = p.runs.compactMap { r -> (DocRun, DocNote)? in if case .note(let n) = r.content { return (r, n) } else { return nil } }
        XCTAssertEqual(notes.count, 2, "separator and missing notes are skipped")
        XCTAssertEqual(notes[0].1.kind, .footnote)
        XCTAssertEqual(notes[0].0.verticalAlign, 1, "footnote reference style is superscript")
        XCTAssertEqual(notes[0].1.blocks.plainText, [" See source"])
        guard case .paragraph(let np) = notes[0].1.blocks[0] else { return XCTFail() }
        XCTAssertEqual(np.runs.last?.link, "https://example.com/src", "notes use their own part's relationships")
        XCTAssertEqual(notes[1].1.kind, .endnote)
        XCTAssertEqual(notes[1].1.blocks.plainText, [" End note."])
        XCTAssertEqual(p.plainText, "Claim and more")
    }

    // MARK: Images and text boxes

    static func inline(_ rid: String, cx: Int = 952500, cy: Int = 476250, descr: String = "A chart") -> String {
        """
        <w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0" wp14:anchorId="2B6E2E4B" wp14:editId="1B0C0F51">\
        <wp:extent cx="\(cx)" cy="\(cy)"/><wp:effectExtent l="0" t="0" r="0" b="0"/><wp:docPr id="1" name="Picture 1" descr="\(descr)"/>\
        <wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/>\
        </wp:cNvGraphicFramePr><a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">\
        <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic \
        xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="1" name="image1.png"/>\
        <pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="\(rid)"><a:extLst><a:ext uri="{28A0092B-C50C-407E-A947-70E740481C1C}">\
        <a14:useLocalDpi xmlns:a14="http://schemas.microsoft.com/office/drawing/2010/main" val="0"/></a:ext></a:extLst></a:blip>\
        <a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm>\
        <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>
        """
    }

    func testImagesTextBoxesAndCharts() throws {
        let anchored = """
        <w:drawing><wp:anchor distT="0" distB="0" distL="114300" distR="114300" simplePos="0" relativeHeight="251659264" \
        behindDoc="0" locked="0" layoutInCell="1" allowOverlap="1"><wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="column">\
        <wp:posOffset>0</wp:posOffset></wp:positionH><wp:positionV relativeFrom="paragraph"><wp:posOffset>0</wp:posOffset></wp:positionV>\
        <wp:extent cx="1270000" cy="635000"/><wp:effectExtent l="0" t="0" r="0" b="0"/><wp:wrapSquare wrapText="bothSides"/>\
        <wp:docPr id="2" name="Picture 2" title="Photo"/><wp:cNvGraphicFramePr/><a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">\
        <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        <pic:nvPicPr><pic:cNvPr id="2" name="photo.jpg"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rId41"/></pic:blipFill>\
        <pic:spPr/></pic:pic></a:graphicData></a:graphic></wp:anchor></w:drawing>
        """
        let textBox = """
        <mc:AlternateContent><mc:Choice Requires="wps"><w:drawing><wp:anchor distT="45720" distB="45720" distL="114300" distR="114300" \
        simplePos="0" relativeHeight="251661312" behindDoc="0" locked="0" layoutInCell="1" allowOverlap="1"><wp:simplePos x="0" y="0"/>\
        <wp:positionH relativeFrom="column"><wp:posOffset>0</wp:posOffset></wp:positionH><wp:positionV relativeFrom="paragraph">\
        <wp:posOffset>0</wp:posOffset></wp:positionV><wp:extent cx="2360930" cy="1404620"/><wp:effectExtent l="0" t="0" r="0" b="0"/>\
        <wp:wrapSquare wrapText="bothSides"/><wp:docPr id="217" name="Text Box 2"/><wp:cNvGraphicFramePr/>\
        <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData \
        uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><wps:wsp><wps:cNvSpPr txBox="1"/>\
        <wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="2360930" cy="1404620"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>\
        </wps:spPr><wps:txbx><w:txbxContent><w:p><w:r><w:t>Boxed text</w:t></w:r></w:p></w:txbxContent></wps:txbx>\
        <wps:bodyPr rot="0" vert="horz" wrap="square"><a:spAutoFit/></wps:bodyPr></wps:wsp></a:graphicData></a:graphic>\
        </wp:anchor></w:drawing></mc:Choice><mc:Fallback><w:pict><v:shapetype id="_x0000_t202" coordsize="21600,21600" o:spt="202" \
        path="m,l,21600r21600,l21600,xe"><v:stroke joinstyle="miter"/></v:shapetype><v:shape id="Text Box 2" o:spid="_x0000_s1026" \
        type="#_x0000_t202" style="position:absolute;width:185.9pt;height:110.6pt;z-index:251661312"><v:textbox style="mso-fit-shape-to-text:t">\
        <w:txbxContent><w:p><w:r><w:t>Boxed text</w:t></w:r></w:p></w:txbxContent></v:textbox></v:shape></w:pict></mc:Fallback></mc:AlternateContent>
        """
        let vml = """
        <w:pict><v:shapetype id="_x0000_t75" coordsize="21600,21600" o:spt="75" o:preferrelative="t" path="m@4@5l@4@11@9@11@9@5xe" \
        filled="f" stroked="f"><v:imagedata o:title=""/></v:shapetype><v:shape id="_x0000_i1025" type="#_x0000_t75" \
        style="width:1in;height:36pt" alt="Old picture"><v:imagedata r:id="rId42" o:title="pic"/></v:shape></w:pict>
        """
        let chart = """
        <w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="5486400" cy="3200400"/><wp:docPr id="5" name="Chart 5"/>\
        <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart">\
        <c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" r:id="rId43"/></a:graphicData></a:graphic></wp:inline></w:drawing>
        """
        let linked = """
        <w:drawing><wp:inline><wp:extent cx="12700" cy="12700"/><wp:docPr id="6" name="Linked"/><a:graphic \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        <pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:blipFill><a:blip r:link="rId44"/></pic:blipFill>\
        </pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>
        """
        var f = F(body: """
            <w:p><w:r><w:t xml:space="preserve">Inline: </w:t></w:r><w:r><w:rPr><w:noProof/></w:rPr>\(Self.inline("rId40"))</w:r>\
            <w:r>\(anchored)</w:r><w:r>\(textBox)</w:r><w:r><w:t>after box</w:t></w:r></w:p>\
            <w:p><w:r>\(vml)</w:r><w:r>\(chart)</w:r><w:r>\(linked)</w:r><w:r><w:t>end</w:t></w:r></w:p>
            """)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46, 0, 1])
        let emf = Data(repeating: 0, count: 40) + Data([0x20, 0x45, 0x4D, 0x46]) + Data(repeating: 1, count: 8)
        f.media = ["word/media/image1.png": F.png, "word/media/image2.jpg": jpeg, "word/media/image3.emf": emf]
        f.rels = [("rId40", "image", "media/image1.png", false), ("rId41", "image", "media/image2.jpg", false),
                  ("rId42", "image", "media/image3.emf", false), ("rId43", "chart", "charts/chart1.xml", false),
                  ("rId44", "image", "file:///C:/secret.png", true)]
        let m = try f.read()
        XCTAssertEqual(m.blocks.plainText, ["Inline: after box", "Boxed text", "end"])
        let images = m.paragraphs.flatMap(\.runs).compactMap { r -> DocImage? in if case .image(let i) = r.content { return i } else { return nil } }
        XCTAssertEqual(images.count, 3, "the chart and the external link are skipped")
        XCTAssertEqual(images[0].fileExtension, "png")
        XCTAssertEqual(images[0].widthPoints, 75)
        XCTAssertEqual(images[0].heightPoints, 37.5)
        XCTAssertEqual(images[0].altText, "A chart")
        XCTAssertEqual(images[1].fileExtension, "jpeg")
        XCTAssertEqual(images[1].widthPoints, 100)
        XCTAssertEqual(images[1].altText, "Photo")
        XCTAssertEqual(images[2].fileExtension, "emf")
        XCTAssertEqual(images[2].widthPoints, 72)
        XCTAssertEqual(images[2].heightPoints, 36)
        XCTAssertEqual(images[2].altText, "Old picture")
    }

    func testPictureInsideTextBoxIsNotDuplicated() throws {
        let box = """
        <w:drawing><wp:anchor><wp:extent cx="1270000" cy="1270000"/><wp:docPr id="3" name="Text Box 3"/>\
        <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData \
        uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><wps:wsp><wps:txbx><w:txbxContent>\
        <w:p><w:r><w:t>Caption</w:t></w:r><w:r>\(Self.inline("rId40"))</w:r></w:p></w:txbxContent></wps:txbx></wps:wsp>\
        </a:graphicData></a:graphic></wp:anchor></w:drawing>
        """
        var f = F(body: "<w:p><w:r><w:t>anchor</w:t></w:r><w:r>\(box)</w:r></w:p>")
        f.media = ["word/media/image1.png": F.png]
        f.rels = [("rId40", "image", "media/image1.png", false)]
        let m = try f.read()
        XCTAssertEqual(m.blocks.plainText, ["anchor", "Caption"])
        let images = m.paragraphs.flatMap(\.runs).filter { if case .image = $0.content { return true }; return false }
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(m.paragraphs[1].runs.count, 2, "the picture stays in the text box's paragraph")
    }

    func testVMLTextBoxFallbackAndGroups() throws {
        let vmlBox = """
        <w:pict><v:rect id="r1" style="width:100pt;height:50pt"><v:textbox><w:txbxContent><w:p><w:r><w:t>VML box</w:t></w:r></w:p>\
        </w:txbxContent></v:textbox></v:rect></w:pict>
        """
        let canvas = """
        <mc:AlternateContent><mc:Choice Requires="wpc"><w:drawing><wp:inline><wp:extent cx="100" cy="100"/><wp:docPr id="9" name="Canvas"/>\
        <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData \
        uri="http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas"><wpc:wpc/></a:graphicData></a:graphic></wp:inline></w:drawing>\
        </mc:Choice><mc:Fallback><w:pict><v:group style="width:200pt;height:100pt"><v:shape style="width:50pt;height:25pt">\
        <v:imagedata r:id="rId40"/></v:shape></v:group></w:pict></mc:Fallback></mc:AlternateContent>
        """
        var f = F(body: "<w:p><w:r>\(vmlBox)</w:r><w:r>\(canvas)</w:r><w:r><w:t>x</w:t></w:r></w:p>")
        f.media = ["word/media/image1.png": F.png]
        f.rels = [("rId40", "image", "media/image1.png", false)]
        let m = try f.read()
        XCTAssertEqual(m.blocks.plainText, ["x", "VML box"])
        guard case .image(let img)? = m.paragraphs[0].runs.first?.content else { return XCTFail("fallback picture expected") }
        XCTAssertEqual(img.widthPoints, 50)
    }

    // MARK: Equations

    func testEquationsBecomeText() throws {
        let body = """
        <w:p><w:r><w:t xml:space="preserve">Area: </w:t></w:r><m:oMath><m:r><m:t>A=</m:t></m:r><m:f><m:fPr><m:ctrlPr><w:rPr>\
        <w:rFonts w:ascii="Cambria Math" w:hAnsi="Cambria Math"/><w:i/></w:rPr></m:ctrlPr></m:fPr><m:num><m:r><m:t>a+b</m:t></m:r></m:num>\
        <m:den><m:r><m:t>2</m:t></m:r></m:den></m:f><m:sSup><m:e><m:r><m:t>h</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSup>\
        </m:oMath></w:p>\
        <w:p><m:oMathPara><m:oMath><m:rad><m:radPr><m:degHide m:val="1"/></m:radPr><m:deg/><m:e><m:r><m:t>x</m:t></m:r></m:e></m:rad>\
        <m:d><m:e><m:r><m:t>y</m:t></m:r></m:e></m:d></m:oMath></m:oMathPara></w:p>
        """
        let m = try F(body: body).read()
        XCTAssertEqual(m.paragraphs[0].plainText, "Area: A=(a+b)/2h^2")
        XCTAssertEqual(m.paragraphs[0].runs.last?.fontFamily, "Cambria Math")
        XCTAssertEqual(m.paragraphs[1].plainText, "√x(y)")
    }

    // MARK: Ktav compatibility

    func testKtavLegacyHeaderFooterSettings() throws {
        var model = DocxWriterTests.sampleModel()
        model.headerFooter.startNumber = 4
        let data = DocxWriter().write(model)
        let read = try DocxReader().read(data)
        XCTAssertEqual(read.headerFooter, model.headerFooter)
        XCTAssertTrue(read.headers.isEmpty, "Ktav's own header parts come from the same settings")
        XCTAssertTrue(read.footers.isEmpty)
    }

    func testKtavSettingsInAFileResavedByWord() throws {
        var f = F(body: F.paragraph("x") + """
            <w:sectPr><w:footerReference w:type="default" r:id="rId50"/><w:pgSz w:w="11906" w:h="16838"/></w:sectPr>
            """)
        f.parts = [
            "word/footer1.xml": "<w:ftr \(F.ns)><w:p><w:r><w:t>Word footer</w:t></w:r></w:p></w:ftr>",
            "docProps/custom.xml": """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/custom-properties" \
            xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">\
            <property fmtid="{D5CDD505-2E9C-101B-9397-08002B2CF9AE}" pid="2" name="KtavHeaderFooter">\
            <vt:lpwstr>{"footerText":"old","pageNumberPosition":"footerCenter","pageNumberFormat":"{page}",\
            "headerText":"","headerAlignment":1,"footerAlignment":1,"differentFirstPage":false,"startNumber":1}</vt:lpwstr></property></Properties>
            """,
        ]
        f.rels = [("rId50", "footer", "footer1.xml", false)]
        let m = try f.read()
        XCTAssertEqual(m.headerFooter.footerText, "old")
        XCTAssertEqual(m.footers.primary?.plainText, ["Word footer"], "the Word footer is read too (and wins)")
    }
}
