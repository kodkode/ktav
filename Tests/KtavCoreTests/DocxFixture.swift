import Foundation
@testable import KtavCore

/// Builds .docx packages from XML strings shaped like what Microsoft Word writes.
struct DocxFixture {
    /// Namespace declarations of a Word 2019 document part.
    static let ns = """
    xmlns:wpc="http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas" \
    xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" \
    xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" \
    xmlns:aink="http://schemas.microsoft.com/office/drawing/2016/ink" \
    xmlns:o="urn:schemas-microsoft-com:office:office" \
    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
    xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math" \
    xmlns:v="urn:schemas-microsoft-com:vml" \
    xmlns:wp14="http://schemas.microsoft.com/office/word/2010/wordprocessingDrawing" \
    xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
    xmlns:w10="urn:schemas-microsoft-com:office:word" \
    xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
    xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" \
    xmlns:w15="http://schemas.microsoft.com/office/word/2012/wordml" \
    xmlns:w16se="http://schemas.microsoft.com/office/word/2015/wordml/symex" \
    xmlns:wpg="http://schemas.microsoft.com/office/word/2010/wordprocessingGroup" \
    xmlns:wpi="http://schemas.microsoft.com/office/word/2010/wordprocessingInk" \
    xmlns:wne="http://schemas.microsoft.com/office/word/2006/wordml" \
    xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" \
    mc:Ignorable="w14 w15 w16se wp14"
    """

    static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    /// 1×1 PNG.
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

