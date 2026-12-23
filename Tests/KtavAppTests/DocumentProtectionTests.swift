import AppKit
import KtavCore
import XCTest
@testable import Ktav

/// Opening damaged or hostile files, and asking before a file is overwritten with less than it had.
@MainActor
final class DocumentProtectionTests: XCTestCase {

    private var directory: URL!
    private var opened: [KtavDocument] = []
    private static let docx = "org.openxmlformats.wordprocessingml.document"
    private static let odt = "org.oasis-open.opendocument.text"

    override func setUp() async throws {
        _ = NSApplication.shared
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ktav-protection-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for d in opened { d.updateChangeCount(.changeCleared); d.close() }
        opened = []
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Files

    private func docxData(application: String, body: String = "<w:p><w:r><w:t>Text</w:t></w:r></w:p>",
                          picture: Data? = nil, custom: String? = nil,
                          parts: [(kind: String, xml: String)] = []) -> Data {
        let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        var zip = ZipWriter(compress: false)
        zip.add("[Content_Types].xml", string: "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>")
        zip.add("_rels/.rels", string: "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(office)/officeDocument\" Target=\"word/document.xml\"/></Relationships>")
        zip.add("docProps/app.xml", string: "<Properties><Application>\(application)</Application></Properties>")
        if let custom {
            zip.add("docProps/custom.xml", string: "<Properties><property name=\"\(DocxWriter.headerFooterProperty)\"><lpwstr>\(custom)</lpwstr></property></Properties>")
        }
        var body = body
        if let picture {
            zip.add("word/media/image1.png", data: picture)
            zip.add("word/_rels/document.xml.rels", string: "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId7\" Type=\"\(office)/image\" Target=\"media/image1.png\"/></Relationships>")
            body += "<w:p><w:r><w:drawing><wp:inline xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\"><wp:extent cx=\"127000\" cy=\"127000\"/><a:graphic xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:blipFill><a:blip xmlns:r=\"\(office)\" r:embed=\"rId7\"/></pic:blipFill></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"
        }
        if !parts.isEmpty {
            // Headers, footers and notes, related as rIdP0, rIdP1 …
            for (i, part) in parts.enumerated() { zip.add("word/part\(i).xml", string: part.xml) }
            zip.add("word/_rels/document.xml.rels", string: "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + parts.enumerated().map {
                "<Relationship Id=\"rIdP\($0.offset)\" Type=\"\(office)/\($0.element.kind)\" Target=\"part\($0.offset).xml\"/>"
            }.joined() + "</Relationships>")
        }
        zip.add("word/document.xml", string: "<w:document xmlns:w=\"\(w)\"><w:body>\(body)</w:body></w:document>")
        return zip.finalize()
    }

    private static let trackedBody = "<w:p><w:ins w:id=\"1\" w:author=\"A\"><w:r><w:t>new</w:t></w:r></w:ins></w:p>"

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func open(_ url: URL, _ type: String) throws -> KtavDocument {
        let d = try KtavDocument(contentsOf: url, ofType: type)
        opened.append(d)
        return d
    }

    @discardableResult
    private func save(_ doc: KtavDocument, to url: URL, type: String = "org.openxmlformats.wordprocessingml.document",
                      _ op: NSDocument.SaveOperationType) -> Error? {
        var result: Result<Void, Error>?
        doc.save(to: url, ofType: type, for: op) { result = $0.map { .failure($0) } ?? .success(()) }
        let deadline = Date().addingTimeInterval(30)
        while result == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertNotNil(result, "save didn't finish")
        if case .failure(let e)? = result { return e }
        return nil
    }

    private func chooseOverwrite(_ doc: KtavDocument) throws {
        let error = try XCTUnwrap(doc.lossyEditError(context: .edit))
        let attempter = try XCTUnwrap(error.userInfo[NSRecoveryAttempterErrorKey] as? LossyEditRecoveryAttempter)
        XCTAssertTrue(attempter.attemptRecovery(fromError: error, optionIndex: 2))
    }

    // MARK: Asking before overwriting

    /// The application a file names is no proof: what counts is what Ktav can't keep.
    func testProtectionDependsOnContentNotOnTheApplicationName() throws {
        for application in ["Ktav", "Ktavist", "Microsoft Office Word"] {
            let plain = try open(file("plain-\(application).docx", docxData(application: application)), Self.docx)
            XCTAssertFalse(plain.isForeignFile, "an ordinary file (\(application)) saves without asking")
            XCTAssertNoThrow(try plain.checkAutosavingSafety())
            let tracked = try open(file("tracked-\(application).docx", docxData(application: application, body: Self.trackedBody)), Self.docx)
            XCTAssertTrue(tracked.isForeignFile, application)
            XCTAssertThrowsError(try tracked.checkAutosavingSafety(), application) {
                XCTAssertTrue(($0 as NSError).localizedRecoverySuggestion?.contains(L("tracked changes")) == true)
            }
        }
    }

