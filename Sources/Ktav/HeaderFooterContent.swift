import AppKit
import KtavCore

// Rich headers and footers (Word model): per area (header / footer) three variants — primary
// (every page, or odd pages), first page and even pages — plus section-level options.
//
// Storage: the document owns one NSTextStorage per slot. The text uses the same attributes as the
// body (fonts, paragraph styles, tables, images, `.ktavField` page-number placeholders). An empty
// storage means "no header/footer" for that slot. Editing happens in place through an
// `EditorTextView` attached to the slot's storage; its typing undo goes to the document's undo
// manager, and structural changes (remove header, insert page number…) are undoable snapshots
// (`KtavDocument.setHeaderFooterText`).

enum HeaderFooterArea: Int, CaseIterable {
    case header, footer
}

enum HeaderFooterKind: Int, CaseIterable {
    case primary, first, even
}

struct HeaderFooterSlot: Hashable {
    var area: HeaderFooterArea
    var kind: HeaderFooterKind

    init(_ area: HeaderFooterArea, _ kind: HeaderFooterKind) {
        self.area = area
        self.kind = kind
    }

    static let all: [HeaderFooterSlot] = HeaderFooterArea.allCases.flatMap { a in
        HeaderFooterKind.allCases.map { HeaderFooterSlot(a, $0) }
    }
}

/// Section-level header/footer options (`w:titlePg`, `w:evenAndOddHeaders`, `w:pgMar w:header/w:footer`,
/// `w:pgNumType w:start`).
struct HeaderFooterOptions: Equatable {
    var differentFirstPage = false
    var evenAndOddHeaders = false
    /// Distance from the top edge of the page to the top of the header, points.
    var headerDistance: Double = 36
    /// Distance from the bottom edge of the page to the bottom of the footer, points.
    var footerDistance: Double = 36
    /// Number of the first page (nil = 1).
    var pageNumberStart: Int?
    /// Number format of page numbers (`w:pgNumType w:fmt`; nil = decimal), used by PAGE fields
    /// without a format of their own.
    var pageNumberFormat: DocNumberFormat?

    var firstPageNumber: Int { pageNumberStart ?? 1 }
}

/// The document's header/footer content. A reference type shared by the document and its
/// windows' page engines; printing works on a `snapshot()`.
final class HeaderFooterContent {
    private var storages: [HeaderFooterSlot: NSTextStorage] = [:]
    var options = HeaderFooterOptions()
    /// Per slot, the file's last paragraph when it was empty (it has no characters in the text):
    /// its formatting is written back for an empty last paragraph (see `DocxImport.text`).
    var trailingParagraphs: [HeaderFooterSlot: DocParagraph] = [:]

    /// Attributes for new header/footer text (the document's Header/Footer paragraph style).
    var defaultAttributesProvider: ((HeaderFooterArea) -> [NSAttributedString.Key: Any])?

    /// Text views used to edit the slots in place, created on first use and kept for the
    /// content's lifetime: the typing undo actions they register in the document's undo manager
    /// keep referring to them after editing ends.
    private var editorViews: [HeaderFooterSlot: EditorTextView] = [:]
    /// Delegate of the editing text views (undo manager, forwarding to the editing engine).
    let textDelegate = HeaderFooterTextDelegate()
    /// The page engine (window) currently showing an editing text view.
    weak var editingEngine: PagedTextEngine?

    init() {
        for slot in HeaderFooterSlot.all { storages[slot] = NSTextStorage() }
    }

    func storage(_ slot: HeaderFooterSlot) -> NSTextStorage {
        if let s = storages[slot] { return s }
        let s = NSTextStorage()
        storages[slot] = s
        return s
    }

    var allStorages: [NSTextStorage] { HeaderFooterSlot.all.map { storage($0) } }

    /// An immutable copy of a slot's text, nil when it is empty.
    func text(_ slot: HeaderFooterSlot) -> NSAttributedString? {
        let s = storage(slot)
        return s.length == 0 ? nil : NSAttributedString(attributedString: s)
    }

