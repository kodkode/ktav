import AppKit
import KtavCore

// Custom attributes Ktav stores in the editor's NSTextStorage, beyond what AppKit understands.
//
// Paragraph-level attributes (.ktavStyle, .ktavList, .ktavParagraphExtras) apply to a whole
// paragraph, like .paragraphStyle: always read them at the paragraph's first character, and set
// them on the full paragraph range including its paragraph break.

extension NSAttributedString.Key {
    /// String: id of the paragraph style (`DocStyle.id`, e.g. "Heading1"). Paragraph-level.
    static let ktavStyle = NSAttributedString.Key("KtavParagraphStyle")
    /// String: id of a character style (`DocStyle.id`, e.g. "Strong"). Character-level.
    static let ktavCharacterStyle = NSAttributedString.Key("KtavCharacterStyle")
    /// KtavListAttribute: the paragraph is a list item. Paragraph-level. The marker ("1.", "•")
    /// is not part of the text; `KtavLayoutManager` draws it in the paragraph's hanging indent.
    static let ktavList = NSAttributedString.Key("KtavList")
    /// KtavParagraphExtras: Word paragraph properties NSParagraphStyle can't hold. Paragraph-level.
    static let ktavParagraphExtras = NSAttributedString.Key("KtavParagraphExtras")
    /// KtavRunExtras: Word character properties AppKit can't hold (caps, small caps…).
    static let ktavRunExtras = NSAttributedString.Key("KtavRunExtras")
    /// String: a computed field on placeholder text in headers/footers (and rarely the body); the
    /// text is replaced by the page number / count when the page is drawn. Encoding (see
    /// `HeaderFooterFields.encode`): the field kind "PAGE", "NUMPAGES" or "SECTIONPAGES",
    /// optionally followed by "|" and a `DocNumberFormat` raw value for the field's own number
    /// format, e.g. "PAGE|upperRoman" (Word's `PAGE \* ROMAN`). Without a format, PAGE uses the
    /// section's page-number format (`HeaderFooterOptions.pageNumberFormat`), the others decimal.
    static let ktavField = NSAttributedString.Key("KtavField")
    /// KtavFontAlias: the run's font was substituted (e.g. Calibri isn't installed); saving writes the
    /// original family back while the run still uses the substitute.
    static let ktavFontAlias = NSAttributedString.Key("KtavFontAlias")
    /// KtavNoteAttribute: footnote/endnote reference mark (the character is the visible number).
    static let ktavNote = NSAttributedString.Key("KtavNote")
    /// String: internal link target (bookmark name) for links inside the document. Clicking the
    /// link selects the paragraph whose `KtavParagraphExtras.bookmarks` holds the name.
    static let ktavAnchor = NSAttributedString.Key("KtavAnchor")
    /// KtavImageInfo: Word picture properties (alt text, cropping, floating anchor) on an image's
    /// attachment character, passed through to the saved file. Character-level.
    static let ktavImageInfo = NSAttributedString.Key("KtavImageInfo")
    /// KtavComplexFieldAttribute: the character is part of the shown result of a Word field Ktav
    /// doesn't compute (TOC, REF, PAGEREF, SEQ, DATE, MERGEFIELD…; `DocRun.complexField`). Saving
    /// wraps the result in the field again, so Word can still update it. Typing inside the result
    /// keeps it; typing right after the field doesn't extend it. Character-level.
    static let ktavComplexField = NSAttributedString.Key("KtavComplexField")
}

/// A paragraph's place in a list. Immutable; the list definition travels with the paragraph so
/// copy/paste between documents keeps the numbering format.
final class KtavListAttribute: NSObject {
    let list: DocList
    let level: Int

    init(list: DocList, level: Int) {
        self.list = list
        self.level = max(0, min(8, level))
    }

    var listId: Int { list.id }
    var levelDefinition: DocListLevel { list.level(level) }
    var ref: DocListRef { DocListRef(listId: list.id, level: level) }

    /// The same list at another level.
    func with(level: Int) -> KtavListAttribute { KtavListAttribute(list: list, level: level) }

    override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? KtavListAttribute else { return false }
        return o === self || (o.level == level && o.list == list)
    }

    override var hash: Int {
        var h = Hasher()
        h.combine(list.id)
        h.combine(level)
        return h.finalize()
    }

    override var description: String { "KtavList(id: \(list.id), level: \(level))" }
}

