import XCTest
@testable import KtavCore

/// Regression tests for defects found in an audit of the .docx reader, the ZIP reader and the
/// inspector: unterminated fields, parts found by fixed names, unbounded decompression,
/// percentage-positioned pictures, slow bookmark handling and lenient value parsing.
final class ReaderAuditFixTests: XCTestCase {

    typealias F = DocxFixture

    private static func fldChar(_ type: String) -> String { "<w:r><w:fldChar w:fldCharType=\"\(type)\"/></w:r>" }
    private static func instr(_ text: String) -> String { "<w:r><w:instrText xml:space=\"preserve\">\(text)</w:instrText></w:r>" }
    private static func text(_ text: String) -> String { "<w:r><w:t xml:space=\"preserve\">\(text)</w:t></w:r>" }

    private static func fields(_ p: DocParagraph) -> [DocField] {
        p.runs.compactMap { if case .field(let f) = $0.content { return f } else { return nil } }
    }

    /// "text[instruction]" of each run ("-" = not part of a kept field).
    private static func marks(_ p: DocParagraph) -> [String] {
        p.runs.map { "\($0.text ?? "?")[\($0.complexField?.instruction.trimmingCharacters(in: .whitespaces) ?? "-")]" }
    }

    // MARK: Unterminated page-number fields

    func testUnterminatedPageFieldDoesNotSwallowTheStory() throws {
        let field = "<w:p>" + Self.text("Page ") + Self.fldChar("begin") + Self.instr(" PAGE ") + Self.fldChar("separate")
            + Self.text("1") + "</w:p>"
        let table = "<w:tbl><w:tr><w:tc><w:p>" + Self.text("cell") + "</w:p></w:tc></w:tr></w:tbl>"
        let m = try F(body: F.paragraph("before") + field + F.paragraph("after one") + table + F.paragraph("after two") + F.sectPr).read()
        XCTAssertEqual(m.blocks.plainText, ["before", "Page 1", "after one", "after two"])
        XCTAssertEqual(Self.fields(m.paragraphs[1]).map(\.kind), [.page], "the field is closed with its paragraph")
        XCTAssertEqual(m.tables.first?.cells.first?.paragraphs.first?.plainText, "cell")
    }

    func testPageFieldWhoseEndIsTrackedDeleted() throws {
        let field = "<w:p>" + Self.fldChar("begin") + Self.instr(" NUMPAGES ") + Self.fldChar("separate") + Self.text("7")
            + "<w:del w:id=\"1\" w:author=\"A\">" + Self.fldChar("end") + "</w:del></w:p>"
        let m = try F(body: field + F.paragraph("next") + F.paragraph("last") + F.sectPr).read()
        XCTAssertEqual(m.blocks.plainText, ["7", "next", "last"])
        XCTAssertEqual(Self.fields(m.paragraphs[0]), [DocField(kind: .numPages, result: "7")])
    }

    func testUnterminatedPageFieldAtStoryEnd() throws {
        // The last paragraph of the body and of a header: the field itself is kept.
        let open = Self.fldChar("begin") + Self.instr(" PAGE ") + Self.fldChar("separate") + Self.text("3")
        var f = F(body: F.paragraph("text") + "<w:p>" + open + "</w:p>"
            + "<w:sectPr><w:headerReference w:type=\"default\" r:id=\"rId9\"/></w:sectPr>")
        f.parts = ["word/header1.xml": "<w:hdr \(F.ns)><w:p>" + Self.text("p. ") + open + "</w:p></w:hdr>"]
        f.rels = [("rId9", "header", "header1.xml", false)]
        let m = try f.read()
        XCTAssertEqual(Self.fields(try XCTUnwrap(m.paragraphs.last)), [DocField(kind: .page, result: "3")])
        let header = try XCTUnwrap(m.headers.primary)
        XCTAssertEqual(header.plainText, ["p. 3"])
        guard case .paragraph(let hp)? = header.first else { return XCTFail("header paragraph") }
        XCTAssertEqual(Self.fields(hp).map(\.kind), [.page])

        // Neither a result nor an end: still a page number, and the next paragraph is untouched.
        let bare = "<w:p>" + Self.fldChar("begin") + Self.instr(" PAGE ") + "</w:p>"
        let m2 = try F(body: bare + F.paragraph("after") + F.sectPr).read()
        XCTAssertEqual(Self.fields(m2.paragraphs[0]).map(\.kind), [.page])
        XCTAssertEqual(m2.paragraphs[1].plainText, "after")
    }

