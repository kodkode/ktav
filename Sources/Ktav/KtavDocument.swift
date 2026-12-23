import AppKit
import KtavCore
import UniformTypeIdentifiers

/// File formats Ktav reads and writes.
enum KtavFileFormat {
    case docx, doc, odt, rtf, rtfd, html, txt

    static let docxUTI = "org.openxmlformats.wordprocessingml.document"
    static let docUTI = "com.microsoft.word.doc"
    static let odtUTI = "org.oasis-open.opendocument.text"

    static func from(typeName: String, url: URL? = nil) -> KtavFileFormat {
        switch typeName {
        case docxUTI: return .docx
        case docUTI: return .doc
        case odtUTI: return .odt
        default: break
        }
        if let t = UTType(typeName) {
            if t.conforms(to: .rtfd) || t.conforms(to: .flatRTFD) { return .rtfd }
            if t.conforms(to: .rtf) { return .rtf }
            if t.conforms(to: .html) { return .html }
            if t.conforms(to: .plainText) { return .txt }
        }
        switch url?.pathExtension.lowercased() {
        case "docx", "dotx": return .docx
        case "doc", "dot": return .doc
        case "odt": return .odt
        case "rtf": return .rtf
        case "rtfd": return .rtfd
        case "html", "htm": return .html
        default: return .txt
        }
    }

    var documentType: NSAttributedString.DocumentType {
        switch self {
        case .docx: return .officeOpenXML
        case .doc: return .docFormat
        case .odt: return .openDocument
        case .rtf: return .rtf
        case .rtfd: return .rtfd
        case .html: return .html
        case .txt: return .plain
        }
    }

    /// Formats where Apple's importer drops parts of files made by other apps (comments, tracked
    /// changes, Word headers…). RTF/RTFD and plain text round-trip faithfully, as in TextEdit.
    var isLossyForForeignFiles: Bool {
        switch self {
        case .docx, .doc, .odt, .html: return true
        case .rtf, .rtfd, .txt: return false
        }
    }
}

/// Header/footer settings are also stored in an extended attribute on the file, so formats that
/// can't hold them (RTF, ODT…) keep them too. The attribute doubles as a "written by Ktav"
/// marker. Flags in the name (see <sys/xattr_flags.h>): C = depends on the contents, so a
/// safe-save never copies the old value onto the new file; S = synced by iCloud Drive.
enum HeaderFooterStore {
    static let attributeName = "app.ktav.header-footer#CS"
    static let legacyName = "app.ktav.header-footer"

    static func save(_ settings: HeaderFooterSettings, to url: URL) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return }
            _ = data.withUnsafeBytes { buf in
                setxattr(path, attributeName, buf.baseAddress, buf.count, 0, 0)
            }
            _ = removexattr(path, legacyName, 0)
        }
    }

    static func load(from url: URL) -> HeaderFooterSettings? {
        load(from: url, name: attributeName) ?? load(from: url, name: legacyName)
    }

    private static func load(from url: URL, name: String) -> HeaderFooterSettings? {
        url.withUnsafeFileSystemRepresentation { path -> HeaderFooterSettings? in
            guard let path else { return nil }
            let size = getxattr(path, name, nil, 0, 0, 0)
            guard size > 0, size < 1_000_000 else { return nil }
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { buf in
                getxattr(path, name, buf.baseAddress, size, 0, 0)
            }
            guard read == size else { return nil }
            return (try? JSONDecoder().decode(HeaderFooterSettings.self, from: data))?.validatedForDocument
        }
    }
}

/// Results of reading a .docx on two threads (each writes its own property, then both join).
private final class DocxReadResults: @unchecked Sendable {
    var info: DocxInfo?
    var model: DocModel?
}

@objc(KtavDocument)
final class KtavDocument: NSDocument {

    /// The document text; every window's layout manager attaches to this storage.
    let textStorage = NSTextStorage()

    var geometry: PageGeometry = KtavSettings.shared.defaultGeometry {
        didSet {
            guard geometry != oldValue else { return }
            // Images that no longer fit the smaller page are scaled down first.
            AttachmentSizing.fitAll(in: textStorage, range: NSRange(location: 0, length: textStorage.length), geometry: geometry)
            for case let wc as DocumentWindowController in windowControllers {
                wc.engine.geometry = geometry
                wc.refreshFormatting()
            }
        }
    }

    /// Rich headers and footers (one text per page kind) and their options. Shared with the
    /// windows' page engines, which draw it on every page and edit it in place.
    let headerFooterContent = HeaderFooterContent()

    /// The simple header/footer settings of Layout ▸ Header & Footer, derived from the rich content.
    var headerFooter: HeaderFooterSettings { headerFooterContent.legacySettings() }

    /// The document's body font, captured when it is created or opened, so changing Settings
    /// later doesn't alter documents that are already open.
    private(set) var bodyFontFamily = KtavSettings.shared.defaultFontFamily
    private(set) var bodyFontSize = KtavSettings.shared.defaultFontSize

    /// The document's styles (Home ▸ Styles gallery). Opened .docx files bring their own; new
    /// documents get Word's built-in set in the user's default font.
    var styles: [DocStyle] = WordStyles.builtIn(bodyFont: KtavSettings.shared.defaultFontFamily,
                                                bodySize: KtavSettings.shared.defaultFontSize,
                                                rtl: TextDefaults.defaultWritingDirection == .rightToLeft)

    /// Word's section "bidi" flag of an opened .docx (kept when saving while the text has Hebrew).
    private(set) var rtlSection = TextDefaults.defaultWritingDirection == .rightToLeft
    /// Default language of an opened .docx (`w:lang w:bidi`), written back.
    private var defaultLanguage: String?
    /// Properties of an opened .docx that Ktav doesn't edit, written back (columns of the final
    /// section, its page-number start, default Latin/East Asian languages, numbering definitions
    /// used by styles, the empty last paragraph).
    private var passThrough = DocModelBuilder.PassThrough()

    /// Comments and text checkpoints of this session (Review.swift); never saved in the document.
    var review = ReviewBook()
    /// The body as it was when Track Changes was turned on; nil while it is off.
    var reviewBase: NSAttributedString?

