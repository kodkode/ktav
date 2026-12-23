import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import KtavCore

/// A minimal XML tree for inspecting the parts the writer produces.
final class XNode {
    let name: String
    let attributes: [String: String]
    var children: [XNode] = []
    var text = ""
    weak var parent: XNode?

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(_ attribute: String) -> String? { attributes[attribute] }

    var childNames: [String] { children.map(\.name) }

    /// Descendants with this name, depth first (not including self).
    func all(_ name: String) -> [XNode] {
        var out: [XNode] = []
        for c in children {
            if c.name == name { out.append(c) }
            out += c.all(name)
        }
        return out
    }

    func first(_ name: String) -> XNode? { children.first { $0.name == name } ?? all(name).first }
    func child(_ name: String) -> XNode? { children.first { $0.name == name } }

    /// All text below this node.
    var allText: String { text + children.map(\.allText).joined() }

    /// Concatenated `w:t` text below this node.
    var wordText: String { (name == "w:t" ? text : "") + children.map(\.wordText).joined() }

    static func parse(_ data: Data) -> XNode? {
        let delegate = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.root
    }

    static func parse(_ string: String) -> XNode? { parse(Data(string.utf8)) }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XNode?
        var stack: [XNode] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let node = XNode(name: elementName, attributes: attributeDict)
            node.parent = stack.last
            stack.last?.children.append(node)
            if root == nil { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            stack.removeLast()
        }
    }
}

/// A written .docx, opened for inspection.
struct WrittenDocx {
    let data: Data
    let zip: ZipReader

    init(_ model: DocModel) {
        data = DocxWriter().write(model, now: Date(timeIntervalSince1970: 0))
        zip = ZipReader(data: data)!
    }

    func string(_ part: String) -> String? { zip.contents(of: part).map { String(decoding: $0, as: UTF8.self) } }
    func xml(_ part: String) -> XNode? { zip.contents(of: part).flatMap(XNode.parse) }
}