    // MARK: Instructions over several paragraphs

    func testInstructionSpanningParagraphsKeepsEnclosingField() throws {
        // An IF field whose instruction holds a paragraph mark, inside a table of contents.
        let body = "<w:p>" + Self.fldChar("begin") + Self.instr(" TOC \\o ") + Self.fldChar("separate") + Self.text("toc1 ")
            + Self.fldChar("begin") + Self.instr(" IF 1 = 1 \"line one") + "</w:p>"
            + "<w:p>" + Self.instr("line two\" \"\" ") + Self.fldChar("separate") + Self.text("result") + Self.fldChar("end")
            + Self.text(" toc2") + "</w:p>"
            + "<w:p>" + Self.text("toc3") + Self.fldChar("end") + Self.text(" plain") + "</w:p>"
        let m = try F(body: body + F.sectPr).read()
        XCTAssertEqual(m.blocks.plainText, ["toc1 ", "result toc2", "toc3 plain"])
        XCTAssertEqual(Self.marks(m.paragraphs[1]), ["result toc2[TOC \\o]"], "the IF field's end does not close the table of contents")
        XCTAssertEqual(Self.marks(m.paragraphs[2]), ["toc3[TOC \\o]", " plain[-]"])
    }

    func testFieldLeftInItsInstructionIsStillDropped() throws {
        // Damaged input: a field begins and nothing of it follows. Text is not swallowed, later
        // fields are read as before, and an enclosing field still ends where it ends.
        let body = "<w:p>" + Self.fldChar("begin") + Self.instr(" TOC \\o ") + Self.fldChar("separate") + Self.text("toc1")
            + Self.fldChar("begin") + Self.instr(" REF x ") + "</w:p>"
            + "<w:p>" + Self.text("toc2") + Self.fldChar("end") + Self.text(" plain") + "</w:p>"
            + "<w:p>" + Self.fldChar("begin") + Self.instr(" REF y ") + Self.fldChar("separate") + Self.text("ref") + Self.fldChar("end") + "</w:p>"
        let m = try F(body: body + F.sectPr).read()
        XCTAssertEqual(m.blocks.plainText, ["toc1", "toc2 plain", "ref"])
        XCTAssertEqual(Self.marks(m.paragraphs[1]), ["toc2[TOC \\o]", " plain[-]"])
        XCTAssertEqual(Self.marks(m.paragraphs[2]), ["ref[REF y]"])

        // An end mark right after the cut instruction, with nothing of the field in between,
        // belongs to the enclosing field.
        let direct = "<w:p>" + Self.fldChar("begin") + Self.instr(" TOC \\o ") + Self.fldChar("separate") + Self.text("toc1")
            + Self.fldChar("begin") + Self.instr(" REF x ") + "</w:p>"
            + "<w:p>" + Self.fldChar("end") + Self.text("plain") + "</w:p>"
        let m2 = try F(body: direct + F.sectPr).read()
        XCTAssertEqual(Self.marks(m2.paragraphs[1]), ["plain[-]"])
    }

    func testCutInstructionsAndUnterminatedPageFieldsTogether() throws {
        // A cut instruction that nothing continues, then a page field without its end.
        let body = "<w:p>" + Self.text("a") + Self.fldChar("begin") + Self.instr(" IF x ") + "</w:p>"
            + "<w:p>" + Self.fldChar("begin") + Self.instr(" PAGE ") + Self.fldChar("separate") + Self.text("4") + "</w:p>"
            + F.paragraph("after")
        let m = try F(body: body + F.sectPr).read()
        XCTAssertEqual(m.blocks.plainText, ["a", "4", "after"])
        XCTAssertEqual(Self.fields(m.paragraphs[1]).map(\.kind), [.page])

        // A page field in an instruction shows nothing, with or without its end.
        let nested = "<w:p>" + Self.fldChar("begin") + Self.instr(" IF ") + Self.fldChar("begin") + Self.instr(" PAGE ")
            + Self.fldChar("separate") + Self.text("4") + "</w:p>" + F.paragraph("after")
        let m2 = try F(body: nested + F.sectPr).read()
        XCTAssertEqual(m2.blocks.plainText, ["", "after"])

        // The field begins right before the paragraph mark and goes on after it.
        let late = "<w:p>" + Self.text("Page ") + Self.fldChar("begin") + "</w:p>"
            + "<w:p>" + Self.instr(" PAGE ") + Self.fldChar("separate") + Self.text("9") + Self.fldChar("end") + Self.text(" of 10") + "</w:p>"
            + "<w:p>" + Self.fldChar("begin") + Self.instr(" REF z ") + Self.fldChar("separate") + Self.text("ref") + Self.fldChar("end") + "</w:p>"
        let m3 = try F(body: late + F.sectPr).read()
        XCTAssertEqual(m3.blocks.plainText, ["Page ", "9 of 10", "ref"])
        XCTAssertEqual(Self.fields(m3.paragraphs[1]), [DocField(kind: .page, result: "9")])
        XCTAssertEqual(Self.marks(m3.paragraphs[2]), ["ref[REF z]"])
    }

