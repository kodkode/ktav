import XCTest
@testable import KtavCore

/// Formatting: styles, theme, run and paragraph properties, complex scripts, run content, fields,
/// hyperlinks, numbering.
final class DocxReaderTests: XCTestCase {

    typealias F = DocxFixture

    // MARK: Styles and theme

    func testStylesResolveBasedOnChainsAndThemeFonts() throws {
        let m = try F(body: F.paragraph("Intro", pPr: "<w:pStyle w:val=\"MyHeading\"/>") + F.paragraph("Body") + F.sectPr).read()

        XCTAssertEqual(m.defaultFontFamily, "Calibri")
        XCTAssertEqual(m.defaultFontSize, 11)
        XCTAssertEqual(m.defaultLanguage, "he-IL")
        XCTAssertEqual(m.title, "Quarterly report")
        XCTAssertEqual(m.author, "Dana Levi")

        let normal = try XCTUnwrap(m.styles.style(id: "Normal"))
        XCTAssertTrue(normal.isDefault)
        XCTAssertTrue(normal.inGallery)
        XCTAssertEqual(normal.priority, 0, "no w:uiPriority: from the latent style exception")
        XCTAssertEqual(normal.run.fontFamily, "Calibri")
        XCTAssertEqual(normal.run.fontSize, 11)
        XCTAssertEqual(normal.paragraph.spaceAfter, 8)
        XCTAssertEqual(normal.paragraph.lineHeightMultiple, 259.0 / 240, accuracy: 0.0001)

        let h1 = try XCTUnwrap(m.styles.style(id: "Heading1"))
        XCTAssertEqual(h1.headingLevel, 1)
        XCTAssertEqual(h1.run.fontFamily, "Calibri Light")
        XCTAssertEqual(h1.run.fontSize, 16)
        XCTAssertTrue(h1.run.bold)
        XCTAssertEqual(h1.run.colorHex, "2F5496", "theme color accent1 with themeShade BF")
        XCTAssertTrue(h1.paragraph.keepWithNext)
        XCTAssertEqual(h1.paragraph.spaceBefore, 12)
        XCTAssertEqual(h1.paragraph.spaceAfter, 0)
        XCTAssertEqual(h1.next, "Normal")
        XCTAssertEqual(h1.priority, 9)

        let h2 = try XCTUnwrap(m.styles.style(id: "Heading2"))
        XCTAssertEqual(h2.basedOn, "Heading1")
        XCTAssertEqual(h2.headingLevel, 2)
        XCTAssertFalse(h2.run.bold, "w:b w:val=0 overrides the base style")
        XCTAssertEqual(h2.run.fontSize, 13)
        XCTAssertEqual(h2.paragraph.spaceBefore, 2)
        XCTAssertTrue(h2.paragraph.keepLinesTogether, "inherited from Heading1")

        let mine = try XCTUnwrap(m.styles.style(id: "MyHeading"))
        XCTAssertEqual(mine.headingLevel, 2, "outline level inherited through the chain")
        XCTAssertEqual(mine.paragraph.alignment, .center)
        XCTAssertTrue(mine.run.italic)
        XCTAssertEqual(mine.run.fontFamily, "Calibri Light")
        XCTAssertEqual(mine.displayName, "My Heading")

        let strong = try XCTUnwrap(m.styles.style(id: "Strong"))
        XCTAssertEqual(strong.kind, .character)
        XCTAssertTrue(strong.run.bold)
        XCTAssertEqual(strong.run.fontFamily, "Calibri")
        XCTAssertNotNil(strong.run.fontSize)

        let dpf = try XCTUnwrap(m.styles.style(id: "DefaultParagraphFont"))
        XCTAssertTrue(dpf.hidden)
        XCTAssertTrue(dpf.isDefault)
        XCTAssertEqual(m.styles.style(id: "TableGrid")?.kind, .table)
        XCTAssertNil(m.styles.style(id: "MyList"), "numbering styles are not model styles")
        XCTAssertEqual(m.styles.heading(1)?.id, "Heading1")

        // The paragraph gets the resolved style formatting.
        let p = m.paragraphs[0]
        XCTAssertEqual(p.styleId, "MyHeading")
        XCTAssertEqual(p.alignment, .center)
        XCTAssertTrue(p.keepWithNext)
        XCTAssertEqual(p.runs.first?.fontFamily, "Calibri Light")
        XCTAssertEqual(p.runs.first?.fontSize, 13)
        XCTAssertEqual(p.runs.first?.italic, true)
        XCTAssertEqual(p.runs.first?.colorHex, "2F5496")
        XCTAssertNil(m.paragraphs[1].styleId)
        XCTAssertEqual(m.paragraphs[1].runs.first?.fontFamily, "Calibri")
    }

    func testMissingStylesPartFallsBackToWordDefaults() throws {
        var f = F(body: F.paragraph("x"))
        f.styles = nil
        f.theme = nil
        let m = try f.read()
        XCTAssertEqual(m.defaultFontFamily, "Times New Roman")
        XCTAssertEqual(m.defaultFontSize, 10)
        XCTAssertEqual(m.paragraphs.first?.runs.first?.fontSize, 10)
        XCTAssertTrue(m.styles.isEmpty)
    }

    // MARK: Run properties