    // Data safety for files made by other apps (see checkAutosavingSafety()).
    private(set) var isForeignFile = false
    private var lossDetails = ""
    private var allowsLossyOverwrite = false
    /// Encoding of an opened plain-text or HTML file, written back unchanged.
    private var textEncoding: String.Encoding = .utf8

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(storageWillProcessEditing(_:)),
                                               name: NSTextStorage.willProcessEditingNotification, object: textStorage)
        headerFooterContent.textDelegate.document = self
        headerFooterContent.defaultAttributesProvider = { [weak self] area in
            self?.headerFooterAttributes(area) ?? TextDefaults.typingAttributes()
        }
    }

    override class var autosavesInPlace: Bool { true }

    override func makeWindowControllers() {
        let wc = DocumentWindowController(document: self)
        wc.engine.headerFooterContent = headerFooterContent
        addWindowController(wc)
    }

    private var documentWindowControllers: [DocumentWindowController] {
        windowControllers.compactMap { $0 as? DocumentWindowController }
    }

    /// The window the user works in (header/footer commands act on its current page).
    var activeWindowController: DocumentWindowController? {
        let wcs = documentWindowControllers
        return wcs.first { $0.window?.isKeyWindow == true } ?? wcs.first { $0.window?.isMainWindow == true } ?? wcs.first
    }

    // MARK: - Undoable layout changes

    func setGeometry(_ newValue: PageGeometry, actionName: String = L("Page Setup")) {
        let old = geometry
        guard old != newValue else { return }
        // A smaller page shrinks pictures that no longer fit (see `geometry`). Remember their sizes
        // so Undo gives them back together with the old page setup.
        var pictures: [(attachment: NSTextAttachment, cell: (any NSTextAttachmentCellProtocol)?, bounds: CGRect)] = []
        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length), options: []) { value, _, _ in
            if let a = value as? NSTextAttachment { pictures.append((a, a.attachmentCell, a.bounds)) }
        }
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.setGeometry(old, actionName: actionName)
            guard !pictures.isEmpty else { return }
            for p in pictures {
                p.attachment.attachmentCell = p.cell
                p.attachment.bounds = p.bounds
            }
            let storage = doc.textStorage
            storage.beginEditing()
            storage.edited(.editedAttributes, range: NSRange(location: 0, length: storage.length), changeInLength: 0)
            storage.endEditing()
        }
        undoManager?.setActionName(actionName)
        geometry = newValue
    }

    // MARK: - Headers and footers

    /// Applies the simple settings of Layout ▸ Header & Footer. A header or footer whose simple
    /// form didn't change keeps its rich content; a changed one is rebuilt from the settings.
    func setHeaderFooter(_ newValue: HeaderFooterSettings) {
        let old = headerFooter
        guard old != newValue else { return }
        for area in HeaderFooterArea.allCases {
            let isHeader = area == .header
            let oldSlots = HeaderFooterContent.templateSlots(old, header: isHeader)
            let newSlots = HeaderFooterContent.templateSlots(newValue, header: isHeader)
            guard oldSlots != newSlots else { continue }
            let text = HeaderFooterContent.legacyParagraph(slots: newSlots, attributes: headerFooterAttributes(area),
                                                           contentWidth: geometry.contentWidth)
            setHeaderFooterText(text, for: HeaderFooterSlot(area, .primary), actionName: nil)
            if headerFooterContent.options.evenAndOddHeaders {
                setHeaderFooterText(text, for: HeaderFooterSlot(area, .even), actionName: nil)
            }
        }
        setHeaderFooterOptions(HeaderFooterContent.legacyOptions(newValue, base: headerFooterContent.options), actionName: nil)
        undoManager?.setActionName(L("Header & Footer"))
    }

    /// Replaces one header/footer text (nil or empty = none). Undoable; marks the document edited.
    func setHeaderFooterText(_ newValue: NSAttributedString?, for slot: HeaderFooterSlot, actionName: String?) {
        let storage = headerFooterContent.storage(slot)
        let new = newValue ?? NSAttributedString()
        let old = NSAttributedString(attributedString: storage)
        guard !old.isEqual(to: new) else { return }
        // Typing in that header must not coalesce across this change (its undo ranges would break).
        headerFooterContent.existingEditorTextView(for: slot)?.breakUndoCoalescing()
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.setHeaderFooterText(old.length == 0 ? nil : old, for: slot, actionName: actionName)
        }
        if let actionName { undoManager?.setActionName(actionName) }
        if new.length > 0 {
            // Pictures wider than the text column are scaled down before they are laid out.
            AttachmentSizing.fitAll(in: new, range: NSRange(location: 0, length: new.length), geometry: geometry)
        }
        storage.setAttributedString(new)
    }

    /// Changes the header/footer options (different first page…). Undoable.
    func setHeaderFooterOptions(_ newValue: HeaderFooterOptions, actionName: String?) {
        let old = headerFooterContent.options
        guard old != newValue else { return }
        undoManager?.registerUndo(withTarget: self) { doc in doc.setHeaderFooterOptions(old, actionName: actionName) }
        if let actionName { undoManager?.setActionName(actionName) }
        headerFooterContent.options = newValue
        for wc in documentWindowControllers {
            wc.engine.headerFooterOptionsDidChange()
            wc.refreshFormatting()
        }
    }

    /// New paragraphs in headers and footers lay out right to left in Hebrew documents.
    var prefersRightToLeft: Bool {
        if rtlSection || TextDefaults.defaultWritingDirection == .rightToLeft { return true }
        let ns = textStorage.mutableString
        guard ns.length > 0 else { return false }
        let sample = ns.substring(with: NSRange(location: 0, length: min(ns.length, 4000)))
        return BidiDetector.rtlRatio(sample) > 0.5
    }

    /// Attributes for new header/footer text: the document's Header/Footer style.
    func headerFooterAttributes(_ area: HeaderFooterArea) -> [NSAttributedString.Key: Any] {
        // By id, else by Word's built-in name ("header"/"footer"): Hebrew Word gives these styles
        // other ids.
        let id = area == .header ? "Header" : "Footer"
        let style = styles.style(id: id).flatMap { $0.kind == .paragraph ? $0 : nil }
            ?? styles.first { $0.kind == .paragraph && $0.name.caseInsensitiveCompare(id) == .orderedSame }
            ?? styles.normal
        var p = style?.paragraph ?? DocParagraph()
        p.runs = []
        p.list = nil
        p.pageBreakBefore = false
        p.sectionBreak = nil
        p.keepWithNext = false
        p.isRTL = prefersRightToLeft
        let width = geometry.contentWidth
        let limit = max(10, width - max(0, p.endIndent) - 1)
        p.tabStops = p.tabStops.map { t in
            var t = t
            if t.position > limit { t.position = limit }
            return t
        }
        if p.tabStops.isEmpty {
            p.tabStops = [DocTabStop(position: floor(width / 2), kind: .center), DocTabStop(position: limit, kind: .end)]
        }
        var defaults = DocRun("")
        defaults.fontFamily = bodyFontFamily
        defaults.fontSize = bodyFontSize
        var run = style?.run ?? DocRun("")
        run.content = .text("")
        var attrs = AttributeMapping.runAttributes(run, defaults: defaults)
        attrs.removeValue(forKey: .link)
        for (k, v) in AttributeMapping.paragraphAttributes(p, list: nil) { attrs[k] = v }
        attrs.removeValue(forKey: .ktavParagraphExtras)
        if let id = style?.id { attrs[.ktavStyle] = id }
        return attrs
    }

    // MARK: - Images

    /// Pasted, dropped, inserted or imported images are scaled to fit the page.
    @objc private func storageWillProcessEditing(_ note: Notification) {
        AttachmentSizing.fitAll(in: textStorage, range: textStorage.editedRange, geometry: geometry)
    }

    // MARK: - Reading

    override func read(from url: URL, ofType typeName: String) throws {
        let format = KtavFileFormat.from(typeName: typeName, url: url)
        for wc in documentWindowControllers { wc.engine.endHeaderFooterEditing() }
        let storedSettings = HeaderFooterStore.load(from: url)

        var docxInfo: DocxInfo?
        var model: DocModel?
        // The bytes for Apple's importer: exactly what was checked, never a second read of the file.
        var checked: Data?
        var damaged = false
        if format == .odt {
            checked = try Self.checkedArchive(Self.boundedContents(of: url), url: url)
        }
        if format == .docx {
            let raw = try Self.boundedContents(of: url)
            // The archive is opened once; the inspector and the reader share it (read-only) and
            // run side by side. Not a ZIP: Apple's importer gets the file (`loadWithAppKit`). A ZIP
            // that `ZipReader` refuses is damaged or hostile and goes to no other parser.
            let zip = ZipReader(data: raw)
            if zip == nil, raw.starts(with: [0x50, 0x4B]) { throw Self.unreadableError(url) }
            if let zip {
                let results = DocxReadResults()
                DispatchQueue.concurrentPerform(iterations: 2) { i in
                    if i == 0 { results.info = DocxInspector.inspect(zip: zip) } else { results.model = try? DocxReader().read(zip: zip) }
                }
                docxInfo = results.info
                model = results.model
                damaged = !zip.damagedEntries.isEmpty
            }
            // Ktav's reader can't open it: Apple's importer may.
            if model == nil { checked = zip == nil ? raw : try Self.checkedArchive(raw, url: url) }
        }

        // The extended attribute describes this file only if Ktav wrote it last (another app may
        // have changed a .docx since).
        let legacyStored = format == .docx && docxInfo?.writtenByKtav != true ? nil : storedSettings
        if let model {
            load(model, docxInfo: docxInfo, storedSettings: legacyStored)
        } else {
            try loadWithAppKit(url: url, data: checked, format: format, docxInfo: docxInfo, storedSettings: legacyStored)
        }

        // Only ask before overwriting when saving would really drop something: a .docx with parts
        // Ktav can't keep or couldn't read (whatever application it names: that is no proof), or a
        // file read by Apple's lossy importer (.doc, .odt and .html without our xattr, and a .docx
        // Ktav's reader couldn't open).
        let lost = (docxInfo?.features ?? []).filter { Self.featuresKtavCannotKeep.contains($0) }
        switch format {
        case .docx:
            isForeignFile = !lost.isEmpty || model == nil || damaged
        case .doc, .odt, .html:
            isForeignFile = storedSettings == nil
        case .rtf, .rtfd, .txt:
            isForeignFile = false
        }
        allowsLossyOverwrite = false
        lossDetails = (damaged ? L("Part of this document is damaged and could not be read.") + " " : "") + Self.describeLoss(features: lost)

        review = ReviewBook()
        reviewBase = nil
        undoManager?.removeAllActions()
        for wc in documentWindowControllers {
            wc.engine.headerFooterOptionsDidChange()
            wc.refreshAll()
        }
    }

    /// A .docx read by Ktav's own reader.
    private func load(_ model: DocModel, docxInfo: DocxInfo?, storedSettings: HeaderFooterSettings?) {
        let family = model.defaultFontFamily.trimmingCharacters(in: .whitespaces)
        bodyFontFamily = family.isEmpty ? KtavSettings.shared.defaultFontFamily : family
        bodyFontSize = model.defaultFontSize > 0 && model.defaultFontSize < 400 ? model.defaultFontSize : KtavSettings.shared.defaultFontSize
        rtlSection = model.rtlSection
        defaultLanguage = model.defaultLanguage
        textEncoding = .utf8

        var g = model.page
        let fallback = KtavSettings.shared.defaultGeometry
        if !(g.width > 100 && g.height > 100 && g.width < 10_000 && g.height < 10_000) {
            g.width = fallback.width
            g.height = fallback.height
        }
        func clampMargin(_ v: Double, _ limit: Double) -> Double { v.isFinite ? max(0, min(v, limit)) : 72 }
        g.margins.left = clampMargin(g.margins.left, g.width / 2 - 18)
        g.margins.right = clampMargin(g.margins.right, g.width / 2 - 18)
        g.margins.top = clampMargin(g.margins.top, g.height / 2 - 18)
        g.margins.bottom = clampMargin(g.margins.bottom, g.height / 2 - 18)
        geometry = g
        styles = Self.completingBuiltInStyles(model.styles, bodyFont: bodyFontFamily, bodySize: bodyFontSize,
                                              rtl: model.rtlSection)

        let width = g.contentWidth
        let body = DocxImport.text(blocks: model.blocks, model: model, contentWidth: width, headerFooter: false)
        let text = body.text

        var pass = DocModelBuilder.PassThrough()
        pass.columns = model.columns
        pass.finalSectionPageNumberStart = model.pageNumberStart
        pass.defaultLatinLanguage = model.defaultLatinLanguage
        pass.defaultEastAsianLanguage = model.defaultEastAsianLanguage
        pass.styleLists = model.lists
        pass.trailingParagraph = body.trailingParagraph
        pass.sectionExtraXML = model.sectionExtraXML
        pass.keepsCoreProperties = true
        pass.title = model.title
        pass.author = model.author

        var options = HeaderFooterOptions()
        options.differentFirstPage = model.differentFirstPage
        options.evenAndOddHeaders = model.evenAndOddHeaders
        options.headerDistance = model.headerDistance.isFinite ? max(0, min(model.headerDistance, g.height / 2)) : 36
        options.footerDistance = model.footerDistance.isFinite ? max(0, min(model.footerDistance, g.height / 2)) : 36
        // `pageNumberStart` is the final section's; the first page's number is the first section's.
        options.pageNumberStart = model.firstPageNumberStart.map { max(0, min(32_767, $0)) }
        options.pageNumberFormat = model.pageNumberFormat
        var texts: [HeaderFooterSlot: NSAttributedString] = [:]
        var trailing: [HeaderFooterSlot: DocParagraph] = [:]
        if model.headers.isEmpty && model.footers.isEmpty {
            // Older Ktav files: the simple settings (custom property or extended attribute) — only
            // when Ktav wrote the file last, as another app may have removed the headers since.
            let fromModel: HeaderFooterSettings? = model.headerFooter.isDefault ? nil : model.headerFooter
            let legacy = docxInfo?.writtenByKtav == true ? (fromModel ?? docxInfo?.headerFooter ?? storedSettings) : nil
            if let legacy, !legacy.isDefault {
                texts = HeaderFooterContent.legacyTexts(legacy, contentWidth: width, attributes: headerFooterAttributes)
                options = HeaderFooterContent.legacyOptions(legacy, base: options)
            }
        } else {
            for (area, set) in [(HeaderFooterArea.header, model.headers), (.footer, model.footers)] {
                let variants: [(HeaderFooterKind, [DocBlock]?)] = [(.primary, set.primary), (.first, set.first), (.even, set.even)]
                for (kind, blocks) in variants {
                    guard let blocks, !blocks.isEmpty else { continue }
                    let t = DocxImport.text(blocks: blocks, model: model, contentWidth: width, headerFooter: true)
                    let slot = HeaderFooterSlot(area, kind)
                    if t.text.length > 0 { texts[slot] = t.text }
                    if let p = t.trailingParagraph { trailing[slot] = p }
                }
            }
        }
        for t in texts.values {
            AttachmentSizing.fitAll(in: t, range: NSRange(location: 0, length: t.length), geometry: g)
        }
        // Earlier sections like the final one at import get its edits when saving.
        let hasSections = model.blocks.contains { if case .paragraph(let p) = $0 { return p.section != nil }; return false }
        if hasSections {
            pass.importedFinalSection = DocModelBuilder.FinalSection(
                headers: model.headers, footers: model.footers, page: model.page, shownPage: g,
                headerDistance: model.headerDistance, footerDistance: model.footerDistance,
                shownHeaderDistance: options.headerDistance, shownFooterDistance: options.footerDistance,
                differentFirstPage: model.differentFirstPage, pageNumberFormat: model.pageNumberFormat)
        }
        passThrough = pass
        headerFooterContent.replaceAll(texts: texts, options: options, trailingParagraphs: trailing)
        textStorage.setAttributedString(text)
    }

    /// The file's bytes, read only up to the size `ZipReader` accepts.
    private static func boundedContents(of url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let limit = ZipReader.maximumArchiveSize
        var data = Data()
        while data.count <= limit, let chunk = try handle.read(upToCount: min(4 << 20, limit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
        }
        guard data.count <= limit else { throw unreadableError(url) }
        return data
    }

    /// `data` if it is an archive whose every entry is sound, so that Apple's importers can have it.
    private static func checkedArchive(_ data: Data, url: URL) throws -> Data {
        guard let zip = ZipReader(data: data), zip.validateAllEntries() else { throw unreadableError(url) }
        return data
    }

    private static func unreadableError(_ url: URL) -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
            NSURLErrorKey: url,
            NSLocalizedDescriptionKey: L("This document is damaged, unsupported, or exceeds the safe size limit."),
        ])
    }

    /// Apple's importers (RTF, RTFD, plain text, HTML, ODT, DOC, and .docx files Ktav's reader
    /// can't open). `data`: the file's checked contents, for archives.
    private func loadWithAppKit(url: URL, data: Data?, format: KtavFileFormat, docxInfo: DocxInfo?, storedSettings: HeaderFooterSettings?) throws {
        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: format.documentType]
        if format == .txt || format == .html {
            // Force UTF-8 only when the bytes really are UTF-8; otherwise AppKit detects the
            // encoding (UTF-16 with a BOM, Windows-1255 Hebrew, an HTML <meta charset>…).
            if let raw = try? Data(contentsOf: url) {
                if String(data: raw, encoding: .utf8) != nil {
                    options[.characterEncoding] = String.Encoding.utf8.rawValue
                } else if format == .txt, let detected = Self.detectedEncoding(of: raw) {
                    // AppKit's own guess reads legacy Hebrew (Windows-1255) as Mac Roman.
                    options[.characterEncoding] = detected.rawValue
                }
            }
        }

        var attributes: NSDictionary?
        let loaded = try data.map { try NSAttributedString(data: $0, options: options, documentAttributes: &attributes) }
            ?? NSAttributedString(url: url, options: options, documentAttributes: &attributes)
        let attrs = attributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:]

        bodyFontFamily = docxInfo?.defaultFontFamily ?? KtavSettings.shared.defaultFontFamily
        bodyFontSize = docxInfo?.defaultFontSize ?? KtavSettings.shared.defaultFontSize
        if let raw = attrs[.characterEncoding] as? UInt {
            textEncoding = String.Encoding(rawValue: raw)
        } else if let n = attrs[.characterEncoding] as? NSNumber {
            textEncoding = String.Encoding(rawValue: n.uintValue)
        }

        var g = KtavSettings.shared.defaultGeometry
        if format != .txt {
            if let v = attrs[.paperSize] as? NSValue {
                let s = v.sizeValue
                if s.width > 100 && s.height > 100 && s.width <= 14_400 && s.height <= 14_400 { g.width = Double(s.width); g.height = Double(s.height) }
            }
            func margin(_ k: NSAttributedString.DocumentAttributeKey) -> Double? {
                guard let n = attrs[k] as? NSNumber, n.doubleValue >= 0, n.doubleValue < 400 else { return nil }
                return n.doubleValue
            }
            g.margins.left = margin(.leftMargin) ?? g.margins.left
            g.margins.right = margin(.rightMargin) ?? g.margins.right
            g.margins.top = margin(.topMargin) ?? g.margins.top
            g.margins.bottom = margin(.bottomMargin) ?? g.margins.bottom
        }
        geometry = g
        let normalized = Self.normalizeImported(loaded, format: format)
        rtlSection = BidiDetector.rtlRatio(normalized.string) > 0.5
        defaultLanguage = nil
        passThrough = DocModelBuilder.PassThrough()
        styles = WordStyles.builtIn(bodyFont: bodyFontFamily, bodySize: bodyFontSize, rtl: rtlSection)

        // Ktav's simple header/footer settings, converted to rich content.
        var texts: [HeaderFooterSlot: NSAttributedString] = [:]
        var hfOptions = HeaderFooterOptions()
        let ktavProperty = docxInfo?.writtenByKtav == true ? docxInfo?.headerFooter : nil
        if let legacy = ktavProperty ?? storedSettings, !legacy.isDefault {
            texts = HeaderFooterContent.legacyTexts(legacy, contentWidth: g.contentWidth, attributes: headerFooterAttributes)
            hfOptions = HeaderFooterContent.legacyOptions(legacy)
        }
        headerFooterContent.replaceAll(texts: texts, options: hfOptions)
        textStorage.setAttributedString(normalized)
    }

    /// The file's styles plus Word's built-in ones it doesn't define (Heading 1–9, Title, Quote,
    /// List Paragraph…), in the document's body font, so the Styles gallery can apply them and
    /// saving writes their full definitions. A built-in style counts as present when the file has
    /// a style with its id or its (English, built-in) name.
    static func completingBuiltInStyles(_ styles: [DocStyle], bodyFont: String, bodySize: Double, rtl: Bool) -> [DocStyle] {
        let builtIn = WordStyles.builtIn(bodyFont: bodyFont, bodySize: bodySize, rtl: rtl)
        guard !styles.isEmpty else { return builtIn }
        let ids = Set(styles.map { $0.id.lowercased() })
        let names = Set(styles.map { $0.name.lowercased() })
        let defaultKinds = Set(styles.filter { $0.isDefault }.map { $0.kind })
        let normalId = styles.normal?.id ?? "Normal"
        var result = styles
        for var s in builtIn {
            guard !ids.contains(s.id.lowercased()), !names.contains(s.name.lowercased()) else { continue }
            if s.isDefault && defaultKinds.contains(s.kind) { continue }
            if s.kind == .paragraph && s.headingLevel > 0, styles.heading(s.headingLevel) != nil { continue }
            if normalId != "Normal" {
                if s.basedOn == "Normal" { s.basedOn = normalId }
                if s.next == "Normal" { s.next = normalId }
            }
            result.append(s)
        }
        return result
    }

    /// Word features that are lost when Ktav saves a .docx (everything else is kept).
    /// Fields (TOC, REF…) and content controls are kept (`.ktavComplexField`, the controls' content).
    static let featuresKtavCannotKeep: Set<DocxFeature> = [.comments, .trackedChanges, .textBoxes, .equations, .drawings,
                                                           .embeddedObjects]

    static func describeLoss(features: [DocxFeature]) -> String {
        guard !features.isEmpty else {
            return L("Saving this document in Ktav may change some of its formatting.")
        }
        let list = features.map { L($0.englishName) }.joined(separator: L(", "))
        return String(format: L("Saving this document in Ktav may remove: %@."), list)
    }

    /// The encoding of a plain-text file that isn't UTF-8: a BOM, or a guess favoring Hebrew.
    static func detectedEncoding(of data: Data) -> String.Encoding? {
        let windowsHebrew = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsHebrew.rawValue)))
        let isoHebrew = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.isoLatinHebrew.rawValue)))
        var converted: NSString?
        var lossy: ObjCBool = false
        let raw = NSString.stringEncoding(for: data, encodingOptions: [
            .suggestedEncodingsKey: [windowsHebrew.rawValue, isoHebrew.rawValue, String.Encoding.utf16.rawValue],
            .likelyLanguageKey: "he",
            .allowLossyKey: false,
        ], convertedString: &converted, usedLossyConversion: &lossy)
        return raw == 0 ? nil : String.Encoding(rawValue: raw)
    }

    /// Imported text gets sensible defaults: plain text receives the default font and paragraph
    /// style; paragraphs without an explicit direction stay "natural" so that Hebrew paragraphs
    /// automatically flow right-to-left.
    static func normalizeImported(_ s: NSAttributedString, format: KtavFileFormat) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: s)
        let full = NSRange(location: 0, length: m.length)
        guard full.length > 0 else { return m }
        if format == .txt {
            m.setAttributes(TextDefaults.typingAttributes(), range: full)
            // Plain text has no direction information: decide per paragraph.
            let ns = m.string as NSString
            ns.enumerateSubstrings(in: full, options: [.byParagraphs, .substringNotRequired]) { _, sub, enclosing, _ in
                let ps = EditorTextView.mutableStyle(TextDefaults.paragraphStyle())
                if ps.baseWritingDirection != .natural {
                    switch BidiDetector.firstStrongDirection(ns.substring(with: sub)) {
                    case .rightToLeft: ps.baseWritingDirection = .rightToLeft
                    case .leftToRight: ps.baseWritingDirection = .leftToRight
                    case .neutral: break
                    }
                }
                m.addAttribute(.paragraphStyle, value: ps, range: enclosing)
            }
        } else {
            m.enumerateAttribute(.foregroundColor, in: full, options: []) { value, range, _ in
                if value == nil { m.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
            }
            // Apple's HTML importer ends the last <p> with a paragraph break (an extra empty
            // paragraph); saving writes an empty last paragraph as one more <p>, see `write`.
            if format == .html, m.length > 0, EditorTextView.isParagraphBreak(m.mutableString.character(at: m.length - 1)) {
                m.deleteCharacters(in: NSRange(location: m.length - 1, length: 1))
            }
        }
        return m
    }

    // MARK: - Data safety

    /// Error offered when a file is about to be overwritten and Ktav would drop parts of it. A plain NSError with an Objective-C recovery attempter (as TextEdit does):
    /// Swift's RecoverableError bridging force-casts the error back when an option is chosen, which
    /// crashes if AppKit hands the attempter a re-wrapped error.
    func lossyEditError(context: LossyEditRecoveryAttempter.Context) -> NSError? {
        guard isForeignFile, !allowsLossyOverwrite, fileURL != nil else { return nil }
        let attempter = LossyEditRecoveryAttempter(document: self, context: context)
        return NSError(domain: Self.errorDomain, code: 1, userInfo: [
            NSLocalizedDescriptionKey: L("Are you sure you want to modify the document in place?"),
            NSLocalizedRecoverySuggestionErrorKey: lossDetails + " " + L("You can duplicate it and edit the copy instead."),
            NSLocalizedRecoveryOptionsErrorKey: [L("Duplicate"), L("Cancel"), L("Overwrite")],
            NSRecoveryAttempterErrorKey: attempter,
        ])
    }

    static let errorDomain = "app.ktav.document"

    /// NSDocument calls this when the user first edits the document and before autosaving in
    /// place. For a file made by another app that Ktav can't save without losing something, we ask
    /// first (Duplicate / Cancel / Overwrite), as TextEdit does. NSDocument undoes the edit unless
    /// the user chooses Overwrite.
    override func checkAutosavingSafety() throws {
        try super.checkAutosavingSafety()
        if let error = lossyEditError(context: .edit) { throw error }
    }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        // NSTextView merges typing into one undo step; break it on every save so that typing after
        // a save counts as a new change (otherwise the document could look saved when it isn't).
        for case let wc as DocumentWindowController in windowControllers {
            for tv in wc.engine.textViews { tv.breakUndoCoalescing() }
            wc.engine.headerFooterEditorView?.breakUndoCoalescing()
        }
        // Every way of writing over the opened file asks: Save, but also Save As and Export onto
        // itself, and an autosave that got past checkAutosavingSafety().
        let isAutosave = saveOperation == .autosaveInPlaceOperation || saveOperation == .autosaveElsewhereOperation
        if isOpenedFile(url), let error = lossyEditError(context: isAutosave ? .edit : .save) {
            completionHandler(error)
            return
        }
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            // The document's file is Ktav's own only once it has really been replaced.
            if error == nil, saveOperation != .saveToOperation, saveOperation != .autosaveElsewhereOperation {
                self?.isForeignFile = false
            }
            completionHandler(error)
        }
    }

    /// Whether `url` is the document's file, also under another spelling (letter case, a link).
    private func isOpenedFile(_ url: URL) -> Bool {
        guard let fileURL else { return false }
        if url.standardizedFileURL == fileURL.standardizedFileURL { return true }
        func identity(_ u: URL) -> NSObjectProtocol? {
            (try? URL(fileURLWithPath: u.resolvingSymlinksInPath().path).resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier
        }
        guard let a = identity(url), let b = identity(fileURL) else { return false }
        return a.isEqual(b)
    }

    fileprivate func allowLossyOverwrite() {
        allowsLossyOverwrite = true
    }

    // MARK: - Writing

    func documentAttributes(for format: KtavFileFormat) -> [NSAttributedString.DocumentAttributeKey: Any] {
        var a: [NSAttributedString.DocumentAttributeKey: Any] = [
            .documentType: format.documentType,
            .paperSize: NSValue(size: NSSize(width: geometry.width, height: geometry.height)),
            .leftMargin: geometry.margins.left,
            .rightMargin: geometry.margins.right,
            .topMargin: geometry.margins.top,
            .bottomMargin: geometry.margins.bottom,
        ]
        if format == .txt || format == .html {
            // Keep the file's original encoding when the text still fits in it.
            let encoding = textStorage.string.canBeConverted(to: textEncoding) ? textEncoding : .utf8
            a[.characterEncoding] = encoding.rawValue
        }
        if let name = fileURL?.deletingPathExtension().lastPathComponent { a[.title] = name }
        let author = NSFullUserName()
        if !author.isEmpty { a[.author] = author }
        return a
    }

    /// .docx is written on a background thread (autosaves of long documents don't stall typing):
    /// the model is built while NSDocument still blocks the main thread, then the main thread is
    /// released before the XML is generated, compressed and written.
    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String,
                                         for saveOperation: NSDocument.SaveOperationType) -> Bool {
        KtavFileFormat.from(typeName: typeName, url: url) == .docx
    }

    override func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                        originalContentsURL absoluteOriginalContentsURL: URL?) throws {
        let format = KtavFileFormat.from(typeName: typeName, url: url)
        // Table rows split at page ends are one row in the file.
        let joined = TableRowSplitter.joined(NSAttributedString(attributedString: textStorage))
        // Only .docx holds notes; the other formats get them as text after the document.
        let snapshot = format == .docx ? joined : DocumentNotes.flattened(joined, document: self)

        switch format {
        case .docx:
            // Everything that reads the document's state happens before unblockUserInteraction().
            var model = DocModelBuilder.build(from: snapshot, geometry: geometry, styles: styles,
                                              headerFooter: headerFooterContent, defaultFontFamily: bodyFontFamily,
                                              defaultFontSize: bodyFontSize, rtlSection: rtlSection,
                                              defaultLanguage: defaultLanguage, passThrough: passThrough)
            if passThrough.keepsCoreProperties {
                // An opened .docx keeps its own title and author (none stays none).
                model.title = passThrough.title
                model.author = passThrough.author
            } else {
                model.title = url.deletingPathExtension().lastPathComponent
                let author = NSFullUserName()
                model.author = author.isEmpty ? nil : author
            }
            let legacy = headerFooterContent.legacySettings()
            unblockUserInteraction()
            let data = DocxWriter().write(model)
            try Self.checkWritableArchive(data, url: url)
            try data.write(to: url, options: .atomic)
            HeaderFooterStore.save(legacy, to: url)
            return
        case .rtfd:
            // Formats without Ktav lists get the list markers as text.
            let text = ListMarkerText.materialized(snapshot, plainText: false)
            let range = NSRange(location: 0, length: text.length)
            let wrapper = try text.fileWrapper(from: range, documentAttributes: documentAttributes(for: format))
            try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
        case .txt:
            // Not AppKit's plain-text exporter: it adds bidi control characters (U+200F, U+202A…)
            // to right-to-left paragraphs, which then become part of the text.
            let text = ListMarkerText.materialized(snapshot, plainText: true).string
            let data = text.data(using: textEncoding) ?? Data(text.utf8)
            try data.write(to: url, options: .atomic)
        default:
            let text = NSMutableAttributedString(attributedString: ListMarkerText.materialized(snapshot, plainText: false))
            // The HTML exporter writes "…" and "…\n" alike: an empty last paragraph needs one more break.
            if format == .html, text.length > 0, EditorTextView.isParagraphBreak(text.mutableString.character(at: text.length - 1)) {
                text.append(NSAttributedString(string: "\n", attributes: text.attributes(at: text.length - 1, effectiveRange: nil)))
            }
            let range = NSRange(location: 0, length: text.length)
            let data = try text.data(from: range, documentAttributes: documentAttributes(for: format))
            if format == .odt { try Self.checkWritableArchive(data, url: url) }
            try data.write(to: url, options: .atomic)
        }
        // Always written: it also marks the file as "written by Ktav", and keeps a simple form of
        // the headers/footers for formats that can't hold them.
        HeaderFooterStore.save(headerFooterContent.legacySettings(), to: url)
    }

    /// A file is never replaced with an archive that Ktav would refuse to open again.
    static func checkWritableArchive(_ data: Data, url: URL) throws {
        guard let zip = ZipReader(data: data), zip.validateAllEntries() else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSURLErrorKey: url,
                NSLocalizedDescriptionKey: L("The document could not be safely saved within the supported archive limits."),
            ])
        }
    }

    // MARK: - Printing & PDF

    func makePrintInfo() -> NSPrintInfo {
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.orientation = geometry.orientation == .landscape ? .landscape : .portrait
        info.paperSize = NSSize(width: geometry.width, height: geometry.height)
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        return info
    }

    /// An off-screen, fully paginated copy of the document for printing / PDF export. Throws when
    /// some of the text can't be placed on any page, rather than print without it.
    func makePrintEngine() throws -> PagedTextEngine {
        // Ktav shows the notes after the text, not at the foot of each page.
        let copy = NSTextStorage(attributedString: DocumentNotes.flattened(textStorage, document: self))
        let engine = PagedTextEngine(textStorage: copy, geometry: geometry, headerFooter: HeaderFooterSettings(),
                                     bodyFontFamily: bodyFontFamily, bodyFontSize: bodyFontSize, interactive: false)
        engine.headerFooterContent = headerFooterContent.snapshot()
        engine.paginateFully()
        guard engine.paginationComplete else {
            engine.detach()
            throw NSError(domain: Self.errorDomain, code: 2, userInfo: [
                NSLocalizedDescriptionKey: L("Some content does not fit on the page. Check line spacing, image sizes and page margins before printing or exporting."),
            ])
        }
        return engine
    }

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = makePrintInfo()
        for (k, v) in printSettings { info.dictionary()[k.rawValue] = v }
        let engine = try makePrintEngine()
        let op = NSPrintOperation(view: engine.canvas, printInfo: info)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        // Paper size and orientation come from Layout ▸ Page Setup (pages are already laid out).
        op.printPanel.options.formUnion([.showsCopies, .showsPageRange, .showsScaling, .showsPreview])
        op.jobTitle = displayName
        objc_setAssociatedObject(op, &Self.engineKey, engine, .OBJC_ASSOCIATION_RETAIN)
        return op
    }

    private static var engineKey = 0

    @objc func exportAsPDF(_ sender: Any?) {
        guard let window = windowForSheet else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        let base = (displayName as NSString).deletingPathExtension
        panel.nameFieldStringValue = base + ".pdf"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            DispatchQueue.main.async { self.writePDF(to: url) }
        }
    }

    func writePDF(to url: URL) {
        do { try exportPDF(to: url) } catch { presentError(error) }
    }

    /// Throws, without touching `url`, when the pages would miss some of the text.
    func exportPDF(to url: URL) throws {
        let engine = try makePrintEngine()
        let info = makePrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] = url
        let op = NSPrintOperation(view: engine.canvas, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = true
        op.jobTitle = displayName
        op.run()
        withExtendedLifetime(engine) {}
    }

    // MARK: - Header & footer commands (responder chain; see docs/ARCHITECTURE.md)

    @objc func editHeader(_ sender: Any?) { activeWindowController?.beginEditingHeaderFooter(.header) }
    @objc func editFooter(_ sender: Any?) { activeWindowController?.beginEditingHeaderFooter(.footer) }
    @objc func closeHeaderFooter(_ sender: Any?) { activeWindowController?.endEditingHeaderFooter() }

    @objc func removeHeader(_ sender: Any?) { removeHeaderFooter(.header, actionName: L("Remove Header")) }
    @objc func removeFooter(_ sender: Any?) { removeHeaderFooter(.footer, actionName: L("Remove Footer")) }

    func removeHeaderFooter(_ area: HeaderFooterArea, actionName: String) {
        for wc in documentWindowControllers {
            if let e = wc.engine.headerFooterEditing, e.slot.area == area { wc.endEditingHeaderFooter() }
        }
        for kind in HeaderFooterKind.allCases {
            setHeaderFooterText(nil, for: HeaderFooterSlot(area, kind), actionName: nil)
        }
        undoManager?.setActionName(actionName)
    }

    /// Insert ▸ Page Number. Tag 0–5: top left/center/right, bottom left/center/right; the
    /// represented object is the format ("{page}", "Page {page} of {pages}"…).
    @objc func insertPageNumber(_ sender: Any?) {
        let tag = max(0, min(5, EditorTextView.tag(of: sender)))
        var format = (EditorTextView.represented(sender) as? String) ?? "{page}"
        if !format.contains("{page") { format = "{page}" }
        let area: HeaderFooterArea = tag < 3 ? .header : .footer
        let alignment: NSTextAlignment = [.left, .center, .right][tag % 3]
        var kinds: [HeaderFooterKind] = [.primary]
        if headerFooterContent.options.evenAndOddHeaders { kinds.append(.even) }
        if let e = activeWindowController?.engine.headerFooterEditing, e.slot.area == area, !kinds.contains(e.slot.kind) {
            kinds.append(e.slot.kind)   // the header/footer being edited gets it too
        }
        for kind in kinds {
            let slot = HeaderFooterSlot(area, kind)
            let new = PageNumberEditing.insertingPageNumber(into: headerFooterContent.text(slot), format: format,
                                                            alignment: alignment, atTop: area == .header,
                                                            attributes: headerFooterAttributes(area))
            setHeaderFooterText(new, for: slot, actionName: nil)
        }
        undoManager?.setActionName(L("Page Number"))
    }

    @objc func removePageNumbers(_ sender: Any?) {
        for slot in HeaderFooterSlot.all {
            guard let text = headerFooterContent.text(slot), HeaderFooterFields.containsFields(text) else { continue }
            let new = PageNumberEditing.removingPageNumbers(from: text)
            setHeaderFooterText(new.length == 0 ? nil : new, for: slot, actionName: nil)
        }
        undoManager?.setActionName(L("Remove Page Numbers"))
    }

    @objc func insertPageNumberField(_ sender: Any?) {
        if activeWindowController?.engine.insertHeaderFooterField(HeaderFooterFields.page) != true { NSSound.beep() }
    }

    @objc func insertPageCountField(_ sender: Any?) {
        if activeWindowController?.engine.insertHeaderFooterField(HeaderFooterFields.pageCount) != true { NSSound.beep() }
    }

    @objc func toggleDifferentFirstPage(_ sender: Any?) {
        var o = headerFooterContent.options
        o.differentFirstPage.toggle()
        setHeaderFooterOptions(o, actionName: L("Different First Page"))
    }

    private static let headerFooterActions: Set<Selector> = [
        #selector(editHeader(_:)), #selector(editFooter(_:)), #selector(closeHeaderFooter(_:)),
        #selector(removeHeader(_:)), #selector(removeFooter(_:)), #selector(insertPageNumber(_:)),
        #selector(removePageNumbers(_:)), #selector(insertPageNumberField(_:)), #selector(insertPageCountField(_:)),
        #selector(toggleDifferentFirstPage(_:)),
    ]

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let action = menuItem.action, Self.headerFooterActions.contains(action) {
            return validateHeaderFooterItem(menuItem, action: action)
        }
        // NSDocument declares NSMenuItemValidation; fall back to the generic validation should
        // its implementation ever be missing.
        if NSDocument.instancesRespond(to: #selector(NSDocument.validateMenuItem(_:))) {
            return super.validateMenuItem(menuItem)
        }
        return super.validateUserInterfaceItem(menuItem)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if let action = item.action, Self.headerFooterActions.contains(action) {
            return validateHeaderFooterItem(item, action: action)
        }
        return super.validateUserInterfaceItem(item)
    }

    private func validateHeaderFooterItem(_ item: NSValidatedUserInterfaceItem, action: Selector) -> Bool {
        let wc = activeWindowController
        if wc?.window?.attachedSheet != nil { return false }   // nothing may change behind an open sheet
        let editing = wc?.engine.headerFooterEditing
        let menuItem = item as? NSMenuItem
        switch action {
        case #selector(editHeader(_:)):
            menuItem?.state = editing?.slot.area == .header ? .on : .off
            return wc != nil
        case #selector(editFooter(_:)):
            menuItem?.state = editing?.slot.area == .footer ? .on : .off
            return wc != nil
        case #selector(closeHeaderFooter(_:)), #selector(insertPageNumberField(_:)), #selector(insertPageCountField(_:)):
            return editing != nil
        case #selector(removeHeader(_:)):
            return headerFooterContent.hasContent(.header)
        case #selector(removeFooter(_:)):
            return headerFooterContent.hasContent(.footer)
        case #selector(removePageNumbers(_:)):
            return headerFooterContent.containsFields
        case #selector(toggleDifferentFirstPage(_:)):
            menuItem?.state = headerFooterContent.options.differentFirstPage ? .on : .off
            return true
        default:
            return true
        }
    }
}