    // MARK: Inspector

    /// A package whose main part is not `word/document.xml`, as the reader accepts it.
    private static func package(main: String, body: String, styles: String? = nil, comments: Bool = false) -> Data {
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let slash = main.replacingOccurrences(of: "\\", with: "/")
        let file = slash.split(separator: "/").last.map(String.init) ?? slash
        var zip = ZipWriter(compress: false)
        zip.add("_rels/.rels", string: """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="R1" Type="\(rel)/officeDocument" Target="\(slash)"/>\
            <Relationship Id="R2" Type="\(rel)/extended-properties" Target="props/application.xml"/></Relationships>
            """)
        zip.add(main, string: "<w:document \(F.ns)><w:body>\(body)</w:body></w:document>")
        var rels = "<Relationship Id=\"rId1\" Type=\"\(rel)/header\" Target=\"top.xml\"/>"
        zip.add("word/top.xml", string: "<w:hdr \(F.ns)><w:p><m:oMath><m:r><m:t>x</m:t></m:r></m:oMath></w:p></w:hdr>")
        if let styles {
            zip.add("word/look.xml", string: styles)
            rels += "<Relationship Id=\"rId2\" Type=\"\(rel)/styles\" Target=\"look.xml\"/>"
        }
        if comments {
            zip.add("word/remarks.xml", string: "<w:comments \(F.ns)><w:comment w:id=\"0\" w:author=\"A\"><w:p/></w:comment></w:comments>")
            rels += "<Relationship Id=\"rId3\" Type=\"\(rel)/comments\" Target=\"remarks.xml\"/>"
        }
        zip.add("word/_rels/\(file).rels", string: "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(rels)</Relationships>")
        zip.add("props/application.xml", string: """
            <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">\
            <Application>Microsoft Office Word</Application></Properties>
            """)
        return zip.finalize()
    }

    func testInspectorFindsPartsLikeTheReader() throws {
        let body = "<w:p><w:ins w:id=\"1\" w:author=\"A\"><w:r><w:t>new</w:t></w:r></w:ins></w:p>"
        let styles = """
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr>\
        <w:rFonts w:ascii="Georgia" w:hAnsi="Georgia"/><w:sz w:val="26"/></w:rPr></w:rPrDefault></w:docDefaults></w:styles>
        """
        for name in ["word/document2.xml", "word/Document.xml", "word\\document.xml"] {
            let data = Self.package(main: name, body: body, styles: styles, comments: true)
            XCTAssertEqual(try DocxReader().read(data).blocks.plainText, ["new"], name)
            let info = try XCTUnwrap(DocxInspector.inspect(data), "the inspector opens \(name)")
            // Tracked changes in the body, an equation in the header, comments in their part.
            XCTAssertEqual(info.features, [.comments, .trackedChanges, .equations], name)
            XCTAssertEqual(info.application, "Microsoft Office Word", name)
            XCTAssertEqual(info.defaultFontFamily, "Georgia", name)
            XCTAssertEqual(info.defaultFontSize, 13, name)
            let zip = try XCTUnwrap(ZipReader(data: data))
            XCTAssertEqual(DocxInspector.inspect(zip: zip), info, name)
        }
        // Still nothing to inspect without a main document part.
        var other = ZipWriter(compress: false)
        other.add("hello.txt", string: "hi")
        XCTAssertNil(DocxInspector.inspect(other.finalize()))
    }

