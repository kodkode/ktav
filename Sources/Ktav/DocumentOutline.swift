import AppKit
import KtavCore

extension NSAttributedString.Key {
    /// Int: index of a heading in the temporary copy that is paginated for the page numbers.
    fileprivate static let ktavContentsIndex = NSAttributedString.Key("KtavContentsIndex")
}

/// A paragraph in one of the document's heading styles.
struct DocumentHeading {
    let title: String
    let level: Int
    /// The paragraph without its break.
    let range: NSRange

    /// Headings of levels 1–3 in document order, without those of a table of contents. The level is
    /// the outline level of the paragraph's own style, whatever its id is (localized files).
    static func scan(_ text: NSAttributedString, styles: [DocStyle]) -> [DocumentHeading] {
        scan(text, styles: StyleLevels(styles)) { (1...3).contains($0.level) ? $0.level : nil }
    }

    /// - Parameter include: the level a paragraph is listed at, from its style; nil to leave it out.
    fileprivate static func scan(_ text: NSAttributedString, styles: StyleLevels,
                                 include: @escaping (StyleLevels.Style) -> Int?) -> [DocumentHeading] {
        let ns = text.string as NSString
        var headings: [DocumentHeading] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length),
                               options: [.byParagraphs, .substringNotRequired]) { _, r, _, _ in
            guard r.length > 0, let style = styles.style(of: text.attributes(at: r.location, effectiveRange: nil)),
                  !style.isContents, let level = include(style) else { return }
            var title = ""
            var inContents = false
            text.enumerateAttributes(in: r, options: []) { a, range, _ in
                if let field = a[.ktavComplexField] as? KtavComplexFieldAttribute,
                   ContentsInstruction(field.instruction) != nil { inContents = true }
                guard a[.ktavNote] == nil, a[.attachment] == nil,
                      (a[.ktavRunExtras] as? KtavRunExtras)?.hidden != true else { return }
                title += ns.substring(with: range)
            }
            guard !inContents else { return }
            // Line and page breaks, tabs and pictures are not part of the title.
            let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters).union(CharacterSet(charactersIn: "\u{FFFC}"))
            title = title.unicodeScalars.split { separators.contains($0) && !Self.isJoiner($0) }.map(String.init).joined(separator: " ")
            if !title.isEmpty { headings.append(DocumentHeading(title: title, level: level, range: r)) }
        }
        return headings
    }

    /// Invisible characters that shape or order the text (ZWJ, RLM…) are "control characters" too.
    private static func isJoiner(_ s: Unicode.Scalar) -> Bool { s.properties.generalCategory == .format }
}

/// The outline levels of a document's paragraph styles.
private struct StyleLevels {
    struct Style {
        var name: String
        var level: Int
        /// TOC 1…9 and TOC Heading.
        var isContents: Bool
    }

    private var byId: [String: Style] = [:]

    init(_ styles: [DocStyle]) {
        for s in styles where s.kind == .paragraph && byId[s.id] == nil {
            let name = s.name.lowercased()
            let contents = name == "toc heading" || (name.hasPrefix("toc ") && Int(name.dropFirst(4)) != nil)
            // The reader has resolved the level through the basedOn chain.
            byId[s.id] = Style(name: name, level: s.headingLevel, isContents: contents)
        }
        for s in WordStyles.builtIn(bodyFont: "Helvetica", bodySize: 12)
        where s.headingLevel > 0 && byId[s.id] == nil && styles.heading(s.headingLevel) == nil {
            byId[s.id] = Style(name: s.name.lowercased(), level: s.headingLevel, isContents: false)
        }
        // "Heading1" in a file with other ids (text pasted from another document).
        for level in 1...9 where byId["Heading\(level)"] == nil {
            byId["Heading\(level)"] = Style(name: "heading \(level)", level: level, isContents: false)
        }
    }