/// Paragraph properties from Word that NSParagraphStyle doesn't model.
///
/// Immutable. Code that changes one property must carry all the others over (use `with(…)` or
/// `withoutBreaks()`), or sections, borders and bookmarks are lost.
final class KtavParagraphExtras: NSObject {
    let keepWithNext: Bool
    let keepLinesTogether: Bool
    let pageBreakBefore: Bool
    let contextualSpacing: Bool
    /// Paragraph background (`w:shd`). Shown by the paragraph's `KtavParagraphBlock`.
    let shadingHex: String?
    let sectionBreak: DocSectionBreak?
    /// Formatting of the paragraph mark, when it differs from the text (e.g. an empty paragraph).
    let markRun: DocRun?
    /// Full properties of the section ending at this paragraph (opaque, given back on save; only
    /// kept together with `sectionBreak`).
    let section: DocSection?
    /// Paragraph borders as in the file (style borders included). Drawn by the paragraph's
    /// `KtavParagraphBlock`; saved from here.
    let borders: DocBorders?
    /// Bookmarks starting in this paragraph (targets of `.ktavAnchor` links).
    let bookmarks: [String]
    /// Tab stops shown at another position than the file's (pulled in to the right margin):
    /// shown position in twips (`Int((location * 20).rounded())`) → the file's position in points.
    let tabOriginalPositions: [Int: Double]
    /// A list paragraph's own first-line indent, when it differs from its level's hanging indent.
    let listIndent: ListIndentOverride?
    /// Indents NSParagraphStyle can't show (negative ones), with the values shown instead.
    let originalIndents: OriginalIndents?

    struct ListIndentOverride: Equatable {
        /// List level and start indent the override belongs to (another level or indent drops it).
        var level: Int
        var startIndent: Double
        var firstLineIndent: Double
    }

    struct OriginalIndents: Equatable {
        /// The file's start / first-line indents, used while the paragraph style still shows
        /// `shownHead` / `shownFirst` (nil = not clamped).
        var start: Double?
        var firstLine: Double?
        var shownHead: Double
        var shownFirst: Double
        /// The file's (negative) end indent, used while the paragraph style's tail indent is 0.
        var end: Double?
    }

    init(keepWithNext: Bool = false, keepLinesTogether: Bool = false, pageBreakBefore: Bool = false,
         contextualSpacing: Bool = false, shadingHex: String? = nil, sectionBreak: DocSectionBreak? = nil,
         markRun: DocRun? = nil, section: DocSection? = nil, borders: DocBorders? = nil, bookmarks: [String] = [],
         tabOriginalPositions: [Int: Double] = [:], listIndent: ListIndentOverride? = nil,
         originalIndents: OriginalIndents? = nil) {
        self.keepWithNext = keepWithNext
        self.keepLinesTogether = keepLinesTogether
        self.pageBreakBefore = pageBreakBefore
        self.contextualSpacing = contextualSpacing
        self.shadingHex = shadingHex
        self.sectionBreak = sectionBreak
        self.markRun = markRun
        self.section = sectionBreak == nil ? nil : section
        self.borders = (borders?.isEmpty ?? true) ? nil : borders
        self.bookmarks = bookmarks
        self.tabOriginalPositions = tabOriginalPositions
        self.listIndent = listIndent
        self.originalIndents = originalIndents
    }

    /// - Parameters:
    ///   - level: the paragraph's list level (list paragraphs), to keep a first-line indent of its own.
    ///   - tabOriginalPositions: see the property.
    convenience init(_ p: DocParagraph, level: DocListLevel? = nil, tabOriginalPositions: [Int: Double] = [:]) {
        var listIndent: ListIndentOverride?
        if let ref = p.list, let level, abs(p.firstLineIndent + level.hanging) > 0.01 {
            listIndent = ListIndentOverride(level: ref.level, startIndent: max(0, p.startIndent),
                                            firstLineIndent: p.firstLineIndent)
        }
        var original: OriginalIndents?
        let shownHead = max(0, p.startIndent)
        let shownFirst = p.list != nil ? shownHead : max(0, shownHead + p.firstLineIndent)
        let clampsStart = p.startIndent < 0 || (p.list == nil && p.startIndent + p.firstLineIndent < 0)
        if clampsStart || p.endIndent < 0 {
            original = OriginalIndents(start: clampsStart ? p.startIndent : nil,
                                       firstLine: clampsStart && p.list == nil ? p.firstLineIndent : nil,
                                       shownHead: shownHead, shownFirst: shownFirst,
                                       end: p.endIndent < 0 ? p.endIndent : nil)
        }
        self.init(keepWithNext: p.keepWithNext, keepLinesTogether: p.keepLinesTogether,
                  pageBreakBefore: p.pageBreakBefore, contextualSpacing: p.contextualSpacing,
                  shadingHex: p.shadingHex, sectionBreak: p.sectionBreak, markRun: p.markRun,
                  section: p.section, borders: p.borders, bookmarks: p.bookmarks,
                  tabOriginalPositions: tabOriginalPositions, listIndent: listIndent, originalIndents: original)
    }