    func testInspectorDefaultFontSizeIsAUsableNumber() {
        func size(_ value: String) -> Double? {
            DocxInspector.defaultFont(inStyles: "<w:docDefaults><w:rPr><w:rFonts w:ascii=\"Arial\"/><w:sz w:val=\"\(value)\"/></w:rPr></w:docDefaults>").size
        }
        XCTAssertEqual(size("24"), 12)
        XCTAssertNil(size("nan"))
        XCTAssertNil(size("inf"))
        XCTAssertNil(size("-24"))
        XCTAssertNil(size("0"))
        XCTAssertLessThanOrEqual(try XCTUnwrap(size("1e300")), 1638)
    }

    // MARK: Decompression bounds

    /// Sets the uncompressed size the central directory states for the archive's only entry.
    private static func settingDeclaredSize(_ size: UInt32, in archive: Data) throws -> Data {
        var bytes = [UInt8](archive)
        let entry = try XCTUnwrap((0..<(bytes.count - 4)).last { bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4B && bytes[$0 + 2] == 0x01 && bytes[$0 + 3] == 0x02 })
        for k in 0..<4 { bytes[entry + 24 + k] = UInt8((size >> (8 * UInt32(k))) & 0xFF) }
        return Data(bytes)
    }

    func testDecompressionIsBoundedByTheDeclaredSize() throws {
        let payload = Data(count: 4 << 20)
        var zip = ZipWriter(compress: true)
        zip.add("big.bin", data: payload)
        let archive = zip.finalize()
        let reader = try XCTUnwrap(ZipReader(data: archive))
        guard reader.entries["big.bin"]?.method == 8 else {
            throw XCTSkip("ZipWriter cannot deflate on this platform")
        }
        XCTAssertEqual(reader.contents(of: "big.bin"), payload)

        // The directory says 1 byte, the stream holds 4 MB: refused, not expanded.
        let lying = try XCTUnwrap(ZipReader(data: try Self.settingDeclaredSize(1, in: archive)))
        XCTAssertNil(lying.contents(of: "big.bin"))
        // More than the stream holds: damaged as well.
        let short = try XCTUnwrap(ZipReader(data: try Self.settingDeclaredSize(UInt32(payload.count + 1), in: archive)))
        XCTAssertNil(short.contents(of: "big.bin"))
        // A size no part of a document has.
        let absurd = try XCTUnwrap(ZipReader(data: try Self.settingDeclaredSize(0xF000_0000, in: archive)))
        XCTAssertNil(absurd.contents(of: "big.bin"))
    }

    func testLargeAndUnsizedEntriesStillOpen() throws {
        // A picture-sized entry that compresses a little and one that compresses well.
        var rng = SplitMix64(seed: 5)
        var noisy = Data(capacity: 24 << 20)
        for _ in 0..<(2 << 20) {
            withUnsafeBytes(of: rng.next()) { noisy.append(contentsOf: $0) }
            noisy.append(contentsOf: [0, 0, 0, 0])
        }
        let text = Data(String(repeating: "<w:p><w:r><w:t>שלום עולם</w:t></w:r></w:p>", count: 200_000).utf8)
        var zip = ZipWriter(compress: true)
        zip.add("word/media/image1.bin", data: noisy)
        zip.add("word/document.xml", data: text)
        let reader = try XCTUnwrap(ZipReader(data: zip.finalize()))
        XCTAssertTrue(reader.contents(of: "word/media/image1.bin") == noisy)
        XCTAssertTrue(reader.contents(of: "word/document.xml") == text)

        // A directory that states no size (0) is still read.
        var one = ZipWriter(compress: true)
        one.add("a.xml", data: text)
        let unsized = try XCTUnwrap(ZipReader(data: try Self.settingDeclaredSize(0, in: one.finalize())))
        if unsized.entries["a.xml"]?.method == 8 {
            XCTAssertEqual(unsized.contents(of: "a.xml"), text)
        }
        let stored = Data([0x01, 0x05, 0x00, 0xFA, 0xFF] + Array("hello".utf8))
        XCTAssertEqual(Inflate.decompress(stored, expectedSize: 0), Data("hello".utf8))
    }

    // MARK: Floating pictures positioned by percentage