    /// Save, Save As and Export onto the file itself, and an autosave: none replaces it unasked,
    /// also through a link or another spelling of its name.
    func testEveryWayOfOverwritingAsks() throws {
        let original = docxData(application: "Ktav", body: Self.trackedBody)
        let url = try file("Tracked.docx", original)
        let link = directory.appendingPathComponent("link.docx")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        var targets = [url, link]
        let otherCase = directory.appendingPathComponent("tracked.DOCX")
        if FileManager.default.fileExists(atPath: otherCase.path) { targets.append(otherCase) }
        let doc = try open(url, Self.docx)
        for target in targets {
            for op in [NSDocument.SaveOperationType.saveOperation, .saveAsOperation, .saveToOperation, .autosaveInPlaceOperation] {
                let error = save(doc, to: target, op) as NSError?
                XCTAssertEqual(error?.domain, KtavDocument.errorDomain, "\(target.lastPathComponent) \(op.rawValue)")
                XCTAssertEqual(try Data(contentsOf: url), original)
                XCTAssertTrue(doc.isForeignFile)
            }
        }
        // Elsewhere is fine, and a copy doesn't make the original Ktav's.
        XCTAssertNil(save(doc, to: directory.appendingPathComponent("copy.docx"), .saveToOperation))
        XCTAssertTrue(doc.isForeignFile)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    /// Only a save that succeeded ends the protection.
    func testFailedSaveKeepsTheProtection() throws {
        let url = try file("tracked.docx", docxData(application: "Microsoft Office Word", body: Self.trackedBody))
        let doc = try open(url, Self.docx)
        XCTAssertNotNil(save(doc, to: directory.appendingPathComponent("missing/folder/a.docx"), .saveAsOperation))
        XCTAssertTrue(doc.isForeignFile, "protection dropped though nothing was saved")
        XCTAssertNotNil(doc.lossyEditError(context: .save))
        try chooseOverwrite(doc)
        XCTAssertNil(save(doc, to: url, .saveOperation))
        XCTAssertFalse(doc.isForeignFile)
        // Ktav's own output never asks.
        XCTAssertFalse(try open(url, Self.docx).isForeignFile)
    }

    /// Whatever made Ktav ask is gone from the file it writes: the next opening doesn't ask again.
    func testAFileKtavSavedNeverAsks() throws {
        let change = "w:id=\"1\" w:author=\"A\" w:date=\"2024-01-01T00:00:00Z\""
        let run = "<w:r><w:t>text</w:t></w:r>"
        let m = "xmlns:m=\"http://schemas.openxmlformats.org/officeDocument/2006/math\""
        let v = "xmlns:v=\"urn:schemas-microsoft-com:vml\""
        let sectionChange = "<w:sectPrChange \(change)><w:sectPr/></w:sectPrChange>"
        let bodies: [String: String] = [
            "insertion": Self.trackedBody,
            "deletion": "<w:p>\(run)<w:del \(change)><w:r><w:delText>old</w:delText></w:r></w:del></w:p>",
            "run change": "<w:p><w:r><w:rPr><w:b/><w:rPrChange \(change)><w:rPr/></w:rPrChange></w:rPr><w:t>a</w:t></w:r></w:p>",
            "mark change": "<w:p><w:pPr><w:rPr><w:ins \(change)/><w:rPrChange \(change)><w:rPr/></w:rPrChange></w:rPr></w:pPr>\(run)</w:p>",
            "paragraph change": "<w:p><w:pPr><w:jc w:val=\"center\"/><w:pPrChange \(change)><w:pPr/></w:pPrChange></w:pPr>\(run)</w:p>",
            "section changes": "<w:p><w:pPr><w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/>\(sectionChange)</w:sectPr></w:pPr>\(run)</w:p><w:p>\(run)</w:p><w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/>\(sectionChange)</w:sectPr>",
            "table changes": "<w:tbl><w:tblPr><w:tblW w:w=\"0\" w:type=\"auto\"/><w:tblPrChange \(change)><w:tblPr/></w:tblPrChange></w:tblPr><w:tblGrid><w:gridCol w:w=\"3000\"/><w:tblGridChange w:id=\"2\"><w:tblGrid/></w:tblGridChange></w:tblGrid><w:tr><w:trPr><w:cantSplit/><w:ins \(change)/><w:trPrChange \(change)><w:trPr/></w:trPrChange></w:trPr><w:tc><w:tcPr><w:tcW w:w=\"3000\" w:type=\"dxa\"/><w:tcPrChange \(change)><w:tcPr/></w:tcPrChange></w:tcPr><w:p>\(run)</w:p></w:tc></w:tr></w:tbl><w:p>\(run)</w:p>",
            "comment": "<w:p><w:commentRangeStart w:id=\"0\"/>\(run)<w:commentRangeEnd w:id=\"0\"/><w:r><w:commentReference w:id=\"0\"/></w:r></w:p>",
            "equation": "<w:p>\(run)<m:oMath \(m)><m:r><m:t>x</m:t></m:r></m:oMath></w:p>",
            "text box": "<w:p>\(run)<w:r><w:pict \(v)><v:shape><v:textbox><w:txbxContent><w:p>\(run)</w:p></w:txbxContent></v:textbox></v:shape></w:pict></w:r></w:p>",
        ]
        let draw = "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        func drawing(_ content: String) -> String {
            "<w:p>\(run)<w:r><w:drawing><wp:inline \(draw)><wp:extent cx=\"127000\" cy=\"127000\"/><a:graphic><a:graphicData>\(content)</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"
        }
        let w = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
        let textBox = "<w:p>\(run)<w:r><w:pict \(v)><v:shape><v:textbox><w:txbxContent><w:p>\(run)</w:p></w:txbxContent></v:textbox></v:shape></w:pict></w:r></w:p>"
        typealias Part = (kind: String, xml: String)
        var files: [(name: String, body: String, parts: [Part])] = bodies.sorted { $0.key < $1.key }.map { ($0.key, $0.value, []) }
        files += [
            ("chart", drawing("<c:chart xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"/>"), []),
            ("shape", drawing("<wps:wsp xmlns:wps=\"http://schemas.microsoft.com/office/word/2010/wordprocessingShape\"><wps:spPr/></wps:wsp>"), []),
            ("old shape", "<w:p>\(run)<w:r><w:pict \(v)><v:rect style=\"width:10pt;height:10pt\"/></w:pict></w:r></w:p>", []),
            ("object", "<w:p>\(run)<w:r><w:object><o:OLEObject xmlns:o=\"urn:schemas-microsoft-com:office:office\" Type=\"Embed\" ProgID=\"Excel.Sheet.12\"/></w:object></w:r></w:p>", []),
        ]
        for (what, content) in [("insertion", Self.trackedBody), ("text box", textBox)] {
            for kind in ["header", "footer"] {
                files.append(("\(what) in a \(kind)",
                              "<w:p>\(run)</w:p><w:sectPr \(w)><w:\(kind)Reference w:type=\"default\" r:id=\"rIdP0\"/><w:pgSz w:w=\"11906\" w:h=\"16838\"/></w:sectPr>",
                              [(kind, "<w:\(kind == "header" ? "hdr" : "ftr") \(w)>\(content)</w:\(kind == "header" ? "hdr" : "ftr")>")]))
            }
            files.append(("\(what) in a footnote",
                          "<w:p>\(run)<w:r><w:footnoteReference w:id=\"2\"/></w:r></w:p>",
                          [("footnotes", "<w:footnotes \(w)><w:footnote w:id=\"2\">\(content)</w:footnote></w:footnotes>")]))
        }
        for (name, body, parts) in files {
            let url = try file("\(name).docx", docxData(application: "Microsoft Office Word", body: body, parts: parts))
            let doc = try open(url, Self.docx)
            XCTAssertTrue(doc.isForeignFile, name)
            if doc.isForeignFile { try chooseOverwrite(doc) }
            XCTAssertNil(save(doc, to: url, .saveOperation), name)
            let again = try open(url, Self.docx)
            XCTAssertFalse(again.isForeignFile, "\(name): \(again.lossyEditError(context: .edit)?.localizedRecoverySuggestion ?? "")")
        }
    }

    func testSaveAsElsewhereEndsTheProtection() throws {
        let doc = try open(file("tracked.docx", docxData(application: "Word", body: Self.trackedBody)), Self.docx)
        let copy = directory.appendingPathComponent("mine.docx")
        XCTAssertNil(save(doc, to: copy, .saveAsOperation))
        XCTAssertFalse(doc.isForeignFile)
        XCTAssertNil(save(doc, to: copy, .saveOperation))
    }

    // MARK: Damaged and hostile files

    /// A damaged picture doesn't keep the text from opening, but saving would lose the picture.
    func testDamagedPictureOpensButAsks() throws {
        let picture = SaveAndReopenTests.makePNG(width: 8, height: 8)
        var data = docxData(application: "Ktav", picture: picture)
        XCTAssertFalse(try open(file("sound.docx", data), Self.docx).isForeignFile)
        let at = try XCTUnwrap(data.range(of: picture))
        data[at.upperBound - 20] ^= 0xFF
        let doc = try open(file("damaged.docx", data), Self.docx)
        XCTAssertTrue(doc.textStorage.string.contains("Text"))
        XCTAssertTrue(doc.isForeignFile)
        XCTAssertThrowsError(try doc.checkAutosavingSafety()) {
            XCTAssertTrue(($0 as NSError).localizedRecoverySuggestion?
                .contains(L("Part of this document is damaged and could not be read.")) == true)
        }
    }

    /// An archive that Ktav refuses isn't handed to Apple's importer instead.
    func testRefusedArchivesDoNotOpen() throws {
        var encrypted = docxData(application: "Word")
        encrypted[6] |= 1
        XCTAssertThrowsError(try open(file("encrypted.docx", encrypted), Self.docx)) {
            XCTAssertEqual(($0 as NSError).code, NSFileReadCorruptFileError)
        }
        // The text itself is damaged: neither reader gets it.
        var damaged = docxData(application: "Word")
        let text = try XCTUnwrap(damaged.range(of: Data(">Text<".utf8)))
        damaged[text.lowerBound + 1] = 0x58
        XCTAssertThrowsError(try open(file("damaged-text.docx", damaged), Self.docx)) {
            XCTAssertEqual(($0 as NSError).code, NSFileReadCorruptFileError)
        }
        XCTAssertThrowsError(try open(file("truncated.docx", docxData(application: "Word").dropLast(30)), Self.docx))
    }

    func testOpenDocumentIsCheckedBeforeAppKitReadsIt() throws {
        let source = NSAttributedString(string: "שלום עולם — Hello world", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        var data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.openDocument])
        let url = try file("a.odt", data)
        let doc = try open(url, Self.odt)
        XCTAssertEqual(doc.textStorage.string.trimmingCharacters(in: .whitespacesAndNewlines), source.string)
        XCTAssertTrue(doc.isForeignFile, "not written by Ktav")
        XCTAssertNotNil(save(doc, to: url, type: Self.odt, .saveOperation))
        try chooseOverwrite(doc)
        XCTAssertNil(save(doc, to: url, type: Self.odt, .saveOperation))
        let again = try open(url, Self.odt)
        XCTAssertFalse(again.isForeignFile)
        XCTAssertEqual(again.textStorage.string.trimmingCharacters(in: .whitespacesAndNewlines), source.string)

        // One wrong byte in the first entry's data.
        let nameLength = Int(data[26]) | Int(data[27]) << 8, extraLength = Int(data[28]) | Int(data[29]) << 8
        data[30 + nameLength + extraLength + 3] ^= 0xFF
        XCTAssertThrowsError(try open(file("damaged.odt", data), Self.odt)) {
            XCTAssertEqual(($0 as NSError).code, NSFileReadCorruptFileError)
        }
    }

    func testUnreadableArchiveNeverReplacesAFile() {
        let url = directory.appendingPathComponent("x.docx")
        XCTAssertThrowsError(try KtavDocument.checkWritableArchive(Data("PK".utf8), url: url))
        XCTAssertNoThrow(try KtavDocument.checkWritableArchive(DocxWriter().write(DocModel()), url: url))
    }

    // MARK: Settings from files

    func testHostileHeaderFooterSettings() throws {
        var settings = HeaderFooterSettings()
        settings.footerText = "{page}"
        settings.startNumber = .max
        settings.footerAlignment = .min
        let json = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        let url = try file("custom.docx", docxData(application: "Ktav", custom: json))
        let doc = try open(url, Self.docx)
        doc.makeWindowControllers()
        XCTAssertEqual(doc.headerFooterContent.options.pageNumberStart, 32_767)

        // The extended attribute.
        let rtf = try file("a.rtf", Data("{\\rtf1 x}".utf8))
        HeaderFooterStore.save(settings, to: rtf)
        XCTAssertEqual(HeaderFooterStore.load(from: rtf)?.startNumber, 1_000_000)
        XCTAssertEqual(HeaderFooterStore.load(from: rtf)?.footerAlignment, 0)
    }
}
