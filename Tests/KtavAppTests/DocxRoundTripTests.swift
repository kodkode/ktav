import AppKit
import XCTest
import KtavCore
@testable import Ktav

/// Ktav 1.0's round trips through the editor's text, the .docx file and back, on 2.0's model:
/// lists are `.ktavList` attributes (their markers are drawn, not part of the text), and
/// `DocxReader` + `DocxImport` read the file instead of Apple's importer.
@MainActor
final class DocxRoundTripTests: XCTestCase {

    private let geometry = PageGeometry(paper: .a4)

    private func build(_ text: NSAttributedString) -> DocModel {
        DocModelBuilder.build(from: text, geometry: geometry, headerFooter: HeaderFooterSettings(), defaultFontFamily: "Arial", defaultFontSize: 12)
    }

    private func reopen(_ data: Data) throws -> NSAttributedString {
        let model = try DocxReader().read(data)
        return DocxImport.text(blocks: model.blocks, model: model, contentWidth: geometry.contentWidth, headerFooter: false).text
    }

    private func paragraphs(_ model: DocModel) -> [DocParagraph] {
        model.blocks.compactMap { if case .paragraph(let p) = $0 { return p }; return nil }
    }

    /// The markers the numbering gives a model's paragraphs.
    private func markers(_ model: DocModel) -> [String?] {
        ListNumbering.markers(for: paragraphs(model).map { p in
            p.list.flatMap { ref in model.lists.first { $0.id == ref.listId }.map { .init(list: $0, level: ref.level) } }
        })
    }

    func testMixedNativeListsRoundTripThroughActualEditorModel() throws {
        var three = ListLibrary.numbered(id: 1)
        three.levels[0].start = 3
        var hebrew = ListLibrary.numbered(id: 2, style: .hebrewDot)
        hebrew.levels[0].start = 15
        let bullets = ListLibrary.bulleted(id: 3), restart = ListLibrary.numbered(id: 4)
        let cases: [(DocList, String, Bool, String)] = [
            (three, "3.", false, "English"), (three, "4.", false, "Next"),
            (hebrew, "טו.", true, "עברית"), (hebrew, "טז.", true, "עוד"),
            (bullets, "•", false, "Bullet"), (restart, "1.", false, "Restart"),
        ]
        let text = NSMutableAttributedString(string: "")
        for (i, (list, _, rtl, body)) in cases.enumerated() {
            let p = NSMutableParagraphStyle()
            p.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            p.headIndent = 36
            p.firstLineHeadIndent = 36
            text.append(NSAttributedString(string: body + (i + 1 < cases.count ? "\n" : ""), attributes: [
                .paragraphStyle: p, .font: NSFont.systemFont(ofSize: 13), .ktavList: KtavListAttribute(list: list, level: 0),
            ]))
        }
        let model = build(text)
        XCTAssertEqual(paragraphs(model).map(\.plainText), cases.map { $0.3 })
        XCTAssertEqual(markers(model), cases.map { $0.1 })
        let data = DocxWriter().write(model)
        XCTAssertTrue(try XCTUnwrap(ZipReader(data: data)).validateAllEntries())
        XCTAssertEqual(markers(try DocxReader().read(data)), cases.map { $0.1 })
        let again = build(try reopen(data))
        XCTAssertEqual(paragraphs(again).map(\.plainText), cases.map { $0.3 })
        XCTAssertEqual(markers(again), cases.map { $0.1 })
        XCTAssertEqual(paragraphs(again).map(\.isRTL), cases.map { $0.2 })
    }

