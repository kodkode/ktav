import AppKit
import XCTest
import KtavCore
@testable import Ktav

final class DocxRoundTripTests: XCTestCase {
    func testMixedNativeListsRoundTripThroughActualEditorModel() throws {
        let cases: [(ListKind, Int, Bool, String)] = [
            (.decimal, 3, false, "English"), (.decimal, 4, false, "Next"),
            (.hebrew, 15, true, "עברית"), (.hebrew, 16, true, "עוד"),
            (.bullet, 1, false, "Bullet"), (.decimal, 1, false, "Restart")
        ]
        let text = NSMutableAttributedString(string: "")
        for (kind, index, rtl, body) in cases {
            if text.length > 0 { text.append(NSAttributedString(string: "\n")) }
            let p = NSMutableParagraphStyle()
            p.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            let style = EditorTextView.listParagraphStyle(from: p, inList: true)
            text.append(NSAttributedString(string: ListMarker.prefix(kind, index: index) + body, attributes: [.paragraphStyle: style, .font: NSFont.systemFont(ofSize: 13)]))
        }
        let model = DocModelBuilder.build(from: text, geometry: PageGeometry(paper: .a4), headerFooter: HeaderFooterSettings(), defaultFontFamily: "Arial", defaultFontSize: 12)
        let rows = model.blocks.compactMap { if case .paragraph(let p) = $0 { return p }; return nil }
        XCTAssertEqual(rows.map(\.plainText), cases.map { $0.3 })
        XCTAssertEqual(rows.compactMap(\.listItem).map(\.index), cases.map { $0.1 })
        let data = DocxWriter().write(model)
        let zip = try XCTUnwrap(ZipReader(data: data))
        XCTAssertTrue(zip.validateAllEntries())
        let metadata = try XCTUnwrap(DocxNumberingReader.read(zip))
        XCTAssertEqual(metadata.compactMap(\.item).map(\.kind), cases.map { $0.0 })
        let imported = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        let restored = DocxListImport.restore(in: KtavDocument.normalizeImported(imported, format: .docx), paragraphs: metadata)
        let savedAgain = DocModelBuilder.build(from: restored, geometry: model.page, headerFooter: model.headerFooter, defaultFontFamily: "Arial", defaultFontSize: 12)
        let againRows = savedAgain.blocks.compactMap { if case .paragraph(let p) = $0 { return p }; return nil }.filter { $0.listItem != nil }
        XCTAssertEqual(againRows.map(\.plainText), cases.map { $0.3 })
        XCTAssertEqual(againRows.compactMap(\.listItem).map(\.kind), cases.map { $0.0 })
        XCTAssertEqual(againRows.compactMap(\.listItem).map(\.index), cases.map { $0.1 })
        XCTAssertEqual(againRows.map(\.isRTL), cases.map { $0.2 })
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
        let model = DocModelBuilder.build(from: text, geometry: PageGeometry(paper: .a4), headerFooter: HeaderFooterSettings(), defaultFontFamily: "Arial", defaultFontSize: 12)
        let rows = model.blocks.compactMap { if case .paragraph(let p) = $0 { return p }; return nil }
        XCTAssertEqual(rows.first?.plainText, plain)
        XCTAssertNil(rows.first?.listItem)
        XCTAssertEqual(rows.last?.styleId, "Heading1")
        XCTAssertEqual(rows.last?.runs.first?.colorHex, "000000")
        let zip = try XCTUnwrap(ZipReader(data: DocxWriter().write(model)))
        let xml = String(decoding: try XCTUnwrap(zip.contents(of: "word/document.xml")), as: UTF8.self)
        XCTAssertTrue(xml.contains("<w:b w:val=\"0\"/>"))
        XCTAssertFalse(xml.contains("<w:i w:val=\"0\"/>"))
        XCTAssertTrue(xml.contains("<w:color w:val=\"000000\"/>"))
        XCTAssertNil(zip.contents(of: "word/numbering.xml"))
    }

