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

    /// Formats where import/export can drop content (comments, tracked changes, Word headers…).
    /// RTF/RTFD and plain text retain the existing TextEdit-style handling.
    var requiresOverwriteApproval: Bool {
        switch self {
        case .docx, .doc, .odt, .html: return true
        case .rtf, .rtfd, .txt: return false
        }
    }
}

/// Header/footer settings are also stored in an extended attribute on the file, so formats that
/// can't hold them (RTF, ODT…) keep them too. This metadata is not trusted as proof of origin.
/// Flags in the name (see <sys/xattr_flags.h>): C = depends on the contents, so a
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

@objc(KtavDocument)
final class KtavDocument: NSDocument {

    /// The document text; every window's layout manager attaches to this storage.
    let textStorage = NSTextStorage()
    var review = ReviewBook()
    var reviewBase: NSAttributedString?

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

    var headerFooter = HeaderFooterSettings() {
        didSet {
            guard headerFooter != oldValue else { return }
            for case let wc as DocumentWindowController in windowControllers { wc.engine.headerFooter = headerFooter }
        }
    }

    /// The document's body font, captured when it is created or opened, so changing Settings
    /// later doesn't alter documents that are already open.
    private(set) var bodyFontFamily = KtavSettings.shared.defaultFontFamily
    private(set) var bodyFontSize = KtavSettings.shared.defaultFontSize