    /// Inner XML of `w:body` (including the final `w:sectPr`, if any).
    var body: String
    var styles: String? = DocxFixture.wordStyles
    var numbering: String?
    var theme: String? = DocxFixture.theme
    var settings: String? = DocxFixture.settings()
    var footnotes: String?
    var endnotes: String?
    /// Extra parts: path → XML (e.g. "word/header1.xml").
    var parts: [String: String] = [:]
    /// Extra document relationships: (id, type suffix, target, external).
    var rels: [(String, String, String, Bool)] = []
    /// Relationships of other parts: part path → [(id, type, target, external)].
    var partRels: [String: [(String, String, String, Bool)]] = [:]
    var media: [String: Data] = [:]
    var core: String? = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
    xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
    xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\
    <dc:title>Quarterly report</dc:title><dc:subject></dc:subject><dc:creator>Dana Levi</dc:creator>\
    <cp:lastModifiedBy>Dana Levi</cp:lastModifiedBy><cp:revision>3</cp:revision>\
    <dcterms:created xsi:type="dcterms:W3CDTF">2024-01-01T10:00:00Z</dcterms:created></cp:coreProperties>
    """
    var app = "Microsoft Office Word"

    init(body: String) { self.body = body }

    func build() -> Data {
        var zip = ZipWriter(compress: false)
        var overrides = """
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        """
        var docRels: [(String, String, String, Bool)] = []
        func add(_ id: String, _ type: String, _ target: String, _ path: String, _ xml: String?, _ ct: String) {
            guard let xml else { return }
            zip.add(path, string: xml)
            docRels.append((id, type, target, false))
            overrides += "<Override PartName=\"/\(path)\" ContentType=\"\(ct)\"/>"
        }
        let wml = "application/vnd.openxmlformats-officedocument.wordprocessingml"
        add("rId1", "styles", "styles.xml", "word/styles.xml", styles, "\(wml).styles+xml")
        add("rId2", "settings", "settings.xml", "word/settings.xml", settings, "\(wml).settings+xml")
        add("rId3", "numbering", "numbering.xml", "word/numbering.xml", numbering, "\(wml).numbering+xml")
        add("rId4", "theme", "theme/theme1.xml", "word/theme/theme1.xml", theme, "application/vnd.openxmlformats-officedocument.theme+xml")
        add("rId5", "footnotes", "footnotes.xml", "word/footnotes.xml", footnotes, "\(wml).footnotes+xml")
        add("rId6", "endnotes", "endnotes.xml", "word/endnotes.xml", endnotes, "\(wml).endnotes+xml")
        for (path, xml) in parts.sorted(by: { $0.key < $1.key }) {
            zip.add(path, string: xml)
        }
        docRels += rels
        for (path, data) in media.sorted(by: { $0.key < $1.key }) { zip.add(path, data: data) }

        zip.add("word/document.xml", string: """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:document \(Self.ns)><w:body>\(body)</w:body></w:document>
            """)
        zip.add("word/_rels/document.xml.rels", string: Self.relsXML(docRels))
        for (part, list) in partRels {
            let dir = DocxPackage.directory(of: part)
            let file = part.split(separator: "/").last.map(String.init) ?? part
            zip.add("\(dir)/_rels/\(file).rels", string: Self.relsXML(list))
        }
        zip.add("[Content_Types].xml", string: """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
            <Default Extension="png" ContentType="image/png"/>\
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
            <Default Extension="xml" ContentType="application/xml"/>\(overrides)</Types>
            """)
        var root = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        """
        if let core {
            zip.add("docProps/core.xml", string: core)
            root += "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>"
        }
        zip.add("_rels/.rels", string: root + "</Relationships>")
        zip.add("docProps/app.xml", string: """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" \
            xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes"><Template>Normal.dotm</Template>\
            <TotalTime>1</TotalTime><Pages>1</Pages><Application>\(app)</Application><DocSecurity>0</DocSecurity></Properties>
            """)
        return zip.finalize()
    }

    static func relsXML(_ list: [(String, String, String, Bool)]) -> String {
        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        """
        for (id, type, target, external) in list {
            let fullType = type.hasPrefix("http") ? type : "\(relNS)/\(type)"
            x += "<Relationship Id=\"\(id)\" Type=\"\(fullType)\" Target=\"\(target)\"\(external ? " TargetMode=\"External\"" : "")/>"
        }
        return x + "</Relationships>"
    }

    func read() throws -> DocModel { try DocxReader().read(build()) }

    // MARK: - Word-like parts

    static func settings(evenAndOdd: Bool = false) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:settings xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" \
        xmlns:o="urn:schemas-microsoft-com:office:office" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
        xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math" xmlns:v="urn:schemas-microsoft-com:vml" \
        xmlns:w10="urn:schemas-microsoft-com:office:word" \
        xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
        xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" \
        xmlns:w15="http://schemas.microsoft.com/office/word/2012/wordml" \
        xmlns:sl="http://schemas.openxmlformats.org/schemaLibrary/2006/main" mc:Ignorable="w14 w15">\
        <w:zoom w:percent="100"/><w:proofState w:spelling="clean" w:grammar="clean"/>\
        \(evenAndOdd ? "<w:evenAndOddHeaders/>" : "")<w:defaultTabStop w:val="720"/>\
        <w:characterSpacingControl w:val="doNotCompress"/><w:compat>\
        <w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat>\
        <w:rsids><w:rsidRoot w:val="00B47730"/><w:rsid w:val="00034616"/></w:rsids>\
        <m:mathPr><m:mathFont m:val="Cambria Math"/></m:mathPr><w:themeFontLang w:val="en-US" w:bidi="he-IL"/>\
        <w:clrSchemeMapping w:bg1="light1" w:t1="dark1" w:bg2="light2" w:t2="dark2" w:accent1="accent1" \
        w:accent2="accent2" w:accent3="accent3" w:accent4="accent4" w:accent5="accent5" w:accent6="accent6" \
        w:hyperlink="hyperlink" w:followedHyperlink="followedHyperlink"/>\
        <w:decimalSymbol w:val="."/><w:listSeparator w:val=","/>\
        <w15:chartTrackingRefBased/><w15:docId w15:val="{4D2D7B6B-0000-4000-8000-000000000000}"/></w:settings>
        """
    }

    static let theme = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Office Theme"><a:themeElements>\
    <a:clrScheme name="Office"><a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1>\
    <a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="44546A"/></a:dk2>\
    <a:lt2><a:srgbClr val="E7E6E6"/></a:lt2><a:accent1><a:srgbClr val="4472C4"/></a:accent1>\
    <a:accent2><a:srgbClr val="ED7D31"/></a:accent2><a:accent3><a:srgbClr val="A5A5A5"/></a:accent3>\
    <a:accent4><a:srgbClr val="FFC000"/></a:accent4><a:accent5><a:srgbClr val="5B9BD5"/></a:accent5>\
    <a:accent6><a:srgbClr val="70AD47"/></a:accent6><a:hlink><a:srgbClr val="0563C1"/></a:hlink>\
    <a:folHlink><a:srgbClr val="954F72"/></a:folHlink></a:clrScheme>\
    <a:fontScheme name="Office"><a:majorFont><a:latin typeface="Calibri Light" panose="020F0302020204030204"/>\
    <a:ea typeface=""/><a:cs typeface=""/><a:font script="Jpan" typeface="游ゴシック Light"/>\
    <a:font script="Arab" typeface="Times New Roman"/><a:font script="Hebr" typeface="Times New Roman"/></a:majorFont>\
    <a:minorFont><a:latin typeface="Calibri" panose="020F0502020204030204"/><a:ea typeface=""/><a:cs typeface=""/>\
    <a:font script="Jpan" typeface="游明朝"/><a:font script="Arab" typeface="Arial"/><a:font script="Hebr" typeface="Arial"/>\
    </a:minorFont></a:fontScheme><a:fmtScheme name="Office"><a:fillStyleLst/><a:lnStyleLst/><a:effectStyleLst/>\
    <a:bgFillStyleLst/></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>
    """

    /// styles.xml in the style of Word 2016 with a few extra styles (a basedOn chain, a table
    /// style with conditional formatting, a numbering style).
    static let wordStyles = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <w:styles xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" \
    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
    xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
    xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" \
    xmlns:w15="http://schemas.microsoft.com/office/word/2012/wordml" mc:Ignorable="w14 w15">\
    <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:asciiTheme="minorHAnsi" w:eastAsiaTheme="minorHAnsi" \
    w:hAnsiTheme="minorHAnsi" w:cstheme="minorBidi"/><w:sz w:val="22"/><w:szCs w:val="22"/>\
    <w:lang w:val="en-US" w:eastAsia="en-US" w:bidi="he-IL"/></w:rPr></w:rPrDefault>\
    <w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="259" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>\
    <w:latentStyles w:defLockedState="0" w:defUIPriority="99" w:defSemiHidden="0" w:defUnhideWhenUsed="0" w:defQFormat="0" w:count="376">\
    <w:lsdException w:name="Normal" w:uiPriority="0" w:qFormat="1"/>\
    <w:lsdException w:name="heading 1" w:uiPriority="9" w:qFormat="1"/></w:latentStyles>\
    <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/>\
    <w:rsid w:val="00FC693F"/></w:style>\
    <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/>\
    <w:next w:val="Normal"/><w:link w:val="Heading1Char"/><w:uiPriority w:val="9"/><w:qFormat/><w:rsid w:val="00FC693F"/>\
    <w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="240" w:after="0"/><w:outlineLvl w:val="0"/></w:pPr>\
    <w:rPr><w:rFonts w:asciiTheme="majorHAnsi" w:eastAsiaTheme="majorEastAsia" w:hAnsiTheme="majorHAnsi" \
    w:cstheme="majorBidi"/><w:b/><w:color w:themeColor="accent1" w:themeShade="BF"/><w:sz w:val="32"/>\
    <w:szCs w:val="32"/></w:rPr></w:style>\
    <w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Heading1"/>\
    <w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:unhideWhenUsed/><w:qFormat/>\
    <w:pPr><w:spacing w:before="40"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b w:val="0"/><w:sz w:val="26"/>\
    <w:szCs w:val="26"/></w:rPr></w:style>\
    <w:style w:type="paragraph" w:customStyle="1" w:styleId="MyHeading"><w:name w:val="My Heading"/>\
    <w:basedOn w:val="Heading2"/><w:qFormat/><w:pPr><w:jc w:val="center"/></w:pPr><w:rPr><w:i/></w:rPr></w:style>\
    <w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"><w:name w:val="Default Paragraph Font"/>\
    <w:uiPriority w:val="1"/><w:semiHidden/><w:unhideWhenUsed/></w:style>\
    <w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/>\
    <w:uiPriority w:val="99"/><w:semiHidden/><w:unhideWhenUsed/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/>\
    <w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/>\
    <w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>\
    <w:style w:type="numbering" w:default="1" w:styleId="NoList"><w:name w:val="No List"/><w:uiPriority w:val="99"/>\
    <w:semiHidden/><w:unhideWhenUsed/></w:style>\
    <w:style w:type="numbering" w:customStyle="1" w:styleId="MyList"><w:name w:val="My List"/><w:uiPriority w:val="99"/>\
    <w:pPr><w:numPr><w:numId w:val="5"/></w:numPr></w:pPr></w:style>\
    <w:style w:type="character" w:customStyle="1" w:styleId="Heading1Char"><w:name w:val="Heading 1 Char"/>\
    <w:basedOn w:val="DefaultParagraphFont"/><w:link w:val="Heading1"/><w:uiPriority w:val="9"/>\
    <w:rPr><w:rFonts w:asciiTheme="majorHAnsi" w:eastAsiaTheme="majorEastAsia" w:hAnsiTheme="majorHAnsi" \
    w:cstheme="majorBidi"/><w:color w:val="2F5496" w:themeColor="accent1" w:themeShade="BF"/><w:sz w:val="32"/>\
    <w:szCs w:val="32"/></w:rPr></w:style>\
    <w:style w:type="character" w:styleId="Strong"><w:name w:val="Strong"/><w:basedOn w:val="DefaultParagraphFont"/>\
    <w:uiPriority w:val="22"/><w:qFormat/><w:rPr><w:b/><w:bCs/></w:rPr></w:style>\
    <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:basedOn w:val="DefaultParagraphFont"/>\
    <w:uiPriority w:val="99"/><w:unhideWhenUsed/><w:rPr><w:color w:val="0563C1" w:themeColor="hyperlink"/>\
    <w:u w:val="single"/></w:rPr></w:style>\
    <w:style w:type="character" w:styleId="FootnoteReference"><w:name w:val="footnote reference"/>\
    <w:basedOn w:val="DefaultParagraphFont"/><w:uiPriority w:val="99"/><w:semiHidden/><w:unhideWhenUsed/>\
    <w:rPr><w:vertAlign w:val="superscript"/></w:rPr></w:style>\
    <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/>\
    <w:uiPriority w:val="34"/><w:qFormat/><w:pPr><w:ind w:left="720"/><w:contextualSpacing/></w:pPr></w:style>\
    <w:style w:type="paragraph" w:styleId="ListBullet"><w:name w:val="List Bullet"/><w:basedOn w:val="Normal"/>\
    <w:uiPriority w:val="99"/><w:unhideWhenUsed/><w:pPr><w:numPr><w:numId w:val="1"/></w:numPr>\
    <w:contextualSpacing/></w:pPr></w:style>\
    <w:style w:type="paragraph" w:styleId="Header"><w:name w:val="header"/><w:basedOn w:val="Normal"/>\
    <w:link w:val="HeaderChar"/><w:uiPriority w:val="99"/><w:unhideWhenUsed/><w:pPr><w:tabs>\
    <w:tab w:val="center" w:pos="4680"/><w:tab w:val="right" w:pos="9360"/></w:tabs>\
    <w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr></w:style>\
    <w:style w:type="paragraph" w:customStyle="1" w:styleId="HebrewBody"><w:name w:val="Hebrew Body"/>\
    <w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:bidi/><w:jc w:val="both"/></w:pPr>\
    <w:rPr><w:rFonts w:cs="David"/><w:szCs w:val="26"/></w:rPr></w:style>\
    <w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:basedOn w:val="TableNormal"/>\
    <w:uiPriority w:val="39"/><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>\
    <w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:space="0" w:color="auto"/>\
    <w:left w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:bottom w:val="single" w:sz="4" w:space="0" w:color="auto"/>\
    <w:right w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:insideH w:val="single" w:sz="4" w:space="0" w:color="auto"/>\
    <w:insideV w:val="single" w:sz="4" w:space="0" w:color="auto"/></w:tblBorders></w:tblPr></w:style>\
    <w:style w:type="table" w:styleId="GridTable4-Accent1"><w:name w:val="Grid Table 4 Accent 1"/>\
    <w:basedOn w:val="TableNormal"/><w:uiPriority w:val="49"/><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>\
    <w:tblPr><w:tblStyleRowBandSize w:val="1"/><w:tblStyleColBandSize w:val="1"/><w:tblBorders>\
    <w:top w:val="single" w:sz="4" w:space="0" w:color="8EAADB" w:themeColor="accent1" w:themeTint="99"/>\
    <w:insideH w:val="single" w:sz="4" w:space="0" w:color="8EAADB" w:themeColor="accent1" w:themeTint="99"/>\
    </w:tblBorders></w:tblPr>\
    <w:tblStylePr w:type="firstRow"><w:rPr><w:b/><w:bCs/><w:color w:val="FFFFFF" w:themeColor="background1"/></w:rPr>\
    <w:tblPr/><w:tcPr><w:shd w:val="clear" w:color="auto" w:fill="4472C4" w:themeFill="accent1"/></w:tcPr></w:tblStylePr>\
    <w:tblStylePr w:type="band1Horz"><w:tblPr/><w:tcPr><w:shd w:val="clear" w:color="auto" w:fill="D9E2F3" \
    w:themeFill="accent1" w:themeFillTint="33"/></w:tcPr></w:tblStylePr></w:style>\
    </w:styles>
    """

    static let numberingXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <w:numbering \(ns)>\
    <w:abstractNum w:abstractNumId="0" w15:restartNumberingAfterBreak="0"><w:nsid w:val="1A2B3C4D"/>\
    <w:multiLevelType w:val="hybridMultilevel"/><w:tmpl w:val="5E6A2D3C"/>\
    <w:lvl w:ilvl="0" w:tplc="04090001"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="\u{F0B7}"/>\
    <w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr>\
    <w:rPr><w:rFonts w:ascii="Symbol" w:hAnsi="Symbol" w:hint="default"/></w:rPr></w:lvl>\
    <w:lvl w:ilvl="1" w:tplc="04090003" w:tentative="1"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="o"/>\
    <w:lvlJc w:val="left"/><w:pPr><w:ind w:left="1440" w:hanging="360"/></w:pPr>\
    <w:rPr><w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:cs="Courier New" w:hint="default"/></w:rPr></w:lvl>\
    <w:lvl w:ilvl="2" w:tplc="04090005" w:tentative="1"><w:start w:val="1"/><w:numFmt w:val="bullet"/>\
    <w:lvlText w:val="\u{F0A7}"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="2160" w:hanging="360"/></w:pPr>\
    <w:rPr><w:rFonts w:ascii="Wingdings" w:hAnsi="Wingdings" w:hint="default"/></w:rPr></w:lvl></w:abstractNum>\
    <w:abstractNum w:abstractNumId="1"><w:nsid w:val="2B3C4D5E"/><w:multiLevelType w:val="multilevel"/>\
    <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/>\
    <w:pPr><w:ind w:left="360" w:hanging="360"/></w:pPr></w:lvl>\
    <w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:isLgl/><w:lvlText w:val="%1.%2."/>\
    <w:lvlJc w:val="left"/><w:pPr><w:ind w:left="792" w:hanging="432"/></w:pPr></w:lvl>\
    <w:lvl w:ilvl="2"><w:start w:val="1"/><w:numFmt w:val="lowerRoman"/><w:lvlRestart w:val="1"/><w:suff w:val="space"/>\
    <w:lvlText w:val="%3)"/><w:lvlJc w:val="right"/><w:pPr><w:ind w:left="1224" w:hanging="504"/></w:pPr>\
    <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/></w:rPr></w:lvl></w:abstractNum>\
    <w:abstractNum w:abstractNumId="2"><w:nsid w:val="3C4D5E6F"/><w:multiLevelType w:val="hybridMultilevel"/>\
    <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="hebrew1"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/>\
    <w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl>\
    <w:lvl w:ilvl="1"><w:start w:val="1"/><mc:AlternateContent><mc:Choice Requires="w14">\
    <w:numFmt w:val="custom" w:format="001, 002, 003, ..."/></mc:Choice><mc:Fallback><w:numFmt w:val="decimal"/>\
    </mc:Fallback></mc:AlternateContent><w:lvlText w:val="%2."/><w:lvlJc w:val="left"/>\
    <w:pPr><w:ind w:left="1440" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>\
    <w:abstractNum w:abstractNumId="3"><w:nsid w:val="4D5E6F70"/><w:multiLevelType w:val="multilevel"/>\
    <w:styleLink w:val="MyList"/><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="upperLetter"/>\
    <w:lvlText w:val="%1)"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="567" w:hanging="567"/></w:pPr></w:lvl>\
    </w:abstractNum>\
    <w:abstractNum w:abstractNumId="4"><w:nsid w:val="5E6F7081"/><w:multiLevelType w:val="multilevel"/>\
    <w:numStyleLink w:val="MyList"/></w:abstractNum>\
    <w:abstractNum w:abstractNumId="9"><w:nsid w:val="0F0F0F0F"/><w:lvl w:ilvl="0"><w:start w:val="1"/>\
    <w:numFmt w:val="upperRoman"/><w:lvlText w:val="%1."/></w:lvl></w:abstractNum>\
    <w:num w:numId="1" w16cid:durableId="1" xmlns:w16cid="http://schemas.microsoft.com/office/word/2016/wordml/cid"><w:abstractNumId w:val="0"/></w:num>\
    <w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>\
    <w:num w:numId="3"><w:abstractNumId w:val="1"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="5"/></w:lvlOverride></w:num>\
    <w:num w:numId="4"><w:abstractNumId w:val="2"/></w:num>\
    <w:num w:numId="5"><w:abstractNumId w:val="3"/></w:num>\
    <w:num w:numId="6"><w:abstractNumId w:val="4"/></w:num>\
    <w:num w:numId="7"><w:abstractNumId w:val="9"/></w:num>\
    </w:numbering>
    """

    /// A final section: A4 portrait, 2.54 cm margins.
    static let sectPr = """
    <w:sectPr w:rsidR="00FC693F" w:rsidRPr="0006063C" w:rsidSect="00034616"><w:pgSz w:w="11906" w:h="16838"/>\
    <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/>\
    <w:cols w:space="708"/><w:docGrid w:linePitch="360"/></w:sectPr>
    """

    static func paragraph(_ text: String, pPr: String = "", rPr: String = "") -> String {
        "<w:p w:rsidR=\"00FC693F\" w:rsidRDefault=\"00FC693F\">\(pPr.isEmpty ? "" : "<w:pPr>\(pPr)</w:pPr>")<w:r>\(rPr.isEmpty ? "" : "<w:rPr>\(rPr)</w:rPr>")<w:t xml:space=\"preserve\">\(text)</w:t></w:r></w:p>"
    }
}

extension DocModel {
    var paragraphs: [DocParagraph] {
        blocks.compactMap { if case .paragraph(let p) = $0 { return p } else { return nil } }
    }
    var tables: [DocTable] {
        blocks.compactMap { if case .table(let t) = $0 { return t } else { return nil } }
    }
}

extension DocRun {
    var text: String? { if case .text(let t) = content { return t } else { return nil } }
}

extension Array where Element == DocBlock {
    var plainText: [String] {
        compactMap { if case .paragraph(let p) = $0 { return p.plainText } else { return nil } }
    }
}