    func hasContent(_ area: HeaderFooterArea) -> Bool {
        HeaderFooterKind.allCases.contains { storage(HeaderFooterSlot(area, $0)).length > 0 }
    }

    var isEmpty: Bool { !hasContent(.header) && !hasContent(.footer) }

    var containsFields: Bool { allStorages.contains { HeaderFooterFields.containsFields($0) } }

    /// The slot shown on a page (0-based index). Word picks first / even / primary.
    func slot(for area: HeaderFooterArea, pageIndex: Int) -> HeaderFooterSlot {
        if options.differentFirstPage && pageIndex == 0 { return HeaderFooterSlot(area, .first) }
        if options.evenAndOddHeaders && (options.firstPageNumber + pageIndex) % 2 == 0 {
            return HeaderFooterSlot(area, .even)
        }
        return HeaderFooterSlot(area, .primary)
    }

    func defaultAttributes(_ area: HeaderFooterArea) -> [NSAttributedString.Key: Any] {
        defaultAttributesProvider?(area) ?? TextDefaults.typingAttributes()
    }

    /// Replaces everything (opening a file). Not undoable.
    func replaceAll(texts: [HeaderFooterSlot: NSAttributedString], options newOptions: HeaderFooterOptions,
                    trailingParagraphs trailing: [HeaderFooterSlot: DocParagraph] = [:]) {
        options = newOptions
        trailingParagraphs = trailing
        for slot in HeaderFooterSlot.all {
            let s = storage(slot)
            let new = texts[slot] ?? NSAttributedString()
            if s.length == 0 && new.length == 0 { continue }
            s.setAttributedString(new)
        }
    }

    /// A detached copy (printing, PDF export).
    func snapshot() -> HeaderFooterContent {
        let copy = HeaderFooterContent()
        copy.options = options
        copy.trailingParagraphs = trailingParagraphs
        copy.defaultAttributesProvider = defaultAttributesProvider
        for slot in HeaderFooterSlot.all {
            let s = storage(slot)
            if s.length > 0 { copy.storage(slot).setAttributedString(s) }
        }
        return copy
    }

    /// The text view that edits `slot` in place (created on first use).
    func editorTextView(for slot: HeaderFooterSlot, makeLayoutManager: () -> NSLayoutManager) -> EditorTextView {
        if let tv = editorViews[slot] { return tv }
        let lm = makeLayoutManager()
        lm.usesFontLeading = true
        lm.allowsNonContiguousLayout = false
        let container = NSTextContainer(size: NSSize(width: 400, height: 1_000_000))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        lm.addTextContainer(container)
        storage(slot).addLayoutManager(lm)

        let settings = KtavSettings.shared
        let tv = EditorTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 20), textContainer: container)
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = false
        tv.autoresizingMask = []
        tv.textContainerInset = .zero
        tv.drawsBackground = false
        tv.appearance = NSAppearance(named: .aqua)
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = true
        tv.importsGraphics = true
        tv.allowsImageEditing = true
        tv.allowsUndo = true
        tv.usesFontPanel = true
        tv.usesRuler = false
        tv.usesFindBar = false
        tv.isContinuousSpellCheckingEnabled = settings.spellCheck
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = settings.smartQuotes
        tv.isAutomaticDashSubstitutionEnabled = settings.smartQuotes
        tv.isAutomaticLinkDetectionEnabled = false
        tv.insertionPointColor = .black
        tv.delegate = textDelegate
        editorViews[slot] = tv
        return tv
    }

    /// The editing text view of `slot`, if one was ever created.
    func existingEditorTextView(for slot: HeaderFooterSlot) -> EditorTextView? { editorViews[slot] }

    /// Every editing text view created so far.
    var allEditorTextViews: [EditorTextView] { Array(editorViews.values) }
}