    func testPlainTabsAndHeadingOverrides() throws {
        let plain = "\t1.\tNot a list"
        let text = NSMutableAttributedString(string: plain + "\n")
        let headingStyle = NSMutableParagraphStyle()
        headingStyle.headerLevel = 1
        text.append(NSAttributedString(string: "Black regular heading", attributes: [
            .paragraphStyle: headingStyle, .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.black, .ktavStyle: "Heading1"
        ]))
        // 1.0's Heading 1 was bold; 2.0's is Word's own, which isn't, so the document has a bold one.
        var styles = WordStyles.builtIn(bodyFont: "Arial", bodySize: 12)
        let index = try XCTUnwrap(styles.firstIndex { $0.id == "Heading1" })
        styles[index].run.bold = true
        XCTAssertNotNil(styles[index].run.colorHex)
        let model = DocModelBuilder.build(from: text, geometry: geometry, styles: styles, headerFooter: nil,
                                          defaultFontFamily: "Arial", defaultFontSize: 12)
        let rows = paragraphs(model)
        XCTAssertEqual(rows.first?.plainText, plain)
        XCTAssertNil(rows.first?.list)
        XCTAssertEqual(rows.last?.styleId, "Heading1")
        let data = DocxWriter().write(model)
        let zip = try XCTUnwrap(ZipReader(data: data))
        let xml = String(decoding: try XCTUnwrap(zip.contents(of: "word/document.xml")), as: UTF8.self)
        XCTAssertTrue(xml.contains("<w:b w:val=\"0\"/>"))
        XCTAssertFalse(xml.contains("<w:i w:val=\"0\"/>"))
        // Black is Word's automatic colour in 2.0 (1.0 wrote 000000): it overrides the style's.
        XCTAssertTrue(xml.contains("<w:color w:val=\"auto\"/>"))
        XCTAssertNil(zip.contents(of: "word/numbering.xml"))
        // Reopened, the heading is still black and regular.
        let restored = try reopen(data)
        let at = (restored.string as NSString).range(of: "Black regular heading").location
        XCTAssertNotEqual(at, NSNotFound)
        let attributes = restored.attributes(at: at, effectiveRange: nil)
        XCTAssertEqual(attributes[.ktavStyle] as? String, "Heading1")
        XCTAssertEqual((attributes[.foregroundColor] as? NSColor)?.hexString, "000000")
        let traits = NSFontManager.shared.traits(of: try XCTUnwrap(attributes[.font] as? NSFont))
        XCTAssertFalse(traits.contains(.boldFontMask))
        XCTAssertFalse(traits.contains(.italicFontMask))
    }

    func testLiteralMarkerInsideListBodyAndLink() throws {
        let body = "\t7.\tLiteral body"
        var two = ListLibrary.numbered(id: 1)
        two.levels[0].start = 2
        let p = NSMutableParagraphStyle()
        p.headIndent = 36
        p.firstLineHeadIndent = 36
        let text = NSAttributedString(string: body, attributes: [
            .paragraphStyle: p, .font: NSFont.systemFont(ofSize: 12), .ktavList: KtavListAttribute(list: two, level: 0),
            .link: URL(string: "https://example.com")!,
        ])
        let data = DocxWriter().write(build(text))
        let zip = try XCTUnwrap(ZipReader(data: data))
        let rels = String(decoding: try XCTUnwrap(zip.contents(of: "word/_rels/document.xml.rels")), as: UTF8.self)
        XCTAssertTrue(rels.contains("https://example.com"))
        XCTAssertEqual(markers(try DocxReader().read(data)), ["2."])
        let restored = try reopen(data)
        XCTAssertTrue(restored.string.hasPrefix(body))
        XCTAssertNotNil(restored.attribute(.ktavList, at: 0, effectiveRange: nil))
        let link = restored.attribute(.link, at: 4, effectiveRange: nil)
        XCTAssertEqual((link as? URL) ?? (link as? String).flatMap(URL.init(string:)), URL(string: "https://example.com"))
        let font = try XCTUnwrap(restored.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)
        XCTAssertFalse(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        XCTAssertFalse(NSFontManager.shared.traits(of: font).contains(.italicFontMask))
    }

    func testUnequalTableWidthsThroughEditorModel() throws {
        let table = NSTextTable()
        table.numberOfColumns = 2
        let text = NSMutableAttributedString(string: "")
        for (col, width) in [25.0, 75.0].enumerated() {
            let block = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: col, columnSpan: 1)
            block.setValue(width, type: .percentageValueType, for: .width)
            let style = NSMutableParagraphStyle()
            style.textBlocks = [block]
            text.append(NSAttributedString(string: "Cell \(col)\n", attributes: [.paragraphStyle: style, .font: NSFont.systemFont(ofSize: 12)]))
        }
        func widths(_ model: DocModel) throws -> [Double] {
            try XCTUnwrap(model.blocks.compactMap { if case .table(let t) = $0 { return t }; return nil }.first).columnWidths
        }
        let model = build(text)
        let original = try widths(model)
        XCTAssertEqual(original.count, 2)
        XCTAssertEqual(original[1] / original[0], 3, accuracy: 0.001)
        let reopened = try widths(build(try reopen(DocxWriter().write(model))))
        XCTAssertEqual(reopened.count, 2)
        if reopened.count == 2 { XCTAssertEqual(reopened[1] / reopened[0], 3, accuracy: 0.1) }
    }
}