/// ECMA-376 child sequences of the elements the writer emits. Names sharing an index (`|`) may
/// appear in any order relative to each other.
enum SchemaOrder {
    static let sequences: [String: [String]] = [
        "w:pPr": ["w:pStyle", "w:keepNext", "w:keepLines", "w:pageBreakBefore", "w:framePr", "w:widowControl",
                  "w:numPr", "w:suppressLineNumbers", "w:pBdr", "w:shd", "w:tabs", "w:suppressAutoHyphens",
                  "w:kinsoku", "w:wordWrap", "w:overflowPunct", "w:topLinePunct", "w:autoSpaceDE", "w:autoSpaceDN",
                  "w:bidi", "w:adjustRightInd", "w:snapToGrid", "w:spacing", "w:ind", "w:contextualSpacing",
                  "w:mirrorIndents", "w:suppressOverlap", "w:jc", "w:textDirection", "w:textAlignment",
                  "w:textboxTightWrap", "w:outlineLvl", "w:divId", "w:cnfStyle", "w:rPr", "w:sectPr", "w:pPrChange"],
        "w:rPr": ["w:ins|w:del|w:moveFrom|w:moveTo", "w:rStyle", "w:rFonts", "w:b", "w:bCs", "w:i", "w:iCs", "w:caps",
                  "w:smallCaps", "w:strike", "w:dstrike", "w:outline", "w:shadow", "w:emboss", "w:imprint",
                  "w:noProof", "w:snapToGrid", "w:vanish", "w:webHidden", "w:color", "w:spacing", "w:w", "w:kern",
                  "w:position", "w:sz", "w:szCs", "w:highlight", "w:u", "w:effect", "w:bdr", "w:shd", "w:fitText",
                  "w:vertAlign", "w:rtl", "w:cs", "w:em", "w:lang", "w:eastAsianLayout", "w:specVanish", "w:oMath",
                  "w:rPrChange"],
        "w:tblPr": ["w:tblStyle", "w:tblpPr", "w:tblOverlap", "w:bidiVisual", "w:tblStyleRowBandSize",
                    "w:tblStyleColBandSize", "w:tblW", "w:jc", "w:tblCellSpacing", "w:tblInd", "w:tblBorders",
                    "w:shd", "w:tblLayout", "w:tblCellMar", "w:tblLook", "w:tblCaption", "w:tblDescription"],
        "w:tcPr": ["w:cnfStyle", "w:tcW", "w:gridSpan", "w:hMerge", "w:vMerge", "w:tcBorders", "w:shd", "w:noWrap",
                   "w:tcMar", "w:textDirection", "w:tcFitText", "w:vAlign", "w:hideMark"],
        "w:sectPr": ["w:headerReference|w:footerReference", "w:footnotePr", "w:endnotePr", "w:type", "w:pgSz",
                     "w:pgMar", "w:paperSrc", "w:pgBorders", "w:lnNumType", "w:pgNumType", "w:cols", "w:formProt",
                     "w:vAlign", "w:noEndnote", "w:titlePg", "w:textDirection", "w:bidi", "w:rtlGutter", "w:docGrid",
                     "w:printerSettings", "w:sectPrChange"],
        "w:style": ["w:name", "w:aliases", "w:basedOn", "w:next", "w:link", "w:autoRedefine", "w:hidden",
                    "w:uiPriority", "w:semiHidden", "w:unhideWhenUsed", "w:qFormat", "w:locked", "w:personal",
                    "w:personalCompose", "w:personalReply", "w:rsid", "w:pPr", "w:rPr", "w:tblPr", "w:trPr",
                    "w:tcPr", "w:tblStylePr"],
        "w:lvl": ["w:start", "w:numFmt", "w:lvlRestart", "w:pStyle", "w:isLgl", "w:suff", "w:lvlText",
                  "w:lvlPicBulletId", "w:legacy", "w:lvlJc", "w:pPr", "w:rPr"],
        "w:abstractNum": ["w:nsid", "w:multiLevelType", "w:tmpl", "w:name", "w:styleLink", "w:numStyleLink", "w:lvl"],
        "w:num": ["w:abstractNumId", "w:lvlOverride"],
        "w:lvlOverride": ["w:startOverride", "w:lvl"],
        "w:numbering": ["w:numPicBullet", "w:abstractNum", "w:num", "w:numIdMacAtCleanup"],
        "w:styles": ["w:docDefaults", "w:latentStyles", "w:style"],
        "w:docDefaults": ["w:rPrDefault", "w:pPrDefault"],
        "w:pBdr": ["w:top", "w:left", "w:bottom", "w:right", "w:between", "w:bar"],
        "w:tcBorders": ["w:top", "w:start", "w:left", "w:bottom", "w:end", "w:right", "w:insideH", "w:insideV",
                        "w:tl2br", "w:tr2bl"],
        "w:trPr": ["w:cnfStyle", "w:divId", "w:gridBefore", "w:gridAfter", "w:wBefore", "w:wAfter", "w:cantSplit",
                   "w:trHeight", "w:tblHeader", "w:tblCellSpacing", "w:jc", "w:hidden"],
        "w:cols": ["w:col"],
        "w:pgBorders": ["w:top", "w:left", "w:bottom", "w:right"],
        // Empty elements.
        "w:tblpPr": [], "w:lnNumType": [], "w:cantSplit": [], "w:fldChar": ["w:ffData"],
        "pic:spPr": ["a:xfrm", "a:custGeom|a:prstGeom", "a:noFill|a:solidFill|a:gradFill|a:blipFill|a:pattFill|a:grpFill",
                     "a:ln", "a:effectLst|a:effectDag", "a:scene3d", "a:sp3d", "a:extLst"],
        "a:xfrm": ["a:off", "a:ext"],
        "wp:anchor": ["wp:simplePos", "wp:positionH", "wp:positionV", "wp:extent", "wp:effectExtent",
                      "wp:wrapNone|wp:wrapSquare|wp:wrapTight|wp:wrapThrough|wp:wrapTopAndBottom", "wp:docPr",
                      "wp:cNvGraphicFramePr", "a:graphic"],
        "wp:inline": ["wp:extent", "wp:effectExtent", "wp:docPr", "wp:cNvGraphicFramePr", "a:graphic"],
        "pic:blipFill": ["a:blip", "a:srcRect", "a:tile|a:stretch"],
        "w:tbl": ["w:tblPr", "w:tblGrid", "w:tr"],
        "w:tr": ["w:tblPrEx", "w:trPr", "w:tc"],
        "w:tblBorders": ["w:top", "w:start", "w:left", "w:bottom", "w:end", "w:right", "w:insideH", "w:insideV"],
        "w:tblCellMar": ["w:top", "w:start", "w:left", "w:bottom", "w:end", "w:right"],
        "w:numPr": ["w:ilvl", "w:numId"],
        "w:footnotePr": ["w:pos", "w:numFmt", "w:numStart", "w:numRestart", "w:footnote"],
        "w:endnotePr": ["w:pos", "w:numFmt", "w:numStart", "w:numRestart", "w:endnote"],
        "w:settings": ["w:writeProtection", "w:view", "w:zoom", "w:removePersonalInformation", "w:removeDateAndTime",
                       "w:doNotDisplayPageBoundaries", "w:displayBackgroundShape", "w:printPostScriptOverText",
                       "w:printFractionalCharacterWidth", "w:printFormsData", "w:embedTrueTypeFonts",
                       "w:embedSystemFonts", "w:saveSubsetFonts", "w:saveFormsData", "w:mirrorMargins",
                       "w:alignBordersAndEdges", "w:bordersDoNotSurroundHeader", "w:bordersDoNotSurroundFooter",
                       "w:gutterAtTop", "w:hideSpellingErrors", "w:hideGrammaticalErrors", "w:activeWritingStyle",
                       "w:proofState", "w:formsDesign", "w:attachedTemplate", "w:linkStyles",
                       "w:stylePaneFormatFilter", "w:stylePaneSortMethod", "w:documentType", "w:mailMerge",
                       "w:revisionView", "w:trackRevisions", "w:doNotTrackMoves", "w:doNotTrackFormatting",
                       "w:documentProtection", "w:autoFormatOverride", "w:styleLockTheme", "w:styleLockQFSet",
                       "w:defaultTabStop", "w:autoHyphenation", "w:consecutiveHyphenLimit", "w:hyphenationZone",
                       "w:doNotHyphenateCaps", "w:showEnvelope", "w:summaryLength", "w:clickAndTypeStyle",
                       "w:defaultTableStyle", "w:evenAndOddHeaders", "w:bookFoldRevPrinting", "w:bookFoldPrinting",
                       "w:bookFoldPrintingSheets", "w:drawingGridHorizontalSpacing", "w:drawingGridVerticalSpacing",
                       "w:displayHorizontalDrawingGridEvery", "w:displayVerticalDrawingGridEvery",
                       "w:doNotUseMarginsForDrawingGridOrigin", "w:drawingGridHorizontalOrigin",
                       "w:drawingGridVerticalOrigin", "w:doNotShadeFormData", "w:noPunctuationKerning",
                       "w:characterSpacingControl", "w:printTwoOnOne", "w:strictFirstAndLastChars",
                       "w:noLineBreaksAfter", "w:noLineBreaksBefore", "w:savePreviewPicture",
                       "w:doNotValidateAgainstSchema", "w:saveInvalidXml", "w:ignoreMixedContent",
                       "w:alwaysShowPlaceholderText", "w:doNotDemarcateInvalidXml", "w:saveXmlDataOnly",
                       "w:useXSLTWhenSaving", "w:saveThroughXslt", "w:showXMLTags", "w:alwaysMergeEmptyNamespace",
                       "w:updateFields", "w:hdrShapeDefaults", "w:footnotePr", "w:endnotePr", "w:compat",
                       "w:docVars", "w:rsids", "m:mathPr", "w:attachedSchema", "w:themeFontLang",
                       "w:clrSchemeMapping", "w:doNotIncludeSubdocsInStats", "w:doNotAutoCompressPictures",
                       "w:forceUpgrade", "w:captions", "w:readModeInkLockDown", "w:smartTagType",
                       "sl:schemaLibrary", "w:shapeDefaults", "w:doNotEmbedSmartTags", "w:decimalSymbol",
                       "w:listSeparator"],
    ]