    /// True when nothing is set (no need to store the attribute).
    var isEmpty: Bool {
        !keepWithNext && !keepLinesTogether && !pageBreakBefore && !contextualSpacing && shadingHex == nil
            && sectionBreak == nil && markRun == nil && borders == nil && bookmarks.isEmpty
            && tabOriginalPositions.isEmpty && listIndent == nil && originalIndents == nil
    }

    /// Copies the properties `DocParagraph` holds directly. Tab positions and indents are restored
    /// by `AttributeMapping.paragraph(from:…)`, which compares them with the paragraph style.
    func apply(to p: inout DocParagraph) {
        p.keepWithNext = keepWithNext
        p.keepLinesTogether = keepLinesTogether
        p.pageBreakBefore = pageBreakBefore
        p.contextualSpacing = contextualSpacing
        p.shadingHex = shadingHex
        p.sectionBreak = sectionBreak
        p.section = sectionBreak == nil ? nil : section
        p.markRun = markRun
        p.borders = borders
        p.bookmarks = bookmarks
    }

    /// The same extras with other values (nil arguments keep the current ones; `.some(nil)`
    /// clears an optional one); nil when nothing is left. Clearing `sectionBreak` drops `section`.
    func with(keepWithNext: Bool? = nil, keepLinesTogether: Bool? = nil, pageBreakBefore: Bool? = nil,
              contextualSpacing: Bool? = nil, shadingHex: String?? = nil, sectionBreak: DocSectionBreak?? = nil,
              markRun: DocRun?? = nil, section: DocSection?? = nil, borders: DocBorders?? = nil,
              bookmarks: [String]? = nil, tabOriginalPositions: [Int: Double]? = nil,
              listIndent: ListIndentOverride?? = nil, originalIndents: OriginalIndents?? = nil) -> KtavParagraphExtras? {
        let e = KtavParagraphExtras(keepWithNext: keepWithNext ?? self.keepWithNext,
                                    keepLinesTogether: keepLinesTogether ?? self.keepLinesTogether,
                                    pageBreakBefore: pageBreakBefore ?? self.pageBreakBefore,
                                    contextualSpacing: contextualSpacing ?? self.contextualSpacing,
                                    shadingHex: shadingHex ?? self.shadingHex,
                                    sectionBreak: sectionBreak ?? self.sectionBreak,
                                    markRun: markRun ?? self.markRun, section: section ?? self.section,
                                    borders: borders ?? self.borders, bookmarks: bookmarks ?? self.bookmarks,
                                    tabOriginalPositions: tabOriginalPositions ?? self.tabOriginalPositions,
                                    listIndent: listIndent ?? self.listIndent,
                                    originalIndents: originalIndents ?? self.originalIndents)
        return e.isEmpty ? nil : e
    }

    /// `e` (or empty extras when nil) with one contextual-spacing flag; nil when nothing is set.
    static func updating(_ e: KtavParagraphExtras?, contextualSpacing: Bool) -> KtavParagraphExtras? {
        (e ?? KtavParagraphExtras()).with(contextualSpacing: contextualSpacing)
    }

    /// The extras of a paragraph whose formatting is replaced by `fresh` (a paragraph style, Clear
    /// Formatting, the format painter): the paragraph formatting comes from `fresh`, while the
    /// paragraph's own section break (with the section's properties) and bookmarks — which are
    /// not formatting — stay those of `old`. Nil when empty.
    static func restyled(_ fresh: KtavParagraphExtras?, keeping old: KtavParagraphExtras?) -> KtavParagraphExtras? {
        (fresh ?? KtavParagraphExtras()).with(sectionBreak: .some(old?.sectionBreak), section: .some(old?.section),
                                              bookmarks: old?.bookmarks ?? [])
    }

