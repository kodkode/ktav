import XCTest
@testable import KtavCore

final class DocxNumberingTests: XCTestCase {
    func testNativeDefinitionsAndRestarts() throws {
        var model = DocModel()
        func item(_ kind: ListKind, _ index: Int, _ text: String, rtl: Bool = false, bullet: String = "•") -> DocBlock {
            var p = DocParagraph(runs: [DocRun(text)], isRTL: rtl)
            p.listItem = DocListItem(kind: kind, index: index, bullet: bullet)
            return .paragraph(p)
        }
        model.blocks = [item(.decimal, 7, "Seven"), item(.decimal, 8, "Eight"),
                        .paragraph(DocParagraph(runs: [DocRun("Break")])),
                        item(.decimal, 1, "Restart"), item(.hebrew, 15, "עברית", rtl: true),
                        item(.hebrew, 16, "עוד", rtl: true), item(.bullet, 1, "Bullet", bullet: "◦"),
                        item(.bullet, 1, "Another", bullet: "◦")]
        let data = DocxWriter().write(model)
        let zip = try XCTUnwrap(ZipReader(data: data))
        func xml(_ name: String) throws -> String {
            String(decoding: try XCTUnwrap(zip.contents(of: name)), as: UTF8.self)
        }
        let doc = try xml("word/document.xml")
        let numbering = try xml("word/numbering.xml")
        XCTAssertEqual(doc.components(separatedBy: "<w:numPr>").count - 1, 7)
        XCTAssertEqual(doc.components(separatedBy: "<w:numId w:val=\"1\"/>").count - 1, 2)
        XCTAssertEqual(numbering.components(separatedBy: "<w:abstractNum ").count - 1, 4)
        XCTAssertTrue(numbering.contains("<w:start w:val=\"7\"/>"))
        XCTAssertTrue(numbering.contains("<w:numFmt w:val=\"hebrew1\"/>"))
        XCTAssertTrue(numbering.contains("<w:lvlText w:val=\"◦\"/>"))
        XCTAssertFalse(doc.contains("<w:tab/>"))
        XCTAssertTrue(try xml("word/_rels/document.xml.rels").contains("Target=\"numbering.xml\""))
        XCTAssertTrue(try xml("[Content_Types].xml").contains("/word/numbering.xml"))
        let rows = try XCTUnwrap(DocxNumberingReader.read(zip))
        XCTAssertEqual(rows.map(\.text), ["Seven", "Eight", "Break", "Restart", "עברית", "עוד", "Bullet", "Another"])
        XCTAssertEqual(rows.map { $0.item?.index }, [7, 8, nil, 1, 15, 16, 1, 1])
        XCTAssertEqual(rows[6].item?.bullet, "◦")
    }

    func testExternalNumberingOverrideAndUnsupportedPatterns() throws {
        let ns = DocxWriter.wNS
        var zip = ZipWriter(compress: false)
        zip.add("word/numbering.xml", string: """
        <x:numbering xmlns:x="\(ns)">
          <x:abstractNum x:abstractNumId="4"><x:lvl x:ilvl="0"><x:start x:val="1"/><x:numFmt x:val="decimal"/><x:lvlText x:val="%1."/></x:lvl></x:abstractNum>
          <x:num x:numId="8"><x:abstractNumId x:val="4"/><x:lvlOverride x:ilvl="0"><x:startOverride x:val="9"/></x:lvlOverride></x:num>
          <x:num x:numId="9"><x:abstractNumId x:val="4"/><x:lvlOverride x:ilvl="0"><x:lvl x:ilvl="0"><x:numFmt x:val="lowerLetter"/><x:lvlText x:val="%1)"/></x:lvl></x:lvlOverride></x:num>
        </x:numbering>
        """)
        func paragraph(_ id: Int, _ level: Int, _ text: String) -> String {
            "<x:p><x:pPr><x:numPr><x:ilvl x:val=\"\(level)\"/><x:numId x:val=\"\(id)\"/></x:numPr><x:bidi x:val=\"0\"/></x:pPr><x:r><x:t>\(text)</x:t></x:r></x:p>"
        }
        zip.add("word/document.xml", string: "<x:document xmlns:x=\"\(ns)\"><x:body>" + paragraph(8, 0, "A") + paragraph(8, 0, "B") + paragraph(9, 0, "C") + paragraph(8, 1, "D") + "</x:body></x:document>")
        let rows = try XCTUnwrap(DocxNumberingReader.read(try XCTUnwrap(ZipReader(data: zip.finalize()))))
        XCTAssertEqual(rows.map { $0.item?.index }, [9, 10, nil, nil])
        XCTAssertEqual(rows.map(\.isRTL), [false, false, false, false])
    }

    func testHebrewThousandsMarkerRoundTrip() {
        for index in [999, 1000, 5787, 999999, 1000000] {
            XCTAssertEqual(ListMarker.parse(ListMarker.prefix(.hebrew, index: index))?.index, index)
        }
    }
}