    func testRunProperties() throws {
        let body = """
        <w:p><w:r><w:rPr><w:b/><w:i/><w:u w:val="double"/><w:color w:val="C00000"/><w:sz w:val="28"/></w:rPr>\
        <w:t>A</w:t></w:r>\
        <w:r><w:rPr><w:strike/><w:highlight w:val="darkYellow"/><w:vertAlign w:val="superscript"/></w:rPr><w:t>B</w:t></w:r>\
        <w:r><w:rPr><w:dstrike/><w:shd w:val="clear" w:color="auto" w:fill="FFF2CC"/><w:caps/><w:spacing w:val="20"/></w:rPr><w:t>C</w:t></w:r>\
        <w:r><w:rPr><w:smallCaps/><w:u w:val="wave"/><w:color w:val="auto"/><w:vertAlign w:val="subscript"/></w:rPr><w:t>D</w:t></w:r>\
        <w:r><w:rPr><w:rStyle w:val="Strong"/><w:rFonts w:ascii="Georgia" w:hAnsi="Georgia"/></w:rPr><w:t>E</w:t></w:r>\
        <w:r><w:rPr><w:rStyle w:val="Strong"/><w:b w:val="0"/><w:shd w:val="clear" w:color="auto" w:fill="auto"/></w:rPr><w:t>F</w:t></w:r>\
        <w:r><w:rPr><w:vanish/></w:rPr><w:t>hidden</w:t></w:r>\
        <w:r><w:rPr><w:color w:themeColor="accent2"/><w:lang w:val="fr-FR"/></w:rPr><w:t>G</w:t></w:r></w:p>
        """
        let runs = try F(body: body).read().paragraphs[0].runs
        XCTAssertEqual(runs.compactMap(\.text), ["A", "B", "C", "D", "E", "F", "hidden", "G"])
        XCTAssertEqual(runs.map(\.hidden), [false, false, false, false, false, false, true, false], "hidden text is kept")
        let a = runs[0]
        XCTAssertTrue(a.bold); XCTAssertTrue(a.italic); XCTAssertTrue(a.doubleUnderline); XCTAssertFalse(a.underline)
        XCTAssertEqual(a.colorHex, "C00000"); XCTAssertEqual(a.fontSize, 14); XCTAssertEqual(a.fontFamily, "Calibri")
        let b = runs[1]
        XCTAssertTrue(b.strikethrough); XCTAssertEqual(b.highlightHex, "808000"); XCTAssertEqual(b.verticalAlign, 1)
        let c = runs[2]
        XCTAssertTrue(c.doubleStrikethrough); XCTAssertFalse(c.strikethrough)
        XCTAssertNil(c.highlightHex, "shading is not a highlight")
        XCTAssertEqual(c.shadingHex, "FFF2CC")
        XCTAssertTrue(c.allCaps); XCTAssertEqual(c.characterSpacing, 1)
        let d = runs[3]
        XCTAssertTrue(d.smallCaps); XCTAssertTrue(d.underline); XCTAssertNil(d.colorHex); XCTAssertEqual(d.verticalAlign, -1)
        let e = runs[4]
        XCTAssertEqual(e.styleId, "Strong"); XCTAssertTrue(e.bold); XCTAssertEqual(e.fontFamily, "Georgia")
        let f = runs[5]
        XCTAssertEqual(f.styleId, "Strong"); XCTAssertFalse(f.bold, "direct formatting wins over the character style")
        XCTAssertNil(f.highlightHex)
        XCTAssertNil(f.shadingHex)
        XCTAssertEqual(runs[7].colorHex, "ED7D31", "theme color without w:val")
    }

    func testToggleProperties() throws {
        let body = """
        <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:rPr><w:rStyle w:val="Strong"/></w:rPr><w:t>toggled off</w:t></w:r>\
        <w:r><w:rPr><w:rStyle w:val="Strong"/><w:b/></w:rPr><w:t>direct on</w:t></w:r><w:r><w:t>style bold</w:t></w:r>\
        <w:r><w:rPr><w:rStyle w:val="Heading1"/></w:rPr><w:t>not a character style</w:t></w:r></w:p>\
        <w:p><w:r><w:rPr><w:rStyle w:val="Strong"/></w:rPr><w:t>strong</w:t></w:r></w:p>
        """
        let ps = try F(body: body).read().paragraphs
        let runs = ps[0].runs
        XCTAssertEqual(runs.first { $0.text == "toggled off" }?.bold, false, "bold character style in a bold paragraph style")
        XCTAssertEqual(runs.first { $0.text == "direct on" }?.bold, true)
        XCTAssertEqual(runs.first { $0.text?.hasPrefix("style bold") == true }?.bold, true)
        XCTAssertNil(runs.first { $0.text?.hasSuffix("not a character style") == true }?.styleId)
        XCTAssertEqual(ps[1].runs.first?.bold, true)
    }

    // MARK: Complex scripts (Hebrew)

