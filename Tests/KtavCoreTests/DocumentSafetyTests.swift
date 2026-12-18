import Foundation
import XCTest
#if canImport(AppKit)
import AppKit
#endif
@testable import KtavCore

final class DocumentSafetyTests: XCTestCase {
    private func archive(_ text: String = "שלום") -> Data {
        var writer = ZipWriter(compress: false)
        writer.add("word/document.xml", string: text)
        return writer.finalize()
    }

    private func replace32(_ data: inout Data, at offset: Int, with value: UInt32) {
        for i in 0..<4 { data[offset + i] = UInt8(truncatingIfNeeded: value >> (i * 8)) }
    }

    private func centralOffset(_ data: Data) -> Int {
        Int(data[data.count - 6]) | Int(data[data.count - 5]) << 8 |
        Int(data[data.count - 4]) << 16 | Int(data[data.count - 3]) << 24
    }

    func testStoredEntryIntegrity() throws {
        let original = archive()
        XCTAssertEqual(ZipReader(data: original)?.contents(of: "word/document.xml"), Data("שלום".utf8))
        var corrupt = original
        corrupt[30 + "word/document.xml".utf8.count] ^= 1
        XCTAssertNil(ZipReader(data: corrupt)?.contents(of: "word/document.xml"))
    }

    func testMismatchedUncompressedSize() {
        var data = archive()
        replace32(&data, at: centralOffset(data) + 24, with: 1)
        XCTAssertNil(ZipReader(data: data)?.contents(of: "word/document.xml"))
    }

    func testUnreasonableFontMetadata() {
        for value in ["nan", "inf", "-1", "0", "999999999999999999999999999"] {
            let xml = "<w:docDefaults><w:sz w:val=\"\(value)\"/></w:docDefaults>"
            XCTAssertNil(DocxInspector.defaultFont(inStyles: xml).size, value)
        }
        XCTAssertEqual(DocxInspector.defaultFont(inStyles: "<w:docDefaults><w:sz w:val=\"24\"/></w:docDefaults>").size, 12)
    }
}

extension DocumentSafetyTests {
    func testRejectsDuplicateNamesAndTraversal() {
        var duplicate = ZipWriter(compress: false)
        duplicate.add("word/document.xml", string: "first")
        duplicate.add("word/document.xml", string: "second")
        XCTAssertNil(ZipReader(data: duplicate.finalize()))
        for name in ["../outside", "word/../outside", "/outside", "word\\outside"] {
            var archive = ZipWriter(compress: false)
            archive.add(name, string: "test")
            XCTAssertNil(ZipReader(data: archive.finalize()), name)
        }
    }

    func testRejectsTruncatedAndInconsistentHeaders() {
        let original = archive()
        for length in 0..<original.count {
            XCTAssertNil(ZipReader(data: original.prefix(length)), "prefix \(length)")
        }
        var data = original
        replace32(&data, at: centralOffset(data) + 42, with: UInt32.max)
        XCTAssertNil(ZipReader(data: data))
        data = original
        data[30] = 0x78 // local name differs from central name
        XCTAssertNil(ZipReader(data: data))
        data = original
        data[centralOffset(data) + 8] |= 1 // encrypted
        XCTAssertNil(ZipReader(data: data))
    }

    func testAcceptsStreamingDataDescriptor() throws {
        var data = archive()
        let cd = centralOffset(data)
        let crc = CRC32.checksum(Data("שלום".utf8))
        let size = UInt32("שלום".utf8.count)
        data[6] |= 8
        for offset in [14, 18, 22] { replace32(&data, at: offset, with: 0) }
        data[cd + 8] |= 8
        var descriptor = Data()
        descriptor.append(le32: 0x0807_4B50)
        descriptor.append(le32: crc)
        descriptor.append(le32: size)
        descriptor.append(le32: size)
        data.insert(contentsOf: descriptor, at: cd)
        replace32(&data, at: data.count - 6, with: UInt32(cd + descriptor.count))
        let reader = try XCTUnwrap(ZipReader(data: data))
        XCTAssertTrue(reader.validateAllEntries())
        XCTAssertEqual(reader.contents(of: "word/document.xml"), Data("שלום".utf8))
        data[cd + 4] ^= 1
        XCTAssertNil(ZipReader(data: data))
    }