    func testLiteralMarkerInsideListBodyAndLink() throws {
        let body = "\t7.\tLiteral body"
        let p = EditorTextView.listParagraphStyle(from: NSParagraphStyle.default, inList: true)
        let text = NSMutableAttributedString(string: ListMarker.prefix(.decimal, index: 2) + body, attributes: [.paragraphStyle: p, .font: NSFont.systemFont(ofSize: 12)])
        let prefixLength = ListMarker.prefix(.decimal, index: 2).utf16.count
        text.addAttribute(.link, value: URL(string: "https://example.com")!, range: NSRange(location: prefixLength, length: body.utf16.count))
        let model = DocModelBuilder.build(from: text, geometry: PageGeometry(paper: .a4), headerFooter: HeaderFooterSettings(), defaultFontFamily: "Arial", defaultFontSize: 12)
        let data = DocxWriter().write(model)
        let zip = try XCTUnwrap(ZipReader(data: data))
        let metadata = try XCTUnwrap(DocxNumberingReader.read(zip))
        let imported = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        let restored = DocxListImport.restore(in: imported, paragraphs: metadata)
        XCTAssertTrue(restored.string.hasPrefix(ListMarker.prefix(.decimal, index: 2) + body))
        XCTAssertNil(restored.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertEqual(restored.attribute(.link, at: prefixLength + 4, effectiveRange: nil) as? URL, URL(string: "https://example.com"))
        // AppKit imports the styling but not the target of some DOCX hyperlinks.
        // The generated DOCX still carries the actual relationship, and restoration
        // must not remove a link when the system importer does supply one.
        let rels = String(decoding: try XCTUnwrap(zip.contents(of: "word/_rels/document.xml.rels")), as: UTF8.self)
        XCTAssertTrue(rels.contains("https://example.com"))
        let withLink = NSMutableAttributedString(attributedString: imported)
        withLink.addAttribute(.link, value: URL(string: "https://example.com")!, range: NSRange(location: 0, length: body.utf16.count))
        let restoredWithLink = DocxListImport.restore(in: withLink, paragraphs: metadata)
        XCTAssertNil(restoredWithLink.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertNotNil(restoredWithLink.attribute(.link, at: prefixLength + 4, effectiveRange: nil))
        let font = try XCTUnwrap(restored.attribute(.font, at: prefixLength + 4, effectiveRange: nil) as? NSFont)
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
        let model = DocModelBuilder.build(from: text, geometry: PageGeometry(paper: .a4), headerFooter: HeaderFooterSettings(), defaultFontFamily: "Arial", defaultFontSize: 12)
        let original = try XCTUnwrap(model.blocks.compactMap { if case .table(let t) = $0 { return t }; return nil }.first)
        XCTAssertEqual(original.columnWeights.count, 2)
        XCTAssertEqual(original.columnWeights[1] / original.columnWeights[0], 3, accuracy: 0.001)
        let data = DocxWriter().write(model)
        let imported = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        let zip = try XCTUnwrap(ZipReader(data: data))
        let grids = try XCTUnwrap(DocxNumberingReader.readTableGrids(zip))
        DocxListImport.restoreTableGrids(in: imported, grids: grids)
        let reopened = DocModelBuilder.build(from: imported, geometry: model.page, headerFooter: model.headerFooter, defaultFontFamily: "Arial", defaultFontSize: 12)
        let reopenedTable = try XCTUnwrap(reopened.blocks.compactMap { if case .table(let t) = $0 { return t }; return nil }.first)
        XCTAssertEqual(reopenedTable.columnWeights.count, 2)
        if reopenedTable.columnWeights.count == 2 {
            XCTAssertEqual(reopenedTable.columnWeights[1] / reopenedTable.columnWeights[0], 3, accuracy: 0.1)
        }
    }
}