    // Data safety for files made by other apps (see checkAutosavingSafety()).
    private(set) var protectsOriginal = false
    private var lossDetails = ""
    fileprivate var allowsLossyOverwrite = false
    /// Encoding of an opened plain-text or HTML file, written back unchanged.
    private var textEncoding: String.Encoding = .utf8

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(storageWillProcessEditing(_:)),
                                               name: NSTextStorage.willProcessEditingNotification, object: textStorage)
    }

    override class var autosavesInPlace: Bool { true }

    override func makeWindowControllers() {
        addWindowController(DocumentWindowController(document: self))
    }

    // MARK: - Undoable layout changes

    func setGeometry(_ newValue: PageGeometry, actionName: String = L("Page Setup")) {
        let old = geometry
        guard old != newValue else { return }
        undoManager?.registerUndo(withTarget: self) { doc in doc.setGeometry(old, actionName: actionName) }
        undoManager?.setActionName(actionName)
        geometry = newValue
    }

    func setHeaderFooter(_ newValue: HeaderFooterSettings) {
        let old = headerFooter
        guard old != newValue else { return }
        undoManager?.registerUndo(withTarget: self) { doc in doc.setHeaderFooter(old) }
        undoManager?.setActionName(L("Header & Footer"))
        headerFooter = newValue
    }

    // MARK: - Images

    /// Pasted, dropped, inserted or imported images are scaled to fit the page.
    @objc private func storageWillProcessEditing(_ note: Notification) {
        AttachmentSizing.fitAll(in: textStorage, range: textStorage.editedRange, geometry: geometry)
    }

    // MARK: - Reading

    override func read(from url: URL, ofType typeName: String) throws {
        let format = KtavFileFormat.from(typeName: typeName, url: url)
        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: format.documentType]
        var docxInfo: DocxInfo?
        var numbering: [DocxNumberingReader.Paragraph]?
        var tableGrids: [[Double]]?
        var validatedArchive: Data?

        switch format {
        case .txt, .html:
            // Force UTF-8 only when the bytes really are UTF-8; otherwise AppKit detects the
            // encoding (UTF-16 with a BOM, Windows-1255 Hebrew, an HTML <meta charset>…).
            if let raw = try? Data(contentsOf: url), String(data: raw, encoding: .utf8) != nil {
                options[.characterEncoding] = String.Encoding.utf8.rawValue
            }
        case .docx, .odt:
            // Read a bounded snapshot and validate every entry before invoking AppKit. Passing
            // those same bytes to AppKit also prevents a second, unchecked read of the URL.
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var raw = Data()
            while raw.count <= ZipReader.maximumArchiveSize {
                let count = min(1024 * 1024, ZipReader.maximumArchiveSize + 1 - raw.count)
                guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else { break }
                raw.append(chunk)
            }
            guard let zip = ZipReader(data: raw), zip.validateAllEntries() else {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError,
                              userInfo: [NSURLErrorKey: url, NSLocalizedDescriptionKey: L("This document is damaged, unsupported, or exceeds the safe size limit.")])
            }
            if format == .docx {
                docxInfo = DocxInspector.inspect(zip)
                numbering = DocxNumberingReader.read(zip)
                tableGrids = DocxNumberingReader.readTableGrids(zip)
            }
            validatedArchive = raw
        default:
            break
        }

        var attributes: NSDictionary?
        let loaded: NSAttributedString
        if let validatedArchive {
            loaded = try NSAttributedString(data: validatedArchive, options: options, documentAttributes: &attributes)
        } else {
            loaded = try NSAttributedString(url: url, options: options, documentAttributes: &attributes)
        }
        let attrs = attributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:]

        let storedSettings = HeaderFooterStore.load(from: url)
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
                if s.width.isFinite, s.height.isFinite, (100...14_400).contains(s.width), (100...14_400).contains(s.height) {
                    g.width = Double(s.width); g.height = Double(s.height)
                }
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
        headerFooter = docxInfo?.headerFooter ?? storedSettings ?? HeaderFooterSettings()

        // A document's application name and extended attributes are editable metadata, not
        // proof that the importer can preserve its contents. Always protect an opened original.
        protectsOriginal = format.requiresOverwriteApproval
        allowsLossyOverwrite = false
        lossDetails = Self.describeLoss(features: docxInfo?.features ?? [])

        let normalized = Self.normalizeImported(loaded, format: format)
        if let tableGrids { DocxListImport.restoreTableGrids(in: normalized, grids: tableGrids) }
        reviewBase = nil
        review = ReviewBook()
        textStorage.setAttributedString(numbering.map { DocxListImport.restore(in: normalized, paragraphs: $0) } ?? normalized)
        undoManager?.removeAllActions()
        for case let wc as DocumentWindowController in windowControllers { wc.refreshAll() }
    }

    static func describeLoss(features: [DocxFeature]) -> String {
        guard !features.isEmpty else {
            return L("Saving this document in Ktav may change some of its formatting.")
        }
        let list = features.map { L($0.englishName) }.joined(separator: L(", "))
        return String(format: L("Saving this document in Ktav may remove: %@."), list)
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
                let ps = TextDefaults.paragraphStyle().mutableCopy() as! NSMutableParagraphStyle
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
        }
        return m
    }

    // MARK: - Data safety

    /// Error offered when a potentially lossy existing file is about to be overwritten.
    func lossyEditError() -> KtavLossyEditError? {
        guard protectsOriginal, !allowsLossyOverwrite, fileURL != nil else { return nil }
        return KtavLossyEditError(document: self, details: lossDetails)
    }

    /// NSDocument calls this when the user first edits the document and before autosaving in
    /// place. For a potentially lossy existing file we ask first (Duplicate / Cancel / Overwrite), as
    /// TextEdit does, instead of silently replacing it with what Ktav could import.
    override func checkAutosavingSafety() throws {
        try super.checkAutosavingSafety()
        if let error = lossyEditError() { throw error }
    }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        // NSTextView merges typing into one undo step; break it on every save so that typing after
        // a save counts as a new change (otherwise the document could look saved when it isn't).
        for case let wc as DocumentWindowController in windowControllers {
            for tv in wc.engine.textViews { tv.breakUndoCoalescing() }
        }
        if url.standardizedFileURL == fileURL?.standardizedFileURL, let error = lossyEditError() {
            completionHandler(error)
            return
        }
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            // Only clear the protection after NSDocument has successfully committed the save.
            if error == nil, saveOperation != .saveToOperation, saveOperation != .autosaveElsewhereOperation {
                self?.protectsOriginal = false
            }
            completionHandler(error)
        }
    }

    fileprivate func duplicateForLossyEdit() {
        do {
            _ = try duplicate()
        } catch {
            presentError(error)
        }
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

    override func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                        originalContentsURL absoluteOriginalContentsURL: URL?) throws {
        let format = KtavFileFormat.from(typeName: typeName, url: url)
        let snapshot = format == .docx ? NSAttributedString(attributedString: textStorage)
                                       : DocumentNotes.flattened(textStorage)
        let range = NSRange(location: 0, length: snapshot.length)

        switch format {
        case .docx:
            var model = DocModelBuilder.build(from: snapshot, geometry: geometry, headerFooter: headerFooter,
                                              defaultFontFamily: bodyFontFamily, defaultFontSize: bodyFontSize)
            model.title = url.deletingPathExtension().lastPathComponent
            let author = NSFullUserName()
            model.author = author.isEmpty ? nil : author
            let data = DocxWriter().write(model)
            try Self.checkWritableArchive(data, url: url)
            try data.write(to: url, options: .atomic)
        case .rtfd:
            let wrapper = try snapshot.fileWrapper(from: range, documentAttributes: documentAttributes(for: format))
            try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
        default:
            let data = try snapshot.data(from: range, documentAttributes: documentAttributes(for: format))
            if format == .odt { try Self.checkWritableArchive(data, url: url) }
            try data.write(to: url, options: .atomic)
        }
        // Retain header/footer settings in formats without native support.
        HeaderFooterStore.save(headerFooter, to: url)
    }

    /// Do not replace an original with an archive that Ktav would refuse to reopen.
    private static func checkWritableArchive(_ data: Data, url: URL) throws {
        guard let archive = ZipReader(data: data), archive.validateAllEntries() else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                          userInfo: [NSURLErrorKey: url, NSLocalizedDescriptionKey: L("The document could not be safely saved within the supported archive limits.")])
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

    /// An off-screen, fully paginated copy of the document for printing / PDF export.
    func makePrintEngine() throws -> PagedTextEngine {
        let copy = NSTextStorage(attributedString: DocumentNotes.flattened(textStorage))
        let engine = PagedTextEngine(textStorage: copy, geometry: geometry, headerFooter: headerFooter,
                                     bodyFontFamily: bodyFontFamily, bodyFontSize: bodyFontSize, interactive: false)
        // The non-interactive engine paginates during initialization.
        guard engine.paginationComplete else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSLocalizedDescriptionKey: L("Some content does not fit on the page. Check line spacing, image sizes and page margins before printing or exporting.")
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
        let info = makePrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] = url
        let engine: PagedTextEngine
        do { engine = try makePrintEngine() }
        catch { presentError(error); return }
        let op = NSPrintOperation(view: engine.canvas, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = true
        op.jobTitle = displayName
        op.run()
        withExtendedLifetime(engine) {}
    }
}

/// "Are you sure you want to modify the document in place?" — offered before Ktav overwrites a
/// potentially lossy existing file. Duplicate moves the edit into an untitled copy (NSDocument then
/// undoes it in the original); Cancel undoes it; Overwrite allows saving in place from now on.
struct KtavLossyEditError: LocalizedError, RecoverableError {
    weak var document: KtavDocument?
    let details: String

    var errorDescription: String? { L("Are you sure you want to modify the document in place?") }
    var recoverySuggestion: String? { details + " " + L("You can duplicate it and edit the copy instead.") }
    var recoveryOptions: [String] { [L("Duplicate"), L("Cancel"), L("Overwrite")] }

    func attemptRecovery(optionIndex: Int) -> Bool {
        guard let document else { return false }
        switch optionIndex {
        case 0:
            document.duplicateForLossyEdit()
            return false
        case 2:
            document.allowsLossyOverwrite = true
            return true
        default:
            return false
        }
    }
}