/// Delegate of the header/footer editing text views. Keeps undo in the document's undo manager
/// even while the view is not in a window, and forwards changes to the engine showing it.
final class HeaderFooterTextDelegate: NSObject, NSTextViewDelegate {
    weak var document: NSDocument?
    weak var engine: PagedTextEngine?
    /// Text with page breaks going into a header/footer (rich text pasted from another app):
    /// the breaks are removed once the change is made.
    private var pendingBreakRemoval: (view: NSTextView, range: NSRange)?

    func undoManager(for view: NSTextView) -> UndoManager? {
        document?.undoManager ?? view.window?.undoManager
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        // Undo/redo replay exactly what was recorded (including the removal of pasted breaks).
        if let um = textView.undoManager, um.isUndoing || um.isRedoing { return true }
        if let s = replacementString, s.utf16.contains(0x0C), affectedCharRange.location != NSNotFound {
            pendingBreakRemoval = (textView, NSRange(location: affectedCharRange.location, length: s.utf16.count))
        }
        return true
    }

    func textDidChange(_ notification: Notification) {
        if let pending = pendingBreakRemoval {
            pendingBreakRemoval = nil
            Self.removePageBreaks(in: pending.view, range: pending.range)
        }
        engine?.headerFooterEditorTextDidChange()
    }

    /// Headers and footers have no pages to break: page breaks (U+000C) in `range` are deleted, as
    /// an undoable change grouped with the paste (undo restores them, then undoes the paste).
    static func removePageBreaks(in view: NSTextView, range: NSRange) {
        guard let storage = view.textStorage else { return }
        let r = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        guard r.length > 0 else { return }
        let s = storage.mutableString
        var breaks: [NSRange] = []
        var i = NSMaxRange(r)
        while i > r.location {
            i -= 1
            if s.character(at: i) == 0x0C { breaks.append(NSRange(location: i, length: 1)) }
        }
        guard !breaks.isEmpty else { return }
        let selection = view.selectedRange()
        for b in breaks where NSMaxRange(b) <= storage.length {   // last first: earlier ranges stay valid
            guard view.shouldChangeText(in: b, replacementString: "") else { continue }
            storage.deleteCharacters(in: b)
            view.didChangeText()
        }
        let removedBefore = breaks.filter { $0.location < selection.location }.count
        let location = max(0, min(storage.length, selection.location - removedBefore))
        view.setSelectedRange(NSRange(location: location, length: 0))
    }

    /// Links to bookmarks jump to them in the body; other links open as usual.
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let name = PagedTextEngine.bookmarkName(link: link, storage: textView.textStorage, at: charIndex),
              let engine else { return false }
        engine.endHeaderFooterEditing()
        return engine.revealBookmark(name)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        engine?.headerFooterEditorSelectionDidChange()
    }

    func textViewDidChangeTypingAttributes(_ notification: Notification) {
        engine?.headerFooterEditorSelectionDidChange()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)), let engine, engine.isEditingHeaderFooter {
            engine.endHeaderFooterEditing()
            return true
        }
        return false
    }

    func textView(_ textView: NSTextView, shouldChangeTypingAttributes oldTypingAttributes: [String: Any] = [:],
                  toAttributes newTypingAttributes: [NSAttributedString.Key: Any] = [:]) -> [NSAttributedString.Key: Any] {
        HeaderFooterFields.typingAttributes(newTypingAttributes, in: textView)
    }
}

// MARK: - Fields (page number / page count placeholders)

enum HeaderFooterFields {
    static let page = "PAGE"
    static let pageCount = "NUMPAGES"

    /// The `.ktavField` value of a field: its kind, then "|" and the number format when it has
    /// one ("PAGE", "NUMPAGES", "PAGE|upperRoman", "PAGE|hebrew1"…).
    static func encode(_ kind: DocField.Kind, format: DocNumberFormat?) -> String {
        let name: String
        switch kind {
        case .page: name = page
        case .numPages: name = pageCount
        case .sectionPages: name = "SECTIONPAGES"
        }
        guard let format, format != .decimal, format != .bullet, format != .none else { return name }
        return name + "|" + format.rawValue
    }