    #if canImport(Compression)
    func testDeflateBoundedOutputAndSizeLimit() throws {
        let text = String(repeating: "שלום Hello ", count: 2048)
        var writer = ZipWriter()
        writer.add("word/document.xml", string: text)
        let original = writer.finalize()
        let reader = try XCTUnwrap(ZipReader(data: original))
        XCTAssertEqual(reader.entries["word/document.xml"]?.method, 8)
        XCTAssertEqual(reader.contents(of: "word/document.xml"), Data(text.utf8))
        XCTAssertTrue(reader.validateAllEntries())
        var data = original
        // Both headers agree, but the compressed stream actually expands much further.
        replace32(&data, at: 22, with: 8)
        replace32(&data, at: centralOffset(data) + 24, with: 8)
        XCTAssertFalse(try XCTUnwrap(ZipReader(data: data)).validateAllEntries())
        let oversized = UInt32(ZipReader.maximumEntrySize + 1)
        replace32(&data, at: 22, with: oversized)
        replace32(&data, at: centralOffset(data) + 24, with: oversized)
        XCTAssertNil(ZipReader(data: data))
    }
    #endif

    func testMetadataWithExtremePageNumbers() throws {
        var settings = HeaderFooterSettings()
        settings.headerText = "עמוד {page}"
        settings.startNumber = .max
        settings.footerAlignment = .min
        XCTAssertEqual(settings.validatedForDocument.startNumber, 1_000_000)
        XCTAssertEqual(settings.validatedForDocument.footerAlignment, 0)
        XCTAssertTrue(settings.slots(header: true, pageIndex: 5, pageCount: 10)[1].contains("1000005"))
        var writer = ZipWriter(compress: false)
        writer.add("word/document.xml", string: "<w:document/>")
        let json = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        writer.add("docProps/custom.xml", string: "<Properties><property name=\"\(DocxWriter.headerFooterProperty)\"><lpwstr>\(json)</lpwstr></property></Properties>")
        XCTAssertEqual(DocxInspector.inspect(writer.finalize())?.headerFooter?.startNumber, 1_000_000)
    }

    func testWriterNumericConversionsAreBounded() {
        XCTAssertEqual(DocxWriter.tw(.infinity), 0)
        XCTAssertEqual(DocxWriter.halfPoints(.nan), 24)
        XCTAssertEqual(DocxWriter.emu(.greatestFiniteMagnitude), 1)
        XCTAssertEqual(DocxWriter.tw(72), 1440)
    }

    func testPropertiesIgnoreMalformedXMLAndDTD() {
        XCTAssertNil(PropertiesParser.parse(Data("<Properties><Application>Ktav</Application>".utf8)).application)
        let xml = "<!DOCTYPE Properties [<!ENTITY name 'Ktav'>]><Properties><Application>&name;</Application></Properties>"
        XCTAssertNil(PropertiesParser.parse(Data(xml.utf8)).application)
        XCTAssertNil(PropertiesParser.parse(Data(xml.utf16LittleEndianBytes)).application)
        XCTAssertEqual(PropertiesParser.parse(Data("<Properties><Application>Ktav</Application></Properties>".utf8)).application, "Ktav")
    }

    #if canImport(Compression)
    func testBundledExampleArchive() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let example = root.appendingPathComponent("Examples/Welcome to Ktav - ברוכים הבאים.docx")
        let data = try Data(contentsOf: example)
        let reader = try XCTUnwrap(ZipReader(data: data))
        XCTAssertTrue(reader.validateAllEntries())
        XCTAssertNotNil(DocxInspector.inspect(reader))
        #if canImport(AppKit)
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: NSAttributedString.DocumentType.officeOpenXML]
        let oldImport = try NSAttributedString(url: example, options: options, documentAttributes: nil)
        let safeImport = try NSAttributedString(data: data, options: options, documentAttributes: nil)
        XCTAssertGreaterThan(safeImport.length, 0)
        XCTAssertEqual(safeImport.string, oldImport.string)
        #endif
    }
    #endif

    #if canImport(AppKit)
    func testAppKitGeneratedOpenDocumentRoundTrip() throws {
        let source = NSAttributedString(string: "שלום עולם — Hello world", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        let type = NSAttributedString.DocumentType.openDocument
        let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: type])
        let archive = try XCTUnwrap(ZipReader(data: data))
        XCTAssertTrue(archive.validateAllEntries())
        let loaded = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil)
        XCTAssertEqual(loaded.string.trimmingCharacters(in: .whitespacesAndNewlines), source.string)
    }
    #endif
}

private extension String {
    var utf16LittleEndianBytes: Data { data(using: .utf16LittleEndian)! }
}