    func testPercentagePositionKeepsTheFallbackAnchor() throws {
        func drawing(_ positionH: String) -> String {
            """
            <w:p><w:r><w:drawing><wp:anchor distT="0" distB="0" distL="114300" distR="114300" simplePos="0" relativeHeight="251659264" \
            behindDoc="0" locked="0" layoutInCell="1" allowOverlap="1"><wp:simplePos x="0" y="0"/>\(positionH)\
            <wp:positionV relativeFrom="paragraph"><wp:posOffset>0</wp:posOffset></wp:positionV>\
            <wp:extent cx="1270000" cy="635000"/><wp:effectExtent l="0" t="0" r="0" b="0"/><wp:wrapSquare wrapText="bothSides"/>\
            <wp:docPr id="2" name="Picture 2"/><wp:cNvGraphicFramePr/><a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">\
            <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">\
            <pic:nvPicPr><pic:cNvPr id="2" name="photo.png"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rId40"/></pic:blipFill>\
            <pic:spPr/></pic:pic></a:graphicData></a:graphic></wp:anchor></w:drawing></w:r></w:p>
            """
        }
        func anchor(_ positionH: String) throws -> String? {
            var f = F(body: drawing(positionH) + F.sectPr)
            f.media = ["word/media/image1.png": F.png]
            f.rels = [("rId40", "image", "media/image1.png", false)]
            let p = try XCTUnwrap(try f.read().paragraphs.first)
            guard case .image(let img)? = p.runs.first?.content else { XCTFail("no picture"); return nil }
            return img.anchor?.xml
        }
        let absolute = "<wp:positionH relativeFrom=\"page\"><wp:posOffset>3886200</wp:posOffset></wp:positionH>"
        // What Word writes for "relative position": the percentage for Word 2010 and later, the
        // offset it works out to for everything else.
        let relative = """
        <mc:AlternateContent><mc:Choice Requires="wp14"><wp:positionH relativeFrom="margin">\
        <wp14:pctPosHOffset>50000</wp14:pctPosHOffset></wp:positionH></mc:Choice><mc:Fallback>\(absolute)</mc:Fallback></mc:AlternateContent>
        """
        let plain = try XCTUnwrap(try anchor(absolute))
        XCTAssertTrue(plain.contains("<wp:posOffset>3886200</wp:posOffset>"))
        XCTAssertEqual(try anchor(relative), plain, "the picture stays floating, at the fallback's position")
    }

    // MARK: Bookmarks

    func testManyBookmarksReadQuickly() throws {
        let count = 30_000
        var between = "", inside = ""
        for i in 0..<count {
            between += "<w:bookmarkStart w:id=\"\(i)\" w:name=\"between_paragraphs_\(i)\"/><w:bookmarkEnd w:id=\"\(i)\"/>"
            inside += "<w:bookmarkStart w:id=\"\(count + i)\" w:name=\"inside_paragraph_\(i)\"/><w:bookmarkEnd w:id=\"\(count + i)\"/>"
        }
        // Repeated names are kept once, in order.
        between += "<w:bookmarkStart w:id=\"1\" w:name=\"between_paragraphs_7\"/>"
        inside += "<w:bookmarkStart w:id=\"2\" w:name=\"inside_paragraph_7\"/><w:bookmarkStart w:id=\"3\" w:name=\"between_paragraphs_9\"/>"
        let data = F(body: between + "<w:p>" + inside + Self.text("x") + "</w:p>" + F.paragraph("y") + between + F.sectPr).build()
        let start = Date()
        let m = try DocxReader().read(data)
        let elapsed = Date().timeIntervalSince(start)
        let first = m.paragraphs[0].bookmarks
        XCTAssertEqual(first.count, 2 * count)
        XCTAssertEqual(first.first, "between_paragraphs_0")
        XCTAssertEqual(first[count - 1], "between_paragraphs_\(count - 1)")
        XCTAssertEqual(first[count], "inside_paragraph_0")
        XCTAssertEqual(first.last, "inside_paragraph_\(count - 1)")
        XCTAssertEqual(m.paragraphs[1].bookmarks.count, count, "bookmarks after the last paragraph go to it")
        XCTAssertLessThan(elapsed, 6, "bookmark names are looked up, not scanned")
    }

    // MARK: Colours

    func testHexColorsAreASCIIOnly() throws {
        XCTAssertEqual(XVal.hex("ff00aa"), "FF00AA")
        XCTAssertNil(XVal.hex("ＦＦ００００"), "full-width digits are not a colour value")
        XCTAssertNil(XVal.hex("٠٠٠٠٠٠"))
        let m = try F(body: F.paragraph("x", rPr: "<w:color w:val=\"ＦＦ００００\"/><w:shd w:val=\"clear\" w:fill=\"００ＦＦ００\"/>") + F.sectPr).read()
        XCTAssertNil(m.paragraphs[0].runs[0].colorHex)
        XCTAssertNil(m.paragraphs[0].runs[0].shadingHex)
    }
}