    /// Without page/section breaks (text going into a header, footer or note); nil when empty.
    func withoutBreaks() -> KtavParagraphExtras? {
        with(pageBreakBefore: false, sectionBreak: .some(nil))
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? KtavParagraphExtras else { return false }
        if o === self { return true }
        return o.keepWithNext == keepWithNext && o.keepLinesTogether == keepLinesTogether
            && o.pageBreakBefore == pageBreakBefore && o.contextualSpacing == contextualSpacing
            && o.shadingHex == shadingHex && o.sectionBreak == sectionBreak && o.markRun == markRun
            && o.borders == borders && o.bookmarks == bookmarks && o.tabOriginalPositions == tabOriginalPositions
            && o.listIndent == listIndent && o.originalIndents == originalIndents && o.section == section
    }

    override var hash: Int {
        var h = Hasher()
        h.combine(keepWithNext); h.combine(keepLinesTogether); h.combine(pageBreakBefore)
        h.combine(contextualSpacing); h.combine(shadingHex); h.combine(bookmarks)
        h.combine(borders == nil); h.combine(sectionBreak)
        return h.finalize()
    }
}

/// Character properties from Word that AppKit attributes don't model.
///
/// Immutable; code that changes one property must carry the others over (`withNominalSize(_:)`).
final class KtavRunExtras: NSObject {
    let allCaps: Bool
    let smallCaps: Bool
    let doubleStrikethrough: Bool
    /// For superscript/subscript text (`.superscript` ≠ 0): the size the text has in the document.
    /// Ktav shows such text at about 2/3 of it, as Word does; Word stores the full size.
    let scriptNominalSize: Double?
    /// Hidden text (`w:vanish`): no glyphs on screen or in print; shown with a dotted underline
    /// while formatting marks are shown (`PagedTextEngine`'s glyph generation).
    let hidden: Bool
    /// Complex-script font and size of the run (`w:rFonts w:cs`, `w:szCs`), written back as read.
    let csFontFamily: String?
    let csFontSize: Double?
    /// Character shading (`w:shd`), "RRGGBB". Shown as `.backgroundColor` when the run has no
    /// highlight; saved as shading while `.backgroundColor` still shows it.
    let shadingHex: String?

    init(allCaps: Bool = false, smallCaps: Bool = false, doubleStrikethrough: Bool = false,
         scriptNominalSize: Double? = nil, hidden: Bool = false, csFontFamily: String? = nil,
         csFontSize: Double? = nil, shadingHex: String? = nil) {
        self.allCaps = allCaps
        self.smallCaps = smallCaps
        self.doubleStrikethrough = doubleStrikethrough
        self.scriptNominalSize = scriptNominalSize
        self.hidden = hidden
        self.csFontFamily = csFontFamily
        self.csFontSize = csFontSize
        self.shadingHex = shadingHex
    }

    var isEmpty: Bool {
        !allCaps && !smallCaps && !doubleStrikethrough && scriptNominalSize == nil && !hidden
            && csFontFamily == nil && csFontSize == nil && shadingHex == nil
    }

    /// The same extras with another nominal size for super/subscript text; nil when empty.
    func withNominalSize(_ size: Double?) -> KtavRunExtras? {
        with(scriptNominalSize: .some(size))
    }

    /// The same extras with other values (nil arguments keep the current ones; `.some(nil)`
    /// clears an optional one); nil when nothing is left.
    func with(allCaps: Bool? = nil, smallCaps: Bool? = nil, doubleStrikethrough: Bool? = nil,
              scriptNominalSize: Double?? = nil, hidden: Bool? = nil, csFontFamily: String?? = nil,
              csFontSize: Double?? = nil, shadingHex: String?? = nil) -> KtavRunExtras? {
        let e = KtavRunExtras(allCaps: allCaps ?? self.allCaps, smallCaps: smallCaps ?? self.smallCaps,
                              doubleStrikethrough: doubleStrikethrough ?? self.doubleStrikethrough,
                              scriptNominalSize: scriptNominalSize ?? self.scriptNominalSize,
                              hidden: hidden ?? self.hidden, csFontFamily: csFontFamily ?? self.csFontFamily,
                              csFontSize: csFontSize ?? self.csFontSize, shadingHex: shadingHex ?? self.shadingHex)
        return e.isEmpty ? nil : e
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? KtavRunExtras else { return false }
        if o === self { return true }
        return o.allCaps == allCaps && o.smallCaps == smallCaps && o.doubleStrikethrough == doubleStrikethrough
            && o.scriptNominalSize == scriptNominalSize && o.hidden == hidden && o.csFontFamily == csFontFamily
            && o.csFontSize == csFontSize && o.shadingHex == shadingHex
    }

