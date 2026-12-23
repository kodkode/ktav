import XCTest
@testable import KtavCore

/// Ktav 1.0's list tests on 2.0's model: lists are `DocList` definitions, and the numbers shown
/// come from `ListNumbering` (1.0 kept each item's number).
final class DocxNumberingTests: XCTestCase {

    /// The text and the marker of every paragraph, as the editor numbers them.
    private func rows(_ model: DocModel) -> [(text: String, marker: String?, rtl: Bool)] {
        var state = ListNumbering.State()
        return model.blocks.compactMap { block in
            guard case .paragraph(let p) = block else { return nil }
            let marker = p.list.flatMap { ref in
                model.lists.first { $0.id == ref.listId }.map { state.next(.init(list: $0, level: ref.level)) }
            }
            return (p.plainText, marker, p.isRTL)
        }
    }

    func testNativeDefinitionsAndRestarts() throws {
        var model = DocModel()
        var seven = ListLibrary.numbered(id: 1, style: .decimalDot)
        seven.levels[0].start = 7
        var circle = ListLibrary.bulleted(id: 4)
        circle.levels[0].text = "◦"
        var hebrew = ListLibrary.numbered(id: 3, style: .hebrewDot)
        hebrew.levels[0].start = 15
        model.lists = [seven, ListLibrary.numbered(id: 2, style: .decimalDot), hebrew, circle]
        func item(_ list: Int?, _ text: String, rtl: Bool = false) -> DocBlock {
            var p = DocParagraph(runs: [DocRun(text)], isRTL: rtl)
            p.list = list.map { DocListRef(listId: $0, level: 0) }
            return .paragraph(p)
        }
        model.blocks = [item(1, "Seven"), item(1, "Eight"), item(nil, "Break"), item(2, "Restart"),
                        item(3, "עברית", rtl: true), item(3, "עוד", rtl: true), item(4, "Bullet"), item(4, "Another")]
        let data = DocxWriter().write(model)
        let zip = try XCTUnwrap(ZipReader(data: data))
        XCTAssertTrue(zip.validateAllEntries())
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
        let read = rows(try DocxReader().read(data))
        XCTAssertEqual(read.map(\.text), ["Seven", "Eight", "Break", "Restart", "עברית", "עוד", "Bullet", "Another"])
        XCTAssertEqual(read.map(\.marker), ["7.", "8.", nil, "1.", "טו.", "טז.", "◦", "◦"])
        XCTAssertEqual(read.map(\.rtl), [false, false, false, false, true, true, false, false])
    }

    /// Prefixes other than "w:", a start override and a level override. (1.0 dropped what it
    /// couldn't edit — letters, deeper levels — to plain text; 2.0 keeps them as lists.)
    func testExternalNumberingOverrideAndUnsupportedPatterns() throws {
        let ns = DocxWriter.wNS
        var zip = ZipWriter(compress: false)
        zip.add("word/_rels/document.xml.rels", string: "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering\" Target=\"numbering.xml\"/></Relationships>")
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
        let read = rows(try DocxReader().read(zip.finalize()))
        XCTAssertEqual(read.map(\.text), ["A", "B", "C", "D"])
        XCTAssertEqual(read.prefix(2).map(\.marker), ["9.", "10."])
        XCTAssertEqual(read[2].marker?.hasSuffix(")"), true, "list 9 shows its own format")
        XCTAssertEqual(read.map(\.rtl), [false, false, false, false])
    }

    func testHebrewThousandsMarkerRoundTrip() {
        for index in [999, 1000, 5787, 999999, 1000000] {
            XCTAssertEqual(ListMarker.parse(ListMarker.prefix(.hebrew, index: index))?.index, index)
        }
    }
}