    /// Kind and own number format of a `.ktavField` value (unknown kinds count as PAGE).
    static func decode(_ value: String) -> (kind: DocField.Kind, format: DocNumberFormat?) {
        let parts = value.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let kind: DocField.Kind
        switch parts.first.map({ $0.trimmingCharacters(in: .whitespaces).uppercased() }) ?? "" {
        case "NUMPAGES": kind = .numPages
        case "SECTIONPAGES": kind = .sectionPages
        default: kind = .page
        }
        let format = parts.count > 1 ? DocNumberFormat(rawValue: String(parts[1])) : nil
        return (kind, format)
    }

    /// The text of a field on a page. PAGE fields without a format of their own use `pageFormat`
    /// (the section's page-number format).
    static func value(of field: String, page: Int, pages: Int, pageFormat: DocNumberFormat? = nil) -> String {
        let (kind, own) = decode(field)
        let n = kind == .page ? page : pages
        guard let format = own ?? (kind == .page ? pageFormat : nil),
              format != .decimal, format != .bullet, format != .none, n > 0 else { return String(n) }
        let s = ListNumbering.format(n, format)
        return s.isEmpty ? String(n) : s
    }

    static func isPageNumber(_ field: String) -> Bool { decode(field).kind == .page }

    static func containsFields(_ s: NSAttributedString) -> Bool {
        guard s.length > 0 else { return false }
        var found = false
        s.enumerateAttribute(.ktavField, in: NSRange(location: 0, length: s.length), options: []) { v, _, stop in
            if v is String { found = true; stop.pointee = true }
        }
        return found
    }

    /// The text with every field replaced by its value for one page.
    static func substituting(_ s: NSAttributedString, page: Int, pages: Int,
                             pageFormat: DocNumberFormat? = nil) -> NSAttributedString {
        guard s.length > 0 else { return s }
        var fields: [(NSRange, String)] = []
        s.enumerateAttribute(.ktavField, in: NSRange(location: 0, length: s.length), options: []) { v, r, _ in
            if let f = v as? String, r.length > 0 { fields.append((r, f)) }
        }
        guard !fields.isEmpty else { return s }
        let m = NSMutableAttributedString(attributedString: s)
        for (r, f) in fields.reversed() {
            let attrs = m.attributes(at: r.location, effectiveRange: nil)
            let text = value(of: f, page: page, pages: pages, pageFormat: pageFormat)
            m.replaceCharacters(in: r, with: NSAttributedString(string: text, attributes: attrs))
        }
        return m
    }

    /// Typing after a field, a note mark or a picture must not extend it.
    /// - Parameter keepHidden: keep Word's hidden-text flag (only while hidden text is shown, i.e.
    ///   formatting marks are on); otherwise text typed next to hidden text would be invisible.
    /// - Parameter keepComplexField: keep a Word field's `.ktavComplexField` (typing inside its result).
    static func typingAttributesWithoutPlaceholders(_ a: [NSAttributedString.Key: Any], keepHidden: Bool = false,
                                                    keepComplexField: Bool = false) -> [NSAttributedString.Key: Any] {
        var b = a
        if !keepHidden, let e = b[.ktavRunExtras] as? KtavRunExtras, e.hidden {
            if let rest = e.with(hidden: false) { b[.ktavRunExtras] = rest } else { b.removeValue(forKey: .ktavRunExtras) }
        }
        if !keepComplexField { b.removeValue(forKey: .ktavComplexField) }
        guard b[.ktavField] != nil || b[.ktavNote] != nil || b[.ktavImageInfo] != nil else { return b }
        b.removeValue(forKey: .ktavField)
        if b.removeValue(forKey: .ktavNote) != nil {
            // The number is a small superscript; the text after it isn't.
            EditorTextView.applyScript(0, to: &b)
            b.removeValue(forKey: .ktavCharacterStyle)
        }
        b.removeValue(forKey: .ktavImageInfo)
        b.removeValue(forKey: .toolTip)
        return b
    }