    override var hash: Int {
        (allCaps ? 1 : 0) | (smallCaps ? 2 : 0) | (doubleStrikethrough ? 4 : 0) | (hidden ? 8 : 0)
            | (shadingHex == nil ? 0 : 16)
    }
}

/// Word picture properties Ktav doesn't edit, on the image's attachment character. Valid only for
/// the attachment it was made for: typing after a picture copies attributes, and must not give
/// these properties to another picture.
final class KtavImageInfo: NSObject {
    weak var attachment: NSTextAttachment?
    /// `wp:docPr descr`.
    let altText: String?
    /// `a:srcRect`: the attachment cell shows the cropped part; the file wrapper keeps the whole picture.
    let crop: DocImageCrop?
    /// A floating picture's `wp:anchor` (shown inline), written back unchanged.
    let anchor: DocImageAnchor?
    /// Rotation (degrees, clockwise) and mirroring; shown unrotated, written back unchanged.
    let rotation: Double
    let flipHorizontal: Bool
    let flipVertical: Bool

    init(attachment: NSTextAttachment, altText: String?, crop: DocImageCrop?, anchor: DocImageAnchor?,
         rotation: Double = 0, flipHorizontal: Bool = false, flipVertical: Bool = false) {
        self.attachment = attachment
        self.altText = altText
        self.crop = crop
        self.anchor = anchor
        self.rotation = rotation.isFinite ? rotation : 0
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
    }

    var isEmpty: Bool {
        (altText ?? "").isEmpty && crop == nil && anchor == nil && rotation == 0 && !flipHorizontal && !flipVertical
    }

    /// The info for `attachment`, or nil when `value` belongs to another picture.
    static func info(_ value: Any?, for attachment: NSTextAttachment) -> KtavImageInfo? {
        guard let info = value as? KtavImageInfo, info.attachment === attachment else { return nil }
        return info
    }
}

/// The font family a document asked for, when Ktav displays a substitute instead.
final class KtavFontAlias: NSObject {
    /// Family written in the file (e.g. "Calibri").
    let original: String
    /// Family used on screen (e.g. "Helvetica Neue").
    let substitute: String

    init(original: String, substitute: String) {
        self.original = original
        self.substitute = substitute
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? KtavFontAlias else { return false }
        return o.original == original && o.substitute == substitute
    }

    override var hash: Int { original.hashValue ^ substitute.hashValue }
}

/// A footnote or endnote, attached to its reference mark.
final class KtavNoteAttribute: NSObject {
    let kind: DocNote.Kind
    /// The note's content as editor text (paragraph attributes included).
    let content: NSAttributedString

    init(kind: DocNote.Kind, content: NSAttributedString) {
        self.kind = kind
        self.content = content
    }

    /// Each note is its own object (the importer and the editor make one per note): two adjacent
    /// notes with the same text must stay two attribute runs, or saving would write one note.
    override func isEqual(_ object: Any?) -> Bool { (object as AnyObject?) === self }

    override var hash: Int { ObjectIdentifier(self).hashValue }
}

/// A Word field kept as its shown result (`DocRun.complexField`), on the result's characters.
/// Consecutive characters with equal attributes (same id and instruction) form one field.
final class KtavComplexFieldAttribute: NSObject {
    let id: Int
    let instruction: String

    init(_ field: DocComplexField) {
        id = field.id
        instruction = field.instruction
    }

    var field: DocComplexField { DocComplexField(id: id, instruction: instruction) }

    override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? KtavComplexFieldAttribute else { return false }
        return o === self || (o.id == id && o.instruction == instruction)
    }

    override var hash: Int { id.hashValue }

    /// Whether text typed in place of `range` belongs to this field: the character after `range`
    /// (past one paragraph break, as a table of contents spans paragraphs) is still its result.
    func continues(after range: NSRange, in text: NSAttributedString) -> Bool {
        let ns = text.string as NSString
        var i = NSMaxRange(range)
        guard i >= 0 else { return false }
        if i < ns.length, [0x0A, 0x0D, 0x2029].contains(ns.character(at: i)) { i += 1 }
        guard i < ns.length else { return false }
        return isEqual(text.attribute(.ktavComplexField, at: i, effectiveRange: nil))
    }
}