    func style(of attrs: [NSAttributedString.Key: Any]) -> Style? {
        if let id = attrs[.ktavStyle] as? String, let s = byId[WordStyles.legacyIds[id] ?? id] { return s }
        // Text without a known style (HTML headings).
        guard let level = (attrs[.paragraphStyle] as? NSParagraphStyle)?.headerLevel, level > 0 else { return nil }
        return Style(name: "", level: level, isContents: false)
    }
}

/// A Word `TOC` field instruction, as far as Ktav follows it.
private struct ContentsInstruction {
    static let standard = #" TOC \o "1-3" \h \z \u "#

    /// Heading levels listed (`\o`, or `\u` alone).
    var levels: ClosedRange<Int>? = 1...3
    /// `\t`: other styles listed, by lower-case name, with their level.
    var styles: [String: Int] = [:]
    /// `\h`: the entries are links.
    var links = false

    /// Nil when the field isn't a table of contents (including tables of figures, `\c`, and tables
    /// of a bookmarked part, `\b`, or of TC fields only, `\f`, which Ktav can't rebuild).
    init?(_ instruction: String) {
        var tokens: [String] = []
        var current = ""
        var quoted = false
        for c in instruction {
            if c == "\"" || c == "“" || c == "”" {
                if quoted { tokens.append(current); current = "" }
                quoted.toggle()
            } else if c.isWhitespace && !quoted {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(c)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        guard tokens.first?.uppercased() == "TOC" else { return nil }

        func argument(after i: Int) -> String? {
            i + 1 < tokens.count && !tokens[i + 1].hasPrefix("\\") ? tokens[i + 1] : nil
        }
        var headings: ClosedRange<Int>?
        var listsOther = false
        for (i, token) in tokens.enumerated().dropFirst() {
            switch token.lowercased() {
            case "\\c", "\\a", "\\b": return nil
            case "\\f": listsOther = true
            case "\\h": links = true
            case "\\u": headings = headings ?? 1...9
            case "\\o":
                let ends = (argument(after: i) ?? "1-9").split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                let low = max(1, min(9, ends.first ?? 1)), high = max(1, min(9, ends.last ?? 9))
                headings = min(low, high)...max(low, high)
            case "\\t":
                // "Style,1,Other style,2" (";" where the comma is the decimal separator).
                let parts = (argument(after: i) ?? "").components(separatedBy: CharacterSet(charactersIn: ",;"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                for k in stride(from: 0, to: parts.count - 1, by: 2) {
                    if let level = Int(parts[k + 1]), (1...9).contains(level) { styles[parts[k].lowercased()] = level }
                }
            default: break
            }
        }
        if headings == nil && styles.isEmpty {
            if listsOther { return nil }
            headings = 1...3
        }
        levels = headings
    }

    func level(of style: StyleLevels.Style) -> Int? {
        if let own = styles[style.name] { return own }
        guard let levels, levels.contains(style.level) else { return nil }
        return style.level
    }
}

/// Makes and updates the document's table of contents: a Word `TOC` field (`.ktavComplexField`) over
/// paragraphs in the TOC styles, each linking to its heading through a `_Toc…` bookmark. Word can
/// update it, and Ktav updates one that came from Word.
enum ContentsBuilder {

    /// The entries of the document's table of contents: whole paragraphs, unless other text shares
    /// the first or last one. Nil without one.
    static func existing(in text: NSAttributedString) -> NSRange? { find(in: text)?.range }

    private static func find(in text: NSAttributedString) -> (range: NSRange, field: KtavComplexFieldAttribute)? {
        let ns = text.string as NSString
        var field: KtavComplexFieldAttribute?
        var found = NSRange(location: 0, length: 0)
        text.enumerateAttribute(.ktavComplexField, in: NSRange(location: 0, length: text.length), options: []) { value, r, stop in
            guard let f = value as? KtavComplexFieldAttribute else { return }
            guard let known = field else {
                if ContentsInstruction(f.instruction) != nil { field = f; found = r }
                return
            }
            // The attribute isn't on the paragraph breaks: the field goes on in the same paragraph
            // or the next one that isn't empty. (Farther away it is a copy of the field.)
            let end = NSMaxRange(found)
            var next = NSMaxRange(ns.paragraphRange(for: NSRange(location: max(found.location, end - 1), length: 0)))
            while next < r.location, isBreak(ns.character(at: next)) { next += 1 }
            guard f.isEqual(known), ns.paragraphRange(for: NSRange(location: r.location, length: 0)).location <= next else {
                if r.location > next { stop.pointee = true }
                return
            }
            found.length = NSMaxRange(r) - found.location
        }
        guard let field else { return nil }
        // Include the last paragraph's break when nothing else is in that paragraph.
        var end = NSMaxRange(found)
        while end < ns.length, ns.character(at: end) == 0x20 || ns.character(at: end) == 0x09 { end += 1 }
        if end == ns.length {
            found.length = end - found.location
        } else if isBreak(ns.character(at: end)) {
            found.length = NSMaxRange(ns.paragraphRange(for: NSRange(location: end, length: 0))) - found.location
        }
        return (found, field)
    }

    private static func isBreak(_ c: unichar) -> Bool { EditorTextView.isParagraphBreak(c) }

    // MARK: - Building

    /// Everything an insertion or update changes.
    struct Change {
        /// Replaced by `block` (length 0 for a new table of contents).
        var range: NSRange
        var block: NSAttributedString
        /// Paragraph extras (bookmarks) to set, by paragraph; positions before `block` goes in.
        var extras: [(range: NSRange, value: KtavParagraphExtras?)]
        /// The document's styles with the TOC styles it lacked; nil when none was missing.
        var styles: [DocStyle]?
    }

    private struct Item {
        var title: String
        var level: Int
        var location: Int
        var isRTL: Bool
        var bookmark: String?
    }

    /// The table of contents to put at `location`, or in place of the existing one. Nil when the
    /// document has no headings to list.
    @MainActor
    static func change(in document: KtavDocument, insertingAt location: Int) -> Change? {
        let text = NSAttributedString(attributedString: document.textStorage)
        let old = find(in: text)
        let instruction = old?.field.instruction ?? ContentsInstruction.standard
        guard let rules = ContentsInstruction(instruction) else { return nil }
        let headings = DocumentHeading.scan(text, styles: StyleLevels(document.styles), include: rules.level(of:))
        guard !headings.isEmpty else { return nil }

        let numbers = listNumbers(of: headings, in: text)
        var items = headings.map { h in
            Item(title: (numbers[h.range.location].map { $0 + " " } ?? "") + h.title, level: h.level, location: h.range.location,
                 isRTL: isRTL(h, in: text), bookmark: nil)
        }
        let range = old?.range ?? NSRange(location: max(0, min(text.length, location)), length: 0)
        let extras = rules.links ? assignBookmarks(to: &items, in: text, replacing: range) : []

        var styles = document.styles
        let count = styles.count
        for level in Set(items.map(\.level)).sorted() { _ = contentsStyle(level, in: &styles) }
        let needsHeading = old == nil && !followsContentsHeading(range.location, in: text, styles: document.styles)
        if needsHeading { _ = headingStyle(in: &styles) }

        var maxId = 0
        text.enumerateAttribute(.ktavComplexField, in: NSRange(location: 0, length: text.length),
                                options: .longestEffectiveRangeNotRequired) { value, _, _ in
            if let f = value as? KtavComplexFieldAttribute { maxId = max(maxId, f.id) }
        }
        let field = old?.field.field ?? DocComplexField(id: maxId + 1, instruction: instruction)
        let renderer = Renderer(items: items, field: field, styles: styles, document: document, text: text,
                                range: range, isUpdate: old != nil, addsHeading: needsHeading)

        // The page numbers come from laying out a copy that has the contents in place, again and
        // again until they stay the same (the contents may take more pages than expected).
        let options = document.headerFooterContent.options
        func label(_ page: Int) -> String {
            HeaderFooterFields.value(of: HeaderFooterFields.page, page: options.firstPageNumber + page, pages: 0,
                                     pageFormat: options.pageNumberFormat)
        }
        var pages = Array(repeating: 0, count: items.count)
        var block = renderer.block(pages: pages.map(label))
        for _ in 0..<8 {
            let next = autoreleasepool { self.pages(of: items, in: text, replacing: range, with: block, document: document) }
            if next == pages { break }
            pages = next
            block = renderer.block(pages: pages.map(label))
        }
        return Change(range: range, block: block, extras: extras, styles: styles.count > count ? styles : nil)
    }

    /// The page (from 0) every item's heading is on, with `block` in place of `range`.
    @MainActor
    private static func pages(of items: [Item], in text: NSAttributedString, replacing range: NSRange,
                              with block: NSAttributedString, document: KtavDocument) -> [Int] {
        let draft = NSTextStorage(attributedString: text)
        // Marked, not counted: a heading in a table row split between pages is there twice.
        for (i, item) in items.enumerated() {
            draft.addAttribute(.ktavContentsIndex, value: i, range: NSRange(location: item.location, length: 1))
        }
        draft.replaceCharacters(in: range, with: block)
        let engine = PagedTextEngine(textStorage: draft, geometry: document.geometry, headerFooter: HeaderFooterSettings(),
                                     bodyFontFamily: document.bodyFontFamily, bodyFontSize: document.bodyFontSize, interactive: false)
        defer { engine.detach() }
        engine.headerFooterContent = document.headerFooterContent.snapshot()
        engine.paginateFully()
        let lm = engine.layoutManager
        var index: [ObjectIdentifier: Int] = [:]
        for (i, c) in lm.textContainers.enumerated() { index[ObjectIdentifier(c)] = i }
        var result = Array(repeating: 0, count: items.count)
        var seen = Set<Int>()
        draft.enumerateAttribute(.ktavContentsIndex, in: NSRange(location: 0, length: draft.length), options: []) { value, r, _ in
            guard let i = value as? Int, seen.insert(i).inserted else { return }
            let glyph = lm.glyphIndexForCharacter(at: r.location)
            guard glyph < lm.numberOfGlyphs, let c = lm.textContainer(forGlyphAt: glyph, effectiveRange: nil) else { return }
            result[i] = index[ObjectIdentifier(c)] ?? 0
        }
        return result
    }

    private static func isRTL(_ h: DocumentHeading, in text: NSAttributedString) -> Bool {
        switch (text.attribute(.paragraphStyle, at: h.range.location, effectiveRange: nil) as? NSParagraphStyle)?.baseWritingDirection {
        case .rightToLeft: return true
        case .leftToRight: return false
        default: return BidiDetector.firstStrongDirection(h.title) == .rightToLeft
        }
    }

    /// The numbers of numbered headings ("2.1"), by position. Word lists them with the titles.
    private static func listNumbers(of headings: [DocumentHeading], in text: NSAttributedString) -> [Int: String] {
        let wanted = Set(headings.map(\.range.location).filter {
            (text.attribute(.ktavList, at: $0, effectiveRange: nil) as? KtavListAttribute).map { $0.levelDefinition.format != .bullet } ?? false
        })
        guard !wanted.isEmpty else { return [:] }
        var result: [Int: String] = [:]
        var state = ListNumbering.State()
        let ns = text.string as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length),
                               options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
            guard enclosing.length > 0,
                  let list = text.attribute(.ktavList, at: enclosing.location, effectiveRange: nil) as? KtavListAttribute else { return }
            let marker = state.next(ListNumbering.Item(list: list.list, level: list.level)).trimmingCharacters(in: .whitespaces)
            if wanted.contains(enclosing.location), !marker.isEmpty { result[enclosing.location] = marker }
        }
        return result
    }

    // MARK: Bookmarks

    /// Gives every heading a `_Toc…` bookmark of its own (the one it has, else a new one), and takes
    /// away those only the replaced contents used.
    private static func assignBookmarks(to items: inout [Item], in text: NSAttributedString,
                                        replacing range: NSRange) -> [(range: NSRange, value: KtavParagraphExtras?)] {
        let ns = text.string as NSString
        var all = Set<String>()
        var places: [(location: Int, extras: KtavParagraphExtras)] = []
        text.enumerateAttribute(.ktavParagraphExtras, in: NSRange(location: 0, length: text.length), options: []) { value, r, _ in
            guard let e = value as? KtavParagraphExtras, !e.bookmarks.isEmpty else { return }
            all.formUnion(e.bookmarks)
            var i = r.location
            while i < NSMaxRange(r) {
                places.append((i, e))
                i = max(i + 1, NSMaxRange(ns.paragraphRange(for: NSRange(location: i, length: 0))))
            }
        }
        var next = max(200_000_000, all.compactMap { $0.hasPrefix("_Toc") ? Int($0.dropFirst(4)) : nil }.filter { $0 < 900_000_000 }.max() ?? 0) + 1
        var used = Set<String>()
        var changed: [Int: [String]] = [:]   // paragraph location → its new bookmarks
        for i in items.indices {
            let own = (text.attribute(.ktavParagraphExtras, at: items[i].location, effectiveRange: nil) as? KtavParagraphExtras)?.bookmarks ?? []
            if let name = own.first(where: { $0.hasPrefix("_Toc") && !used.contains($0) }) {
                used.insert(name)
                items[i].bookmark = name
                continue
            }
            while all.contains("_Toc\(next)") { next += 1 }
            let name = "_Toc\(next)"
            all.insert(name)
            used.insert(name)
            items[i].bookmark = name
            // A heading split in two has the first half's bookmark as well.
            changed[items[i].location] = own.filter { !$0.hasPrefix("_Toc") } + [name]
        }

        if range.length > 0 {
            var before = Set<String>(), elsewhere = Set<String>()
            var instructions = ""
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { a, r, _ in
                let inside = NSIntersectionRange(r, range).length > 0
                if let anchor = a[.ktavAnchor] as? String { if inside { before.insert(anchor) } else { elsewhere.insert(anchor) } }
                if !inside, let f = a[.ktavComplexField] as? KtavComplexFieldAttribute { instructions += f.instruction + " " }
            }
            let stale = before.filter { $0.hasPrefix("_Toc") && !used.contains($0) && !elsewhere.contains($0) && !instructions.contains($0) }
            for p in places where changed[p.location] == nil && p.extras.bookmarks.contains(where: stale.contains) {
                changed[p.location] = p.extras.bookmarks.filter { !stale.contains($0) }
            }
        }
        return changed.sorted { $0.key < $1.key }.compactMap { location, names in
            let paragraph = ns.paragraphRange(for: NSRange(location: location, length: 0))
            guard NSIntersectionRange(paragraph, range).length == 0 else { return nil }   // replaced anyway
            let e = text.attribute(.ktavParagraphExtras, at: location, effectiveRange: nil) as? KtavParagraphExtras
            return (paragraph, (e ?? KtavParagraphExtras()).with(bookmarks: names))
        }
    }

    // MARK: Styles

    private static func named(_ name: String, in styles: [DocStyle]) -> DocStyle? {
        styles.first { $0.kind == .paragraph && $0.name.lowercased() == name }
    }

    private static func freeId(_ id: String, in styles: [DocStyle]) -> String {
        guard styles.style(id: id) != nil else { return id }
        var n = 1
        while styles.style(id: "\(id)\(n)a") != nil { n += 1 }
        return "\(id)\(n)a"
    }

    /// The document's TOC 1…9 style (found by Word's name), added with Word's formatting when missing.
    private static func contentsStyle(_ level: Int, in styles: inout [DocStyle]) -> DocStyle {
        if let s = named("toc \(level)", in: styles) { return s }
        var s = DocStyle(id: freeId("TOC\(level)", in: styles), name: "toc \(level)", kind: .paragraph)
        if let normal = styles.normal {
            s.basedOn = normal.id
            s.next = normal.id
            s.paragraph = normal.paragraph
            s.run = normal.run
        }
        s.paragraph.runs = []
        s.paragraph.spaceAfter = 5
        s.paragraph.startIndent = Double(level - 1) * 11
        s.paragraph.firstLineIndent = 0
        s.priority = 39
        styles.append(s)
        return s
    }

    /// The document's TOC Heading style, added when missing: Heading 1's look without its outline
    /// level, so that the title isn't an entry of its own table.
    private static func headingStyle(in styles: inout [DocStyle]) -> DocStyle {
        if let s = named("toc heading", in: styles) { return s }
        var s = DocStyle(id: freeId("TOCHeading", in: styles), name: "TOC Heading", kind: .paragraph)
        if let base = styles.heading(1) ?? styles.normal {
            s.basedOn = base.id
            s.paragraph = base.paragraph
            s.run = base.run
        }
        s.next = styles.normal?.id
        s.paragraph.runs = []
        s.paragraph.list = nil
        s.headingLevel = 0
        s.priority = 39
        styles.append(s)
        return s
    }

    /// True when the paragraph before `location` is a contents title left over from a deleted table.
    fileprivate static func followsContentsHeading(_ location: Int, in text: NSAttributedString, styles: [DocStyle]) -> Bool {
        guard location > 0, location <= text.length, let heading = named("toc heading", in: styles) else { return false }
        return text.attribute(.ktavStyle, at: location - 1, effectiveRange: nil) as? String == heading.id
    }

    // MARK: Rendering

    @MainActor
    private struct Renderer {
        var items: [Item]
        var field: DocComplexField
        var styles: [DocStyle]
        var document: KtavDocument
        var text: NSAttributedString
        var range: NSRange
        var isUpdate: Bool
        var addsHeading: Bool

        /// Built as a Word document's paragraphs and imported, so the table looks the same now and
        /// after saving and opening the file.
        func block(pages: [String]) -> NSAttributedString {
            var styles = self.styles
            var paragraphs: [DocParagraph] = []
            let width = document.geometry.contentWidth
            if addsHeading {
                let style = ContentsBuilder.headingStyle(in: &styles)
                var p = paragraph(style, isRTL: items.first?.isRTL ?? false)
                p.runs = [run(style, L("Table of Contents"), isRTL: p.isRTL)]
                paragraphs.append(p)
            }
            let oldTabs = tabsInCell()
            for (item, page) in zip(items, pages) {
                let style = ContentsBuilder.contentsStyle(item.level, in: &styles)
                var p = paragraph(style, isRTL: item.isRTL)
                if let oldTabs {
                    p.tabStops = oldTabs
                } else if !style.paragraph.tabStops.contains(where: { $0.kind == .end }) {
                    p.tabStops = [DocTabStop(position: width - max(0, p.endIndent), kind: .end, leader: .dot)]
                }
                var r = run(style, item.title + "\t" + page, isRTL: item.isRTL)
                r.anchor = item.bookmark
                r.complexField = field
                p.runs = [r]
                paragraphs.append(p)
            }
            var model = DocModel()
            model.styles = styles
            model.page = document.geometry
            model.defaultFontFamily = document.bodyFontFamily
            model.defaultFontSize = document.bodyFontSize
            // An empty last paragraph makes the importer end the one before it with a break.
            let imported = DocxImport.attributedString(blocks: paragraphs.map { .paragraph($0) } + [.paragraph(DocParagraph())],
                                                       model: model, contentWidth: width)
            let block = NSMutableAttributedString(attributedString: imported)
            if isUpdate { fit(block) }
            return block
        }

        private func paragraph(_ style: DocStyle, isRTL: Bool) -> DocParagraph {
            var p = style.paragraph
            p.runs = []
            p.styleId = style.id
            p.isRTL = isRTL
            p.list = nil
            p.sectionBreak = nil
            p.section = nil
            p.bookmarks = []
            p.pageBreakBefore = false
            return p
        }

        private func run(_ style: DocStyle, _ string: String, isRTL: Bool) -> DocRun {
            var r = isRTL ? EditorTextView.complexRun(style.run) ?? style.run : style.run
            r.content = .text(string)
            return r
        }

        private var oldStyle: NSParagraphStyle? {
            guard isUpdate, range.location < text.length else { return nil }
            return text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        }

        /// In a table cell the page is too wide: the entries keep the tab stops they had.
        private func tabsInCell() -> [DocTabStop]? {
            guard let old = oldStyle, old.textBlocks.contains(where: { $0 is NSTextTableBlock }), !old.tabStops.isEmpty else { return nil }
            return AttributeMapping.paragraph(from: text.attributes(at: range.location, effectiveRange: nil), plainText: "",
                                              contentWidth: document.geometry.contentWidth).tabStops
        }

        /// Takes over what the replaced paragraphs hold besides the entries: the table cell they
        /// are in, a section that ends there, bookmarks, and other text in the same paragraph.
        private func fit(_ block: NSMutableAttributedString) {
            let ns = text.string as NSString
            let full = NSRange(location: 0, length: block.length)
            if let blocks = oldStyle?.textBlocks.filter({ $0 is NSTextTableBlock }), !blocks.isEmpty {
                var updates: [(NSRange, NSParagraphStyle)] = []
                block.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, r, _ in
                    let m = EditorTextView.mutableStyle(value as? NSParagraphStyle)
                    m.textBlocks = blocks
                    updates.append((r, (m.copy() as? NSParagraphStyle) ?? m))
                }
                for (r, ps) in updates { block.addAttribute(.paragraphStyle, value: ps, range: r) }
            }

            var section: KtavParagraphExtras?
            var names: [String] = []
            text.enumerateAttribute(.ktavParagraphExtras, in: range, options: []) { value, _, _ in
                guard let e = value as? KtavParagraphExtras else { return }
                if e.sectionBreak != nil { section = e }
                for b in e.bookmarks where !names.contains(b) { names.append(b) }
            }
            let bs = block.mutableString
            func update(_ paragraph: NSRange, _ change: (KtavParagraphExtras) -> KtavParagraphExtras?) {
                let e = block.attribute(.ktavParagraphExtras, at: paragraph.location, effectiveRange: nil) as? KtavParagraphExtras
                if let new = change(e ?? KtavParagraphExtras()) { block.addAttribute(.ktavParagraphExtras, value: new, range: paragraph) }
            }
            if !names.isEmpty { update(bs.paragraphRange(for: NSRange(location: 0, length: 0))) { $0.with(bookmarks: names) } }
            if let section {
                update(bs.paragraphRange(for: NSRange(location: block.length - 1, length: 0))) {
                    $0.with(sectionBreak: .some(section.sectionBreak), section: .some(section.section))
                }
            }

            // The document's last paragraph has no break; the table stays the last one.
            if NSMaxRange(range) == ns.length, range.length > 0, !ContentsBuilder.isBreak(ns.character(at: ns.length - 1)) {
                block.deleteCharacters(in: NSRange(location: block.length - 1, length: 1))
            }
            if range.location > 0, !ContentsBuilder.isBreak(ns.character(at: range.location - 1)) {
                var attrs = text.attributes(at: range.location - 1, effectiveRange: nil)
                for k in [NSAttributedString.Key.attachment, .link, .ktavAnchor, .toolTip] { attrs.removeValue(forKey: k) }
                attrs = HeaderFooterFields.typingAttributesWithoutPlaceholders(attrs)
                block.insert(NSAttributedString(string: "\n", attributes: attrs), at: 0)
            }
        }
    }
}

extension KtavDocument {
    /// Sets the styles as part of the current undo step.
    fileprivate func setStylesUndoably(_ new: [DocStyle]) {
        let old = styles
        undoManager?.registerUndo(withTarget: self) { $0.setStylesUndoably(old) }
        styles = new
    }
}

extension DocumentWindowController {