    /// The text views' typing-attribute hook (body and headers/footers): no placeholders, hidden
    /// text only while it is shown, and a Word field only inside its result (as in Word, typing
    /// right after a field isn't part of it).
    static func typingAttributes(_ a: [NSAttributedString.Key: Any], in textView: NSTextView) -> [NSAttributedString.Key: Any] {
        var inside = false
        if let field = a[.ktavComplexField] as? KtavComplexFieldAttribute, let storage = textView.textStorage {
            inside = field.continues(after: textView.selectedRange(), in: storage)
        }
        return typingAttributesWithoutPlaceholders(a, keepHidden: textView.layoutManager?.showsInvisibleCharacters ?? false,
                                                   keepComplexField: inside)
    }

    /// Text and field runs for a template with {page} / {pages}.
    static func attributedTemplate(_ template: String, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var plain = attributes
        plain.removeValue(forKey: .ktavField)
        plain.removeValue(forKey: .attachment)
        for piece in HeaderFooterSettings.pieces(template) {
            switch piece {
            case .text(let t):
                out.append(NSAttributedString(string: t, attributes: plain))
            case .pageField:
                var a = plain
                a[.ktavField] = page
                out.append(NSAttributedString(string: "1", attributes: a))
            case .pageCountField:
                var a = plain
                a[.ktavField] = pageCount
                out.append(NSAttributedString(string: "1", attributes: a))
            }
        }
        return out
    }
}

// MARK: - Legacy settings (Ktav ≤ 1: three text slots + page number) ⇄ rich content

extension HeaderFooterContent {

    /// The [left, center, right] templates of the legacy header or footer.
    static func templateSlots(_ s: HeaderFooterSettings, header: Bool) -> [String] {
        var slots = ["", "", ""]
        let text = header ? s.headerText : s.footerText
        let align = max(0, min(2, header ? s.headerAlignment : s.footerAlignment))
        if !text.isEmpty { slots[align] = text }
        let pos = s.pageNumberPosition
        if (header && pos.isHeader) || (!header && pos.isFooter) {
            let idx: Int
            switch pos {
            case .headerLeft, .footerLeft: idx = 0
            case .headerRight, .footerRight: idx = 2
            default: idx = 1
            }
            let format = s.pageNumberFormat.isEmpty ? "{page}" : s.pageNumberFormat
            slots[idx] = slots[idx].isEmpty ? format : slots[idx] + "  " + format
        }
        return slots
    }