    func testHebrewParagraphsUseComplexScriptProperties() throws {
        let body = """
        <w:p w:rsidR="00A1" w:rsidRDefault="00A1" w:rsidP="00B2"><w:pPr><w:bidi/><w:jc w:val="right"/>\
        <w:ind w:left="567" w:right="1134"/><w:rPr><w:rFonts w:cs="David"/><w:rtl/></w:rPr></w:pPr>\
        <w:r w:rsidRPr="00C3"><w:rPr><w:rFonts w:cs="David"/><w:b/><w:bCs/><w:sz w:val="24"/><w:szCs w:val="28"/><w:rtl/></w:rPr>\
        <w:t>שלום עולם</w:t></w:r>\
        <w:r><w:rPr><w:rFonts w:cs="David"/><w:sz w:val="24"/><w:szCs w:val="28"/></w:rPr><w:t xml:space="preserve"> Word 2019 </w:t></w:r>\
        <w:r><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="David"/><w:i/><w:sz w:val="24"/><w:szCs w:val="28"/></w:rPr>\
        <w:t xml:space="preserve">mixed טקסט מעורב, here</w:t></w:r></w:p>\
        <w:p><w:pPr><w:bidi/><w:jc w:val="left"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>ימין</w:t></w:r></w:p>\
        <w:p><w:pPr><w:bidi/><w:jc w:val="both"/></w:pPr><w:r><w:t>x</w:t></w:r></w:p>\
        <w:p><w:pPr><w:pStyle w:val="HebrewBody"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>גוף</w:t></w:r></w:p>\
        <w:p><w:pPr><w:jc w:val="start"/></w:pPr><w:r><w:t>LTR</w:t></w:r></w:p>
        """
        let m = try F(body: body + F.sectPr).read()
        let p = m.paragraphs[0]
        XCTAssertTrue(p.isRTL)
        XCTAssertEqual(p.alignment, .end, "jc=right in a bidi paragraph is the logical end (left side)")
        XCTAssertEqual(p.startIndent, 28.35, accuracy: 0.001)
        XCTAssertEqual(p.endIndent, 56.7, accuracy: 0.001)
        XCTAssertEqual(p.markRun?.fontFamily, "David")

        let runs = p.runs
        // Run 1: w:rtl → cs properties.
        XCTAssertEqual(runs[0].text, "שלום עולם")
        XCTAssertEqual(runs[0].fontFamily, "David")
        XCTAssertEqual(runs[0].fontSize, 14)
        XCTAssertTrue(runs[0].bold)
        // Run 2: Latin text, no rtl → ascii (theme minor = Calibri), sz.
        XCTAssertEqual(runs[1].text, " Word 2019 ")
        XCTAssertEqual(runs[1].fontFamily, "Calibri")
        XCTAssertEqual(runs[1].fontSize, 12)
        // Run 3 is split by script: Hebrew uses cs/szCs/iCs (not italic), Latin keeps i.
        let rest = Array(runs.dropFirst(2))
        XCTAssertEqual(rest.compactMap(\.text).joined(), "mixed טקסט מעורב, here")
        let hebrew = try XCTUnwrap(rest.first { $0.text == "טקסט מעורב" })
        XCTAssertEqual(hebrew.fontFamily, "David")
        XCTAssertEqual(hebrew.fontSize, 14)
        XCTAssertFalse(hebrew.italic)
        let latin = try XCTUnwrap(rest.first { $0.text?.hasPrefix("mixed") == true })
        XCTAssertEqual(latin.fontFamily, "Arial")
        XCTAssertTrue(latin.italic)
        XCTAssertEqual(rest.last?.text, ", here")
        XCTAssertEqual(rest.last?.fontFamily, "Arial")

        XCTAssertEqual(m.paragraphs[1].alignment, .natural, "jc=left in a bidi paragraph is its start edge")
        XCTAssertEqual(m.paragraphs[1].runs.first?.fontFamily, "Arial", "theme minorBidi → Hebr script font")
        XCTAssertEqual(m.paragraphs[2].alignment, .justify)
        let styled = m.paragraphs[3]
        XCTAssertTrue(styled.isRTL, "bidi from the paragraph style")
        XCTAssertEqual(styled.alignment, .justify)
        XCTAssertEqual(styled.runs.first?.fontFamily, "David")
        XCTAssertEqual(styled.runs.first?.fontSize, 13)
        XCTAssertFalse(m.paragraphs[4].isRTL)
        XCTAssertEqual(m.paragraphs[4].alignment, .natural)
        XCTAssertEqual(m.styles.style(id: "HebrewBody")?.run.fontFamily, "David", "an RTL style shows its cs font")
    }