    /// Insert ▸ Table of Contents: updates the document's table, or inserts one before the current
    /// paragraph (before the table when that paragraph is in one).
    @objc func insertOrUpdateContents(_ sender: Any?) {
        guard let document = ktavDocument else { return }
        // The command is about the body, whatever is being edited.
        if engine.isEditingHeaderFooter { engine.endHeaderFooterEditing() }
        guard let editor = bodyTextView, editor.isEditable, !editor.hasMarkedText(), let storage = editor.textStorage else {
            NSSound.beep()
            return
        }
        focusEditor()
        guard let change = ContentsBuilder.change(in: document, insertingAt: insertionPoint(in: storage, for: editor)) else {
            let alert = NSAlert()
            alert.messageText = L("Table of Contents")
            alert.informativeText = L("Apply Heading 1, 2 or 3 to your section titles and check that the document fits the page.")
            alert.addButton(withTitle: L("OK"))
            if let window, window.attachedSheet == nil { alert.beginSheetModal(for: window) }
            return
        }

        let selection = editor.selectedRange()
        let undo = editor.undoManager
        editor.breakUndoCoalescing()
        undo?.beginUndoGrouping()
        if let styles = change.styles { document.setStylesUndoably(styles) }
        if !change.extras.isEmpty,
           editor.shouldChangeText(inRanges: change.extras.map { NSValue(range: $0.range) }, replacementStrings: nil) {
            storage.beginEditing()
            for (range, value) in change.extras {
                if let value { storage.addAttribute(.ktavParagraphExtras, value: value, range: range) }
                else { storage.removeAttribute(.ktavParagraphExtras, range: range) }
            }
            storage.endEditing()
            editor.didChangeText()
        }
        if editor.shouldChangeText(in: change.range, replacementString: change.block.string) {
            storage.replaceCharacters(in: change.range, with: change.block)
            editor.didChangeText()
        }
        undo?.setActionName(L("Table of Contents"))
        undo?.endUndoGrouping()
        editor.breakUndoCoalescing()

        // The insertion point stays with its text; inside the replaced table it goes after it.
        let end = change.range.location + change.block.length
        var caret = selection
        if selection.location >= NSMaxRange(change.range) {
            caret.location += change.block.length - change.range.length
        } else if NSMaxRange(selection) > change.range.location {
            caret = NSRange(location: end, length: 0)
        }
        editor.setSelectedRange(editor.clamped(caret))
        editor.scrollRangeToVisible(NSRange(location: change.range.location, length: 0))
    }

    /// Start of the selection's paragraph, or of the outermost table around it.
    private func insertionPoint(in storage: NSTextStorage, for editor: EditorTextView) -> Int {
        let start = editor.paragraphRange(at: editor.clamped(editor.selectedRange()).location).location
        guard start < storage.length else { return start }
        let ps = storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle
        if let cell = ps?.textBlocks.first(where: { $0 is NSTextTableBlock }) as? NSTextTableBlock {
            let range = storage.range(of: cell.table, at: start)
            if range.location != NSNotFound { return range.location }
        }
        // A contents title without its table (the entries were deleted): the table goes after it.
        let next = NSMaxRange(editor.paragraphRange(at: start))
        if next > start, ktavDocument.map({ ContentsBuilder.followsContentsHeading(next, in: storage, styles: $0.styles) }) == true { return next }
        return start
    }
}