    /// One paragraph holding the left/center/right texts: a single aligned text, or the texts
    /// separated by tabs with a center tab at the middle and an end tab at the right margin.
    static func legacyParagraph(slots: [String], attributes: [NSAttributedString.Key: Any],
                                contentWidth: Double) -> NSAttributedString? {
        let s = slots.count >= 3 ? Array(slots.prefix(3)) : slots + Array(repeating: "", count: 3 - slots.count)
        let nonEmpty = s.indices.filter { !s[$0].isEmpty }
        guard !nonEmpty.isEmpty else { return nil }
        let words = s.joined(separator: " ").replacingOccurrences(of: "{pages}", with: "").replacingOccurrences(of: "{page}", with: "")
        let base = (attributes[.paragraphStyle] as? NSParagraphStyle) ?? TextDefaults.paragraphStyle()
        let ps = (base.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        let rtl: Bool
        switch BidiDetector.firstStrongDirection(words) {
        case .rightToLeft: rtl = true
        case .leftToRight: rtl = false
        case .neutral: rtl = base.baseWritingDirection == .rightToLeft
        }
        ps.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        ps.textBlocks = []
        ps.headIndent = 0
        ps.firstLineHeadIndent = 0
        ps.tailIndent = 0
        let out = NSMutableAttributedString()
        var plain = attributes
        plain.removeValue(forKey: .ktavField)
        if nonEmpty.count == 1 {
            let i = nonEmpty[0]
            ps.alignment = [NSTextAlignment.left, .center, .right][i]
            ps.tabStops = []
            out.append(HeaderFooterFields.attributedTemplate(s[i], attributes: plain))
        } else {
            ps.alignment = .natural
            let w = CGFloat(max(40, contentWidth))
            ps.tabStops = [NSTextTab(textAlignment: .center, location: floor(w / 2), options: [:]),
                           NSTextTab(textAlignment: rtl ? .left : .right, location: w - 1, options: [:])]
            let ordered = rtl ? [s[2], s[1], s[0]] : s
            out.append(HeaderFooterFields.attributedTemplate(ordered[0], attributes: plain))
            out.append(NSAttributedString(string: "\t", attributes: plain))
            out.append(HeaderFooterFields.attributedTemplate(ordered[1], attributes: plain))
            out.append(NSAttributedString(string: "\t", attributes: plain))
            out.append(HeaderFooterFields.attributedTemplate(ordered[2], attributes: plain))
        }
        guard out.length > 0 else { return nil }
        out.addAttribute(.paragraphStyle, value: ps.copy(), range: NSRange(location: 0, length: out.length))
        return out
    }

    /// Rich content for legacy settings: one paragraph per header/footer.
    static func legacyTexts(_ s: HeaderFooterSettings, contentWidth: Double,
                            attributes: (HeaderFooterArea) -> [NSAttributedString.Key: Any]) -> [HeaderFooterSlot: NSAttributedString] {
        var texts: [HeaderFooterSlot: NSAttributedString] = [:]
        for area in HeaderFooterArea.allCases {
            let slots = templateSlots(s, header: area == .header)
            if let p = legacyParagraph(slots: slots, attributes: attributes(area), contentWidth: contentWidth) {
                texts[HeaderFooterSlot(area, .primary)] = p
            }
        }
        return texts
    }

    static func legacyOptions(_ s: HeaderFooterSettings, base: HeaderFooterOptions = HeaderFooterOptions()) -> HeaderFooterOptions {
        var o = base
        o.differentFirstPage = s.differentFirstPage
        o.pageNumberStart = s.startNumber == 1 ? nil : max(0, min(32_767, s.startNumber))
        return o
    }

    /// [left, center, right] templates read back from rich text (best effort: the first
    /// paragraph; fields become {page} / {pages}).
    static func templateSlots(of text: NSAttributedString?) -> [String] {
        guard let text, text.length > 0 else { return ["", "", ""] }
        var template = ""
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: []) { attrs, r, _ in
            if let f = attrs[.ktavField] as? String {
                template += HeaderFooterFields.isPageNumber(f) ? "{page}" : "{pages}"
            } else if attrs[.attachment] == nil {
                template += (text.string as NSString).substring(with: r)
            }
        }
        let paragraphs = template.components(separatedBy: CharacterSet(charactersIn: "\n\r\u{2029}"))
            .map { $0.replacingOccurrences(of: "\u{000C}", with: "").replacingOccurrences(of: "\u{2028}", with: " ") }
        let nonEmpty = paragraphs.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = nonEmpty.first else { return ["", "", ""] }
        let ps = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        var rtl = ps?.baseWritingDirection == .rightToLeft
        if ps?.baseWritingDirection ?? .natural == .natural {
            rtl = BidiDetector.firstStrongDirection(first) == .rightToLeft
        }
        if nonEmpty.count > 1 {
            // Several paragraphs: shown as one text in the simple editor.
            let joined = nonEmpty.map { $0.replacingOccurrences(of: "\t", with: " ") }.joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            return [rtl ? "" : joined, "", rtl ? joined : ""].map { $0 }
        }
        let segments = first.components(separatedBy: "\t")
        if segments.count >= 3 {
            let ordered = [segments[0], segments[1], segments[2...].joined(separator: " ")]
                .map { $0.trimmingCharacters(in: .whitespaces) }
            return rtl ? ordered.reversed() : ordered
        }
        if segments.count == 2 {
            let a = segments[0].trimmingCharacters(in: .whitespaces), b = segments[1].trimmingCharacters(in: .whitespaces)
            return rtl ? ["", b, a] : [a, b, ""]
        }
        let t = first.trimmingCharacters(in: .whitespaces)
        let index: Int
        switch ps?.alignment ?? .natural {
        case .left: index = 0
        case .center: index = 1
        case .right: index = 2
        default: index = rtl ? 2 : 0
        }
        var slots = ["", "", ""]
        slots[index] = t
        return slots
    }

