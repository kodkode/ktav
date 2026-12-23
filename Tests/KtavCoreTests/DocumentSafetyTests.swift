import Foundation
import XCTest
#if canImport(AppKit)
import AppKit
#endif
@testable import KtavCore

/// Damaged, hostile and unusual archives and metadata (ported from Ktav 1.0's hardening, with
/// Ktav 2.0's tolerance for files by real producers).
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
        for value in ["nan", "inf", "-1", "0"] {
            let xml = "<w:docDefaults><w:sz w:val=\"\(value)\"/></w:docDefaults>"
            XCTAssertNil(DocxInspector.defaultFont(inStyles: xml).size, value)
        }
        // An absurd but real number is clamped to Word's largest size (1.0 ignored it); see also
        // testInspectorDefaultFontSizeIsAUsableNumber.
        XCTAssertEqual(DocxInspector.defaultFont(inStyles: "<w:docDefaults><w:sz w:val=\"999999999999999999999999999\"/></w:docDefaults>").size, 1638)
        XCTAssertEqual(DocxInspector.defaultFont(inStyles: "<w:docDefaults><w:sz w:val=\"24\"/></w:docDefaults>").size, 12)
    }
}

extension DocumentSafetyTests {
    func testRejectsDuplicateNamesAndTraversal() {
        var duplicate = ZipWriter(compress: false)
        duplicate.add("word/document.xml", string: "first")
        duplicate.add("word/document.xml", string: "second")
        XCTAssertNil(ZipReader(data: duplicate.finalize()))
        // The same part twice under two spellings.
        duplicate = ZipWriter(compress: false)
        duplicate.add("word/document.xml", string: "first")
        duplicate.add("word\\document.xml", string: "second")
        XCTAssertNil(ZipReader(data: duplicate.finalize()))
        // (1.0 refused every backslash. "word\\document.xml" is harmless and real, so 2.0 opens it:
        // testHarmlessBackslashNames.)
        for name in ["../outside", "word/../outside", "/outside", "..\\outside", "word\\..\\outside", "word/..\\outside",
                     "\\outside", "C:\\outside", "c:/outside", "word/./document.xml", "a\0b"] {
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
        // 2.0 never writes a picture smaller than a point (1.0: 1 EMU).
        XCTAssertEqual(DocxWriter.emu(.greatestFiniteMagnitude), 12700)
        XCTAssertEqual(PageGeometry.twips(.nan), 0)
        XCTAssertEqual(PageGeometry.twips(.greatestFiniteMagnitude), 0)
        XCTAssertEqual(DocxWriter.tw(72), 1440)
    }

    func testHarmlessBackslashNames() throws {
        var writer = ZipWriter(compress: false)
        writer.add("word\\document.xml", string: "x")
        writer.add("word\\media\\image1.png", string: "y")
        let zip = try XCTUnwrap(ZipReader(data: writer.finalize()))
        XCTAssertTrue(zip.validateAllEntries())
        let package = DocxPackage(zip: zip)
        XCTAssertEqual(package.data("word/document.xml"), Data("x".utf8))
        XCTAssertEqual(package.data("word/media/image1.png"), Data("y".utf8))
    }

    func testRejectsMultiDiskSymlinksLimitsAndOverlaps() throws {
        let original = archive()
        let cd = centralOffset(original)
        var data = original
        data[data.count - 18] = 1              // this is disk 1
        XCTAssertNil(ZipReader(data: data))
        data = original
        data[cd + 34] = 1                      // the entry starts on another disk
        XCTAssertNil(ZipReader(data: data))
        data = original
        replace32(&data, at: cd + 38, with: 0xA1FF_0000)   // S_IFLNK
        XCTAssertNil(ZipReader(data: data))
        data = original
        data[data.count - 12] = 2              // two entries stated on this disk, one in all
        XCTAssertNil(ZipReader(data: data))

        var many = ZipWriter(compress: false)
        for i in 0...ZipReader.maximumEntryCount { many.add("\(i)", data: Data()) }
        XCTAssertNil(ZipReader(data: many.finalize()))

        // Entries that share bytes (how "zip bombs" repeat one payload): "b" starts inside "a".
        var inner = ZipWriter(compress: false)
        inner.add("b", string: "two")
        let innerData = inner.finalize()
        var outer = ZipWriter(compress: false)
        outer.add("a", data: innerData.prefix(centralOffset(innerData)))
        outer.add("b", string: "two")
        data = outer.finalize()
        XCTAssertEqual(ZipReader(data: data)?.contents(of: "b"), Data("two".utf8))
        let second = centralOffset(data) + 47
        XCTAssertEqual(data[second + 46], 0x62)
        replace32(&data, at: second + 42, with: 31)
        XCTAssertNil(ZipReader(data: data))
    }

    /// Damage inside one entry: the rest of the document stays readable, and the reader remembers
    /// what it couldn't read (so that saving asks first).
    func testDamagedEntriesAreRemembered() throws {
        var writer = ZipWriter(compress: false)
        writer.add("word/document.xml", string: "text")
        writer.add("word/media/image1.png", string: "picture")
        var data = writer.finalize()
        let picture = try XCTUnwrap(data.range(of: Data("picture".utf8)))
        data[picture.lowerBound] ^= 0xFF
        let zip = try XCTUnwrap(ZipReader(data: data))
        XCTAssertEqual(zip.contents(of: "word/document.xml"), Data("text".utf8))
        XCTAssertNil(zip.contents(of: "missing"))
        XCTAssertEqual(zip.damagedEntries, [])
        XCTAssertNil(zip.contents(of: "word/media/image1.png"))
        XCTAssertEqual(zip.damagedEntries, ["word/media/image1.png"])
        XCTAssertFalse(zip.validateAllEntries())
    }

    /// Padding between entries and bytes after the archive are harmless; a local entry that the
    /// directory doesn't list never reaches another parser.
    func testUnusedBytesAndUnlistedEntries() throws {
        let original = archive()
        let cd = centralOffset(original)
        func inserting(_ gap: Data) -> Data {
            var data = original
            data.insert(contentsOf: gap, at: cd)
            replace32(&data, at: data.count - 6, with: UInt32(cd + gap.count))
            return data
        }
        let padded = try XCTUnwrap(ZipReader(data: inserting(Data(count: 100))))
        XCTAssertTrue(padded.validateAllEntries())
        let hiding = try XCTUnwrap(ZipReader(data: inserting(original.prefix(cd))))
        XCTAssertEqual(hiding.contents(of: "word/document.xml"), Data("שלום".utf8))
        XCTAssertFalse(hiding.validateAllEntries())
        XCTAssertTrue(try XCTUnwrap(ZipReader(data: original + Data(count: 7))).validateAllEntries())
    }

    /// Streaming writers with 64-bit sizes (a ZIP64 field in the local header and a long
    /// descriptor) and without the descriptor's signature.
    func testAcceptsOtherDataDescriptors() throws {
        let original = archive()
        let cd = centralOffset(original)
        let payload = Data("שלום".utf8)
        for (signature, wide) in [(false, false), (true, true), (false, true)] {
            var data = original
            data[6] |= 8
            data[cd + 8] |= 8
            for offset in [14, 18, 22] { replace32(&data, at: offset, with: 0) }
            var d = Data()
            if signature { d.append(le32: 0x0807_4B50) }
            d.append(le32: CRC32.checksum(payload))
            for _ in 0..<2 {
                d.append(le32: UInt32(payload.count))
                if wide { d.append(le32: 0) }
            }
            data.insert(contentsOf: d, at: cd)
            replace32(&data, at: data.count - 6, with: UInt32(cd + d.count))
            XCTAssertEqual(ZipReader(data: data)?.contents(of: "word/document.xml"), payload, "\(signature) \(wide)")
        }
    }

    /// No entities anywhere in a package: "billion laughs" and external files stay out.
    func testDocumentTypeIsRefused() throws {
        let bomb = "<?xml version=\"1.0\"?><!-- <a> --> <!DOCTYPE a [<!ENTITY x 'y'><!ENTITY z '&x;&x;&x;'>]><a>&z;</a>"
        XCTAssertNil(XMLDOMBuilder.parse(Data(bomb.utf8)))
        XCTAssertNil(XMLDOMBuilder.parse(Data(bomb.utf16LittleEndianBytes)))
        XCTAssertNil(XMLDOMBuilder.parse(try XCTUnwrap(bomb.data(using: .utf16BigEndian))))
        XCTAssertNil(XMLDOMBuilder.parse(try XCTUnwrap(bomb.data(using: .utf16))))
        XCTAssertNil(XMLDOMBuilder.parse(try XCTUnwrap(bomb.data(using: .utf32BigEndian))))
        // An invalid byte doesn't hide it.
        XCTAssertNil(XMLDOMBuilder.parse(Data([0x3C, 0x21, 0x2D, 0x2D, 0xFF, 0x2D, 0x2D, 0x3E]) + Data("<!DOCTYPE a><a/>".utf8)))
        // Nor is the word in text one.
        let text = "<?xml version=\"1.0\"?><!-- <!DOCTYPE --><a>&lt;!DOCTYPE<![CDATA[<!DOCTYPE]]></a>"
        XCTAssertEqual(XMLDOMBuilder.parse(Data(text.utf8))?.text, "<!DOCTYPE<!DOCTYPE")
        XCTAssertEqual(XMLDOMBuilder.parse(Data(text.utf16LittleEndianBytes))?.text, "<!DOCTYPE<!DOCTYPE")
    }

    func testOnlyKtavsOwnNameCounts() {
        func info(_ application: String) -> DocxInfo? {
            var writer = ZipWriter(compress: false)
            writer.add("word/document.xml", string: "<w:document/>")
            writer.add("docProps/app.xml", string: "<Properties><Application>\(application)</Application></Properties>")
            return DocxInspector.inspect(writer.finalize())
        }
        XCTAssertEqual(info("Ktav")?.writtenByKtav, true)
        XCTAssertEqual(info("Ktavist")?.writtenByKtav, false)
        XCTAssertEqual(info("Ktav Pro 9")?.writtenByKtav, false)
    }

    func testPropertiesIgnoreOversizedParts() {
        let xml = "<Properties><Application>Ktav</Application>" + String(repeating: " ", count: PropertiesParser.maximumSize) + "</Properties>"
        XCTAssertNil(PropertiesParser.parse(Data(xml.utf8)).application)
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
        XCTAssertNotNil(DocxInspector.inspect(zip: reader))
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