    /// Hebrew Word writes localized style ids ("a" = Normal, "1" = heading 1, "a3" = Table Grid).
    func testHebrewLocalizedWordStyles() throws {
        var f = F(body: """
            <w:p w:rsidR="00D51B6A" w:rsidRDefault="00D51B6A" w:rsidP="00D51B6A"><w:pPr><w:pStyle w:val="1"/></w:pPr>\
            <w:r><w:rPr><w:rFonts w:hint="cs"/><w:rtl/></w:rPr><w:t>כותרת</w:t></w:r></w:p>\
            <w:p><w:r><w:rPr><w:rFonts w:hint="cs"/><w:rtl/></w:rPr><w:t>גוף הטקסט</w:t></w:r><w:r><w:t xml:space="preserve"> Word</w:t></w:r></w:p>\
            <w:tbl><w:tblPr><w:tblStyle w:val="a3"/><w:bidiVisual/><w:tblW w:w="0" w:type="auto"/><w:tblLook w:val="04A0"/></w:tblPr>\
            <w:tblGrid><w:gridCol w:w="4148"/></w:tblGrid><w:tr><w:tc><w:tcPr><w:tcW w:w="4148" w:type="dxa"/></w:tcPr>\
            <w:p><w:r><w:rPr><w:rtl/></w:rPr><w:t>תא</w:t></w:r></w:p></w:tc></w:tr></w:tbl>\
            <w:p><w:pPr><w:pStyle w:val="a4"/><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>\
            <w:r><w:rPr><w:rtl/></w:rPr><w:t>פריט</w:t></w:r></w:p>\(F.sectPr)
            """)
        f.styles = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
            <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:asciiTheme="minorHAnsi" w:eastAsiaTheme="minorHAnsi" w:hAnsiTheme="minorHAnsi" \
            w:cstheme="minorBidi"/><w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-US" w:eastAsia="en-US" w:bidi="he-IL"/></w:rPr>\
            </w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="259" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>\
            <w:style w:type="paragraph" w:default="1" w:styleId="a"><w:name w:val="Normal"/><w:qFormat/><w:pPr><w:bidi/></w:pPr>\
            <w:rPr><w:rFonts w:cs="David"/><w:szCs w:val="24"/></w:rPr></w:style>\
            <w:style w:type="paragraph" w:styleId="1"><w:name w:val="heading 1"/><w:basedOn w:val="a"/><w:next w:val="a"/>\
            <w:link w:val="10"/><w:uiPriority w:val="9"/><w:qFormat/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="240" w:after="0"/>\
            <w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:rFonts w:asciiTheme="majorHAnsi" w:eastAsiaTheme="majorEastAsia" \
            w:hAnsiTheme="majorHAnsi" w:cstheme="majorBidi"/><w:color w:val="2F5496" w:themeColor="accent1" w:themeShade="BF"/>\
            <w:sz w:val="32"/><w:szCs w:val="32"/></w:rPr></w:style>\
            <w:style w:type="character" w:default="1" w:styleId="a0"><w:name w:val="Default Paragraph Font"/><w:uiPriority w:val="1"/>\
            <w:semiHidden/><w:unhideWhenUsed/></w:style>\
            <w:style w:type="table" w:default="1" w:styleId="a1"><w:name w:val="Normal Table"/><w:uiPriority w:val="99"/><w:semiHidden/>\
            <w:unhideWhenUsed/><w:tblPr><w:bidiVisual/><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/>\
            <w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>\
            <w:style w:type="numbering" w:default="1" w:styleId="a2"><w:name w:val="No List"/><w:uiPriority w:val="99"/><w:semiHidden/></w:style>\
            <w:style w:type="table" w:styleId="a3"><w:name w:val="Table Grid"/><w:basedOn w:val="a1"/><w:uiPriority w:val="39"/>\
            <w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:tblPr><w:tblBorders>\
            <w:top w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:insideH w:val="single" w:sz="4" w:space="0" w:color="auto"/>\
            </w:tblBorders></w:tblPr></w:style>\
            <w:style w:type="paragraph" w:styleId="a4"><w:name w:val="List Paragraph"/><w:basedOn w:val="a"/><w:uiPriority w:val="34"/>\
            <w:qFormat/><w:pPr><w:ind w:left="720"/><w:contextualSpacing/></w:pPr></w:style></w:styles>
            """
        f.numbering = """
            <w:numbering \(F.ns)><w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>\
            <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="hebrew2"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/>\
            <w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>
            """
        let m = try f.read()
        XCTAssertEqual(m.defaultFontFamily, "David", "Normal is right-to-left, so its complex-script font is the default")
        XCTAssertEqual(m.defaultFontSize, 12)
        XCTAssertEqual(m.styles.normal?.id, "a")
        XCTAssertEqual(m.styles.heading(1)?.id, "1")
        XCTAssertEqual(m.styles.style(id: "1")?.displayName, "Heading 1")
        let ps = m.paragraphs
        XCTAssertEqual(ps[0].styleId, "1")
        XCTAssertTrue(ps[0].isRTL)
        XCTAssertEqual(ps[0].runs.first?.fontFamily, "Times New Roman", "majorBidi → the theme's Hebr font")
        XCTAssertEqual(ps[0].runs.first?.fontSize, 16)
        XCTAssertNil(ps[1].styleId)
        XCTAssertTrue(ps[1].isRTL, "bidi from Normal")
        XCTAssertEqual(ps[1].runs.first?.fontFamily, "David")
        XCTAssertEqual(ps[1].runs.first?.fontSize, 12)
        XCTAssertEqual(ps[1].runs.last?.text, " Word")
        XCTAssertEqual(ps[1].runs.last?.fontFamily, "Calibri")
        XCTAssertEqual(ps[1].runs.last?.fontSize, 11)
        let table = try XCTUnwrap(m.tables.first)
        XCTAssertTrue(table.isRTL)
        XCTAssertTrue(table.bordered)
        XCTAssertEqual(table.cells.first?.paragraphs.first?.spaceAfter, 0)
        XCTAssertEqual(ps[2].list, DocListRef(listId: 1, level: 0))
        XCTAssertEqual(ps[2].startIndent, 36)
        XCTAssertEqual(m.lists.first?.levels.first?.format, .hebrew2)
    }

    func testDefaultFontIsComplexWhenMostParagraphsAreRTL() throws {
        let p = "<w:p><w:pPr><w:bidi/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>עברית</w:t></w:r></w:p>"
        let m = try F(body: p + p + F.paragraph("English")).read()
        XCTAssertEqual(m.defaultFontFamily, "Arial", "Hebr theme font")
    }

    // MARK: Paragraph properties

    func testParagraphProperties() throws {
        let body = """
        <w:p><w:pPr><w:keepNext/><w:keepLines/><w:pageBreakBefore/><w:spacing w:before="120" w:after="240" \
        w:line="360" w:lineRule="auto"/><w:ind w:left="720" w:hanging="360"/><w:shd w:val="clear" w:color="auto" w:fill="E2EFD9"/>\
        <w:rPr><w:b/><w:sz w:val="40"/></w:rPr></w:pPr></w:p>\
        <w:p><w:pPr><w:spacing w:line="300" w:lineRule="exact"/><w:ind w:firstLine="567" w:right="-200"/></w:pPr><w:r><w:t>b</w:t></w:r></w:p>\
        <w:p><w:pPr><w:spacing w:before="100" w:beforeAutospacing="1" w:after="100" w:afterAutospacing="1" w:line="280" w:lineRule="atLeast"/></w:pPr><w:r><w:t>c</w:t></w:r></w:p>\
        <w:p><w:pPr><w:pStyle w:val="Header"/><w:tabs><w:tab w:val="clear" w:pos="4680"/><w:tab w:val="left" w:leader="dot" w:pos="2000"/>\
        <w:tab w:val="decimal" w:pos="3000"/><w:tab w:val="bar" w:pos="100"/></w:tabs><w:contextualSpacing/></w:pPr><w:r><w:t>d</w:t></w:r></w:p>\
        <w:p><w:pPr><w:ind w:leftChars="200" w:left="420" w:firstLineChars="100"/></w:pPr><w:r><w:t>e</w:t></w:r></w:p>
        """
        let ps = try F(body: body).read().paragraphs
        let a = ps[0]
        XCTAssertTrue(a.keepWithNext); XCTAssertTrue(a.keepLinesTogether); XCTAssertTrue(a.pageBreakBefore)
        XCTAssertEqual(a.spaceBefore, 6); XCTAssertEqual(a.spaceAfter, 12)
        XCTAssertEqual(a.lineSpacingRule, .multiple); XCTAssertEqual(a.lineHeightMultiple, 1.5)
        XCTAssertEqual(a.startIndent, 36); XCTAssertEqual(a.firstLineIndent, -18)
        XCTAssertEqual(a.shadingHex, "E2EFD9")
        XCTAssertTrue(a.runs.isEmpty)
        XCTAssertEqual(a.markRun?.bold, true); XCTAssertEqual(a.markRun?.fontSize, 20)

        let b = ps[1]
        XCTAssertEqual(b.lineSpacingRule, .exact); XCTAssertEqual(b.lineSpacingPoints, 15)
        XCTAssertEqual(b.firstLineIndent, 28.35, accuracy: 0.001); XCTAssertEqual(b.endIndent, -10)
        XCTAssertEqual(b.spaceAfter, 8, "pPrDefault")

        let c = ps[2]
        XCTAssertEqual(c.lineSpacingRule, .atLeast); XCTAssertEqual(c.lineSpacingPoints, 14)
        XCTAssertEqual(c.spaceBefore, 14); XCTAssertEqual(c.spaceAfter, 14)

        let d = ps[3]
        XCTAssertEqual(d.styleId, "Header")
        XCTAssertTrue(d.contextualSpacing)
        XCTAssertEqual(d.spaceAfter, 0)
        XCTAssertEqual(d.tabStops, [DocTabStop(position: 100, kind: .start, leader: .dot),
                                    DocTabStop(position: 150, kind: .decimal),
                                    DocTabStop(position: 468, kind: .end)])

        XCTAssertEqual(ps[4].startIndent, 22, accuracy: 0.001, "200/100 characters × 11 pt")
        XCTAssertEqual(ps[4].firstLineIndent, 11, accuracy: 0.001)
    }

    // MARK: Run content

    func testRunContentAndRevisions() throws {
        let body = """
        <w:p w:rsidR="00FC693F" w:rsidRDefault="00FC693F"><w:bookmarkStart w:id="0" w:name="_GoBack"/><w:proofErr w:type="spellStart"/>\
        <w:r><w:t>a</w:t></w:r><w:proofErr w:type="spellEnd"/><w:bookmarkEnd w:id="0"/>\
        <w:r><w:tab/><w:t>b</w:t><w:br/><w:t>c</w:t><w:cr/><w:t>d</w:t></w:r>\
        <w:r><w:lastRenderedPageBreak/><w:t>e</w:t><w:noBreakHyphen/><w:t>f</w:t><w:softHyphen/><w:t>g</w:t></w:r>\
        <w:ins w:id="1" w:author="Dana" w:date="2024-01-01T00:00:00Z"><w:r><w:t>INS</w:t></w:r></w:ins>\
        <w:del w:id="2" w:author="Dana" w:date="2024-01-01T00:00:00Z"><w:r><w:delText>DEL</w:delText></w:r></w:del>\
        <w:moveFrom w:id="3" w:author="Dana"><w:r><w:t>FROM</w:t></w:r></w:moveFrom>\
        <w:moveTo w:id="4" w:author="Dana"><w:r><w:t>TO</w:t></w:r></w:moveTo>\
        <w:commentRangeStart w:id="5"/><w:smartTag w:uri="urn:x" w:element="place"><w:r><w:t>Haifa</w:t></w:r></w:smartTag>\
        <w:commentRangeEnd w:id="5"/><w:r><w:commentReference w:id="5"/></w:r>\
        <w:customXml w:element="x"><w:r><w:t>CX</w:t></w:r></w:customXml>\
        <w:sdt><w:sdtPr><w:alias w:val="Name"/><w:id w:val="-1"/></w:sdtPr><w:sdtContent><w:r><w:t>SDT</w:t></w:r></w:sdtContent></w:sdt>\
        <w:r><w:sym w:font="Symbol" w:char="F0B7"/><w:sym w:font="Wingdings" w:char="F0FC"/><w:sym w:font="Symbol" w:char="F061"/></w:r>\
        <w:r><mc:AlternateContent><mc:Choice Requires="w16se"><w16se:symEx w16se:font="Segoe UI Emoji" w16se:char="1F642"/></mc:Choice>\
        <mc:Fallback><w:t>🙂</w:t></mc:Fallback></mc:AlternateContent></w:r>\
        <w:dir w:val="rtl"><w:r><w:t>D</w:t></w:r></w:dir>\
        <w:r><w:br w:type="page"/><w:t>P2</w:t><w:br w:type="column"/><w:t>C2</w:t></w:r>\
        <w:r><w:rPr><w:rFonts w:ascii="Wingdings" w:hAnsi="Wingdings"/></w:rPr><w:t>\u{F0FC}</w:t></w:r>\
        <w:r><w:sym w:font="Wingdings" w:char="F0FF"/></w:r></w:p>
        """
        let p = try F(body: body).read().paragraphs[0]
        XCTAssertEqual(p.plainText, "a\tb\u{2028}c\u{2028}de\u{2011}f\u{00AD}gINSTOHaifaCXSDT•✓α🙂D\u{000C}P2\u{000C}C2✓\u{F0FF}")
        let check = try XCTUnwrap(p.runs.last { $0.text?.hasSuffix("✓") == true })
        XCTAssertEqual(check.fontFamily, "Calibri", "mapped symbols leave the symbol font")
        XCTAssertEqual(p.runs.last?.fontFamily, "Wingdings", "unmapped symbols keep their font")
    }

    // MARK: Fields

    func testComplexAndSimpleFields() throws {
        let body = """
        <w:p><w:r><w:t xml:space="preserve">Page </w:t></w:r>\
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGE  \\* Arabic  \\* MERGEFORMAT </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:rPr><w:b/><w:noProof/></w:rPr><w:t>2</w:t></w:r>\
        <w:r><w:fldChar w:fldCharType="end"/></w:r><w:r><w:t xml:space="preserve"> of </w:t></w:r>\
        <w:fldSimple w:instr=" NUMPAGES   \\* MERGEFORMAT "><w:r><w:rPr><w:noProof/></w:rPr><w:t>7</w:t></w:r></w:fldSimple>\
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText>SECTIONPAGES</w:instrText></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>\
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> DATE \\@ "d MMMM yyyy" </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1 January 2024</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:t xml:space="preserve"> | </w:t></w:r>\
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> IF </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> MERGEFIELD Gender </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>«Gender»</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:instrText xml:space="preserve"> = "F" "Ms" "Mr" </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:t>Mr</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:fldChar w:fldCharType="end"/></w:r><w:r><w:t xml:space="preserve"> unbalanced</w:t></w:r></w:p>\
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> HYPERLINK "https://example.com/a?b=1" \\o "tip" </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:rPr><w:rStyle w:val="Hyperlink"/></w:rPr><w:t>site</w:t></w:r>\
        <w:r><w:fldChar w:fldCharType="end"/></w:r><w:r><w:t xml:space="preserve"> and </w:t></w:r>\
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> HYPERLINK \\l "_Toc1" </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>inside</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:fldSimple w:instr=" HYPERLINK &quot;mailto:a@b.c&quot; "><w:r><w:t>mail</w:t></w:r></w:fldSimple>\
        <w:fldSimple w:instr=" REF _Ref1 \\h "><w:r><w:t>Table 1</w:t></w:r></w:fldSimple></w:p>\
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText>NEVER CLOSED</w:instrText></w:r></w:p>\
        <w:p><w:r><w:t>next paragraph survives</w:t></w:r></w:p>
        """
        let ps = try F(body: body).read().paragraphs
        let fields = ps[0].runs.compactMap { r -> DocField? in if case .field(let f) = r.content { return f } else { return nil } }
        XCTAssertEqual(fields, [DocField(kind: .page, result: "2"), DocField(kind: .numPages, result: "7"),
                                DocField(kind: .sectionPages, result: "1")])
        XCTAssertEqual(ps[0].plainText, "Page 2 of 71")
        let pageRun = try XCTUnwrap(ps[0].runs.first { if case .field = $0.content { return true }; return false })
        XCTAssertTrue(pageRun.bold, "field run takes the result's formatting")

        XCTAssertEqual(ps[1].plainText, "1 January 2024 | Mr unbalanced")

        let links = ps[2].runs
        XCTAssertEqual(ps[2].plainText, "site and insidemailTable 1")
        XCTAssertEqual(links.first { $0.text == "site" }?.link, "https://example.com/a?b=1")
        XCTAssertEqual(links.first { $0.text == "site" }?.styleId, "Hyperlink")
        XCTAssertEqual(links.first { $0.text == "inside" }?.anchor, "_Toc1")
        XCTAssertEqual(links.first { $0.text == "mail" }?.link, "mailto:a@b.c")
        XCTAssertNil(links.first { $0.text == " and " }?.link)
        XCTAssertNil(links.first { $0.text == "Table 1" }?.link)

        XCTAssertEqual(ps[3].plainText, "")
        XCTAssertEqual(ps[4].plainText, "next paragraph survives")
    }

    func testLegacyFormFields() throws {
        let body = """
        <w:p><w:r><w:fldChar w:fldCharType="begin"><w:ffData><w:name w:val="Check1"/><w:enabled/><w:calcOnExit w:val="0"/>\
        <w:checkBox><w:sizeAuto/><w:default w:val="0"/><w:checked/></w:checkBox></w:ffData></w:fldChar></w:r>\
        <w:r><w:instrText xml:space="preserve"> FORMCHECKBOX </w:instrText></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:t xml:space="preserve"> yes </w:t></w:r>\
        <w:r><w:fldChar w:fldCharType="begin"><w:ffData><w:checkBox><w:size w:val="20"/><w:default w:val="0"/></w:checkBox></w:ffData></w:fldChar></w:r>\
        <w:r><w:instrText xml:space="preserve"> FORMCHECKBOX </w:instrText></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>\
        <w:r><w:t xml:space="preserve"> no; name: </w:t></w:r>\
        <w:r><w:fldChar w:fldCharType="begin"><w:ffData><w:name w:val="Text1"/><w:textInput/></w:ffData></w:fldChar></w:r>\
        <w:r><w:instrText xml:space="preserve"> FORMTEXT </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:t>Dana</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>
        """
        XCTAssertEqual(try F(body: body).read().paragraphs[0].plainText, "☒ yes ☐ no; name: Dana")
    }

    func testTableOfContentsKeepsResultsAcrossParagraphs() throws {
        let body = """
        <w:sdt><w:sdtPr><w:docPartObj><w:docPartGallery w:val="Table of Contents"/><w:docPartUnique/></w:docPartObj></w:sdtPr>\
        <w:sdtContent><w:p><w:pPr><w:pStyle w:val="TOCHeading"/></w:pPr><w:r><w:t>Contents</w:t></w:r></w:p>\
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \\o "1-3" \\h \\z \\u </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:hyperlink w:anchor="_Toc100" w:history="1"><w:r><w:t>Intro</w:t></w:r>\
        <w:r><w:tab/></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGEREF _Toc100 \\h </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:hyperlink></w:p>\
        <w:p><w:hyperlink w:anchor="_Toc101" w:history="1"><w:r><w:t>Body</w:t></w:r><w:r><w:tab/></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r>\
        <w:r><w:instrText xml:space="preserve"> PAGEREF _Toc101 \\h </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:t>3</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:hyperlink></w:p>\
        <w:p><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p></w:sdtContent></w:sdt>\
        <w:p><w:r><w:t>After</w:t></w:r></w:p>
        """
        let m = try F(body: body).read()
        XCTAssertEqual(m.blocks.plainText, ["Contents", "Intro\t1", "Body\t3", "", "After"])
        XCTAssertEqual(m.paragraphs[1].runs.first?.anchor, "_Toc100")
        XCTAssertEqual(m.paragraphs[2].runs.last?.anchor, "_Toc101")
        XCTAssertNil(m.paragraphs[4].runs.first?.anchor)
    }

    // MARK: Hyperlinks

    func testHyperlinks() throws {
        var f = F(body: """
            <w:p><w:hyperlink r:id="rId20" w:history="1"><w:r><w:rPr><w:rStyle w:val="Hyperlink"/></w:rPr><w:t>external</w:t></w:r></w:hyperlink>\
            <w:r><w:t xml:space="preserve"> </w:t></w:r><w:hyperlink w:anchor="intro" w:history="1"><w:r><w:t>internal</w:t></w:r></w:hyperlink>\
            <w:r><w:t xml:space="preserve"> </w:t></w:r><w:hyperlink r:id="rId20" w:anchor="part2"><w:r><w:t>both</w:t></w:r></w:hyperlink>\
            <w:hyperlink r:id="rIdMissing"><w:r><w:t>broken</w:t></w:r></w:hyperlink></w:p>
            """)
        f.rels = [("rId20", "hyperlink", "https://www.example.org/path?x=1&amp;y=2", true)]
        let runs = try f.read().paragraphs[0].runs
        let ext = try XCTUnwrap(runs.first { $0.text == "external" })
        XCTAssertEqual(ext.link, "https://www.example.org/path?x=1&y=2")
        XCTAssertNil(ext.anchor)
        XCTAssertTrue(ext.underline)
        XCTAssertEqual(ext.colorHex, "0563C1")
        XCTAssertEqual(runs.first { $0.text == "internal" }?.anchor, "intro")
        XCTAssertNil(runs.first { $0.text == "internal" }?.link)
        XCTAssertEqual(runs.first { $0.text == "both" }?.link, "https://www.example.org/path?x=1&y=2#part2")
        XCTAssertEqual(runs.first { $0.text == "broken" }?.link, nil)
    }

    // MARK: Numbering

    func testNumberingDefinitionsAndParagraphIndents() throws {
        let body = """
        <w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>bullet</w:t></w:r></w:p>\
        <w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="1"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>sub</w:t></w:r></w:p>\
        <w:p><w:pPr><w:numPr><w:ilvl w:val="2"/><w:numId w:val="1"/></w:numPr><w:ind w:left="3000" w:hanging="300"/></w:pPr><w:r><w:t>own indent</w:t></w:r></w:p>\
        <w:p><w:pPr><w:numPr><w:ilvl w:val="1"/><w:numId w:val="2"/></w:numPr></w:pPr><w:r><w:t>1.1</w:t></w:r></w:p>\
        <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="3"/></w:numPr></w:pPr><w:r><w:t>five</w:t></w:r></w:p>\
        <w:p><w:pPr><w:bidi/><w:numPr><w:ilvl w:val="0"/><w:numId w:val="4"/></w:numPr></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>א</w:t></w:r></w:p>\
        <w:p><w:pPr><w:numPr><w:ilvl w:val="1"/><w:numId w:val="4"/></w:numPr></w:pPr><w:r><w:t>custom</w:t></w:r></w:p>\
        <w:p><w:pPr><w:pStyle w:val="ListBullet"/></w:pPr><w:r><w:t>style list</w:t></w:r></w:p>\
        <w:p><w:pPr><w:pStyle w:val="ListBullet"/><w:numPr><w:numId w:val="0"/></w:numPr></w:pPr><w:r><w:t>no list</w:t></w:r></w:p>\
        <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="6"/></w:numPr></w:pPr><w:r><w:t>linked</w:t></w:r></w:p>\
        <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="99"/></w:numPr></w:pPr><w:r><w:t>undefined</w:t></w:r></w:p>
        """
        var f = F(body: body)
        f.numbering = F.numberingXML
        let m = try f.read()
        let ps = m.paragraphs
        XCTAssertEqual(Set(m.lists.map(\.id)), [1, 2, 3, 4, 6], "only referenced lists (numId 7 is unused)")

        XCTAssertEqual(ps[0].list, DocListRef(listId: 1, level: 0))
        XCTAssertEqual(ps[0].startIndent, 36, "numbering indent wins over List Paragraph's")
        XCTAssertEqual(ps[0].firstLineIndent, -18)
        XCTAssertTrue(ps[0].contextualSpacing)
        XCTAssertEqual(ps[1].startIndent, 72)
        XCTAssertEqual(ps[2].startIndent, 150, "direct indent wins")
        XCTAssertEqual(ps[2].firstLineIndent, -15)
        XCTAssertEqual(ps[3].list, DocListRef(listId: 2, level: 1))
        XCTAssertEqual(ps[3].startIndent, 39.6, accuracy: 0.001)
        XCTAssertEqual(ps[7].list, DocListRef(listId: 1, level: 0), "numPr from the paragraph style")
        XCTAssertEqual(ps[7].startIndent, 36)
        XCTAssertNil(ps[8].list, "numId 0 removes the style's numbering")
        XCTAssertEqual(ps[9].list?.listId, 6)
        XCTAssertNil(ps[10].list)

        let bullets = try XCTUnwrap(m.lists.first { $0.id == 1 })
        XCTAssertTrue(bullets.isBulleted)
        XCTAssertEqual(bullets.levels.map(\.text), ["•", "◦", "▪"])
        XCTAssertEqual(bullets.levels.map(\.markerFont), [nil, nil, nil])
        XCTAssertEqual(bullets.levels[1].indent, 72)
        XCTAssertEqual(bullets.levels[1].hanging, 18)
        XCTAssertEqual(bullets.counterGroup, 0)

        let decimal = try XCTUnwrap(m.lists.first { $0.id == 2 })
        XCTAssertEqual(decimal.levels[0].format, .decimal)
        XCTAssertEqual(decimal.levels[1].text, "%1.%2.")
        XCTAssertTrue(decimal.levels[1].isLegal)
        XCTAssertEqual(decimal.levels[2].format, .lowerRoman)
        XCTAssertEqual(decimal.levels[2].restartAfterLevel, 1)
        XCTAssertEqual(decimal.levels[2].suffix, .space)
        XCTAssertEqual(decimal.levels[2].alignment, .end)
        XCTAssertEqual(decimal.levels[2].markerFont, "Arial")
        XCTAssertEqual(decimal.counterGroup, 1)
        XCTAssertTrue(decimal.startOverrides.isEmpty)

        let restarted = try XCTUnwrap(m.lists.first { $0.id == 3 })
        XCTAssertEqual(restarted.counterGroup, 1, "shares the abstract definition with list 2")
        XCTAssertEqual(restarted.startOverrides, [0: 5])

        let hebrew = try XCTUnwrap(m.lists.first { $0.id == 4 })
        XCTAssertEqual(hebrew.levels[0].format, .hebrew1)
        XCTAssertEqual(hebrew.levels[1].format, .decimalZero, "custom w14 format \"001, 002\" → zero-padded decimal")

        let linked = try XCTUnwrap(m.lists.first { $0.id == 6 })
        XCTAssertEqual(linked.levels.first?.format, .upperLetter, "numStyleLink → MyList → numId 5 → abstract 3")
        XCTAssertEqual(linked.levels.first?.text, "%1)")
        XCTAssertEqual(linked.counterGroup, 3)

        // The markers Word would show.
        let items = ps.map { p in p.list.flatMap { ref in m.lists.first { $0.id == ref.listId }.map { ListNumbering.Item(list: $0, level: ref.level) } } }
        let markers = ListNumbering.markers(for: items)
        XCTAssertEqual(markers[3], "1.1.")
        XCTAssertEqual(markers[4], "5.")
        XCTAssertEqual(markers[5], "א.")
        XCTAssertEqual(markers[9], "A)")
    }
}