    /// The simple settings shown in Layout ▸ Header & Footer and stored in the file's extended
    /// attribute (formats that can't hold rich headers).
    func legacySettings() -> HeaderFooterSettings {
        var s = HeaderFooterSettings()
        s.differentFirstPage = options.differentFirstPage
        s.startNumber = options.pageNumberStart ?? 1
        var pageNumberPlaced = false
        for area in HeaderFooterArea.allCases {
            var slots = Self.templateSlots(of: text(HeaderFooterSlot(area, .primary)))
            if !pageNumberPlaced, let i = slots.firstIndex(where: { $0.contains("{page") }) {
                let positions: [PageNumberPosition] = area == .header
                    ? [.headerLeft, .headerCenter, .headerRight] : [.footerLeft, .footerCenter, .footerRight]
                s.pageNumberPosition = positions[i]
                s.pageNumberFormat = slots[i]
                slots[i] = ""
                pageNumberPlaced = true
            }
            if let j = slots.firstIndex(where: { !$0.isEmpty }) {
                if area == .header {
                    s.headerText = slots[j]
                    s.headerAlignment = j
                } else {
                    s.footerText = slots[j]
                    s.footerAlignment = j
                }
            }
        }
        return s
    }
}

// MARK: - Page numbers (Insert ▸ Page Number)

enum PageNumberEditing {