    /// Violations of the sequences (unknown children and children out of order) below `root`.
    static func violations(in root: XNode, part: String = "") -> [String] {
        var errors: [String] = []
        func visit(_ n: XNode) {
            if let seq = sequences[n.name] {
                var lastIndex = -1
                var lastName = ""
                for c in n.children {
                    guard let idx = seq.firstIndex(where: { $0.split(separator: "|").contains(Substring(c.name)) }) else {
                        errors.append("\(part): unknown <\(c.name)> in <\(n.name)>")
                        continue
                    }
                    if idx < lastIndex { errors.append("\(part): <\(c.name)> after <\(lastName)> in <\(n.name)>") }
                    // Elements of a sequence occur once, except repeatable ones.
                    let repeatable: Set<String> = ["w:style", "w:lvl", "w:abstractNum", "w:num", "w:lvlOverride",
                                                   "w:tr", "w:tc", "w:headerReference", "w:footerReference",
                                                   "w:footnote", "w:endnote", "w:ins", "w:del", "w:col"]
                    if idx == lastIndex && !repeatable.contains(c.name) && !seq[idx].contains("|") {
                        errors.append("\(part): repeated <\(c.name)> in <\(n.name)>")
                    }
                    lastIndex = max(lastIndex, idx)
                    lastName = c.name
                }
            }
            n.children.forEach(visit)
        }
        visit(root)
        return errors + fieldViolations(in: root, part: part)
    }

    /// Complex fields must be balanced: `begin`, instruction text, `separate` (optional), `end`,
    /// nested properly, within one part.
    static func fieldViolations(in root: XNode, part: String = "") -> [String] {
        var errors: [String] = []
        var stack: [Bool] = []   // per open field: in its result (after separate)?
        func visit(_ n: XNode) {
            switch n.name {
            case "w:fldChar":
                switch n["w:fldCharType"] ?? "" {
                case "begin": stack.append(false)
                case "separate":
                    if stack.last == false { stack[stack.count - 1] = true } else { errors.append("\(part): stray separate") }
                case "end":
                    if stack.popLast() == nil { errors.append("\(part): end without begin") }
                default: errors.append("\(part): unknown fldCharType")
                }
            case "w:instrText":
                if stack.last != false { errors.append("\(part): instrText outside a field instruction") }
            default:
                break
            }
            n.children.forEach(visit)
        }
        visit(root)
        if !stack.isEmpty { errors.append("\(part): \(stack.count) field(s) not closed") }
        return errors
    }
}