/// Handles the choice in "Are you sure you want to modify the document in place?".
/// Duplicate moves the edit into an untitled copy (NSDocument then undoes it in the original);
/// Cancel undoes it; Overwrite allows saving in place from now on.
final class LossyEditRecoveryAttempter: NSObject {
    enum Context { case edit, save }

    private weak var document: KtavDocument?
    private let context: Context

    init(document: KtavDocument, context: Context) {
        self.document = document
        self.context = context
    }

    /// Returns true when the user chose to overwrite.
    private func recover(optionIndex: Int) -> Bool {
        guard let document else { return false }
        switch optionIndex {
        case 0:   // Duplicate: the copy gets the current text, including the edit.
            do {
                _ = try document.duplicate()
            } catch {
                DispatchQueue.main.async { document.presentError(error) }
            }
            return false
        case 2:   // Overwrite
            document.allowLossyOverwrite()
            if context == .save {
                DispatchQueue.main.async { document.save(nil) }
            }
            return true
        default:
            return false
        }
    }

    override func attemptRecovery(fromError error: Error, optionIndex recoveryOptionIndex: Int) -> Bool {
        recover(optionIndex: recoveryOptionIndex)
    }

    override func attemptRecovery(fromError error: Error, optionIndex recoveryOptionIndex: Int, delegate: Any?,
                                  didRecoverSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        let recovered = recover(optionIndex: recoveryOptionIndex)
        // Report back: -didPresentErrorWithRecovery:(BOOL)didRecover contextInfo:(void *)contextInfo
        guard let target = delegate as? NSObject, let selector = didRecoverSelector,
              target.responds(to: selector) else { return }
        typealias DidRecover = @convention(c) (NSObject, Selector, ObjCBool, UnsafeMutableRawPointer?) -> Void
        let imp = target.method(for: selector)
        let function = unsafeBitCast(imp, to: DidRecover.self)
        function(target, selector, ObjCBool(recovered), contextInfo)
    }
}