    private static func paragraphRanges(_ s: NSAttributedString) -> [NSRange] {
        var ranges: [NSRange] = []
        let ns = s.string as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
            ranges.append(enclosing)
        }
        return ranges
    }

    private static func isParagraphBreak(_ c: unichar) -> Bool { c == 0x0A || c == 0x0D || c == 0x2029 }

    /// Removes page-number fields: tab-separated segments holding a field are emptied, and a
    /// paragraph left with nothing but blanks is removed.
    static func removingPageNumbers(from text: NSAttributedString) -> NSAttributedString {
        guard HeaderFooterFields.containsFields(text) else { return text }
        let m = NSMutableAttributedString(attributedString: text)
        var paragraphs = paragraphRanges(m)
        var index = paragraphs.count - 1
        while index >= 0 {
            let enclosing = paragraphs[index]
            index -= 1
            let ns = m.string as NSString
            guard NSMaxRange(enclosing) <= ns.length, enclosing.length > 0 else { continue }
            var end = NSMaxRange(enclosing)
            while end > enclosing.location, isParagraphBreak(ns.character(at: end - 1)) { end -= 1 }
            let content = NSRange(location: enclosing.location, length: end - enclosing.location)
            guard content.length > 0, HeaderFooterFields.containsFields(m.attributedSubstring(from: content)) else { continue }

            // Segments between tabs.
            var segments: [NSRange] = []
            var segStart = content.location
            for i in content.location..<NSMaxRange(content) where ns.character(at: i) == 0x09 {
                segments.append(NSRange(location: segStart, length: i - segStart))
                segStart = i + 1
            }
            segments.append(NSRange(location: segStart, length: NSMaxRange(content) - segStart))
            let withFields = segments.filter { $0.length > 0 && HeaderFooterFields.containsFields(m.attributedSubstring(from: $0)) }
            var remaining = ""
            for seg in segments where !withFields.contains(where: { NSEqualRanges($0, seg) }) {
                remaining += ns.substring(with: seg)
            }
            if remaining.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                var r = enclosing
                let hasTerminator = NSMaxRange(enclosing) > end
                if !hasTerminator, r.location > 0 {
                    // Last paragraph: remove the break before it instead of leaving an empty line.
                    r = NSRange(location: r.location - 1, length: r.length + 1)
                    if index >= 0 {
                        let prev = paragraphs[index]
                        paragraphs[index] = NSRange(location: prev.location, length: max(0, prev.length - 1))
                    }
                }
                m.deleteCharacters(in: r)
            } else {
                for seg in withFields.reversed() { m.deleteCharacters(in: seg) }
            }
        }
        return m
    }

    /// A paragraph with the page number in `format` ({page}, {pages}), aligned as asked.
    static func pageNumberParagraph(format: String, alignment: NSTextAlignment,
                                    attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        var attrs = attributes
        attrs.removeValue(forKey: .attachment)
        attrs.removeValue(forKey: .ktavField)
        attrs.removeValue(forKey: .ktavList)
        let base = (attrs[.paragraphStyle] as? NSParagraphStyle) ?? TextDefaults.paragraphStyle()
        let ps = (base.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        ps.alignment = alignment
        ps.textBlocks = []
        ps.headIndent = 0
        ps.firstLineHeadIndent = 0
        ps.tailIndent = 0
        let words = format.replacingOccurrences(of: "{pages}", with: "").replacingOccurrences(of: "{page}", with: "")
        switch BidiDetector.firstStrongDirection(words) {
        case .rightToLeft: ps.baseWritingDirection = .rightToLeft
        case .leftToRight: ps.baseWritingDirection = .leftToRight
        case .neutral: break
        }
        attrs[.paragraphStyle] = ps.copy()
        let template = format.isEmpty ? "{page}" : format
        return HeaderFooterFields.attributedTemplate(template, attributes: attrs)
    }

    /// `text` with its page numbers replaced by a new page-number paragraph (at the top of a
    /// header, at the bottom of a footer).
    static func insertingPageNumber(into text: NSAttributedString?, format: String, alignment: NSTextAlignment,
                                    atTop: Bool, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let paragraph = pageNumberParagraph(format: format, alignment: alignment, attributes: attributes)
        guard let text, text.length > 0 else { return paragraph }
        let base = removingPageNumbers(from: text)
        if base.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !containsObjects(base) {
            return paragraph
        }
        let out = NSMutableAttributedString()
        if atTop {
            out.append(paragraph)
            let attrs = paragraph.length > 0 ? paragraph.attributes(at: paragraph.length - 1, effectiveRange: nil) : attributes
            out.append(NSAttributedString(string: "\n", attributes: HeaderFooterFields.typingAttributesWithoutPlaceholders(attrs)))
            out.append(base)
        } else {
            out.append(base)
            let ns = base.string as NSString
            if ns.length > 0, !isParagraphBreak(ns.character(at: ns.length - 1)) {
                let attrs = base.attributes(at: base.length - 1, effectiveRange: nil)
                var clean = HeaderFooterFields.typingAttributesWithoutPlaceholders(attrs)
                clean.removeValue(forKey: .attachment)
                out.append(NSAttributedString(string: "\n", attributes: clean))
            }
            out.append(paragraph)
        }
        return out
    }

    private static func containsObjects(_ s: NSAttributedString) -> Bool {
        guard s.length > 0 else { return false }
        var found = false
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length), options: []) { v, _, stop in
            if v != nil { found = true; stop.pointee = true }
        }
        if found { return true }
        s.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: s.length), options: []) { v, _, stop in
            if let ps = v as? NSParagraphStyle, !ps.textBlocks.isEmpty { found = true; stop.pointee = true }
        }
        return found
    }
}
