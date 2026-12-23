import AppKit
import KtavCore

/// The documents of File ▸ Template Gallery and New from Template, in the interface language.
enum DocumentTemplate: Int, CaseIterable {
    case report, meeting, letter

    var title: String {
        switch self {
        case .report: return L("Project Report")
        case .meeting: return L("Meeting Notes")
        case .letter: return L("Formal Letter")
        }
    }

    /// The paragraphs: (style id, text). Every template ends with an empty Normal paragraph.
    private func content(date: String) -> [(style: String, text: String)] {
        func sections(_ titles: [String]) -> [(String, String)] {
            titles.flatMap { [("Heading1", $0), ("Normal", "")] }
        }
        switch self {
        case .report:
            return [("Title", title), ("Subtitle", date)]
                + sections([L("Summary"), L("Findings"), L("Recommendations")]) + [("Normal", "")]
        case .meeting:
            return [("Title", title), ("Subtitle", date), ("Normal", L("Participants:"))]
                + sections([L("Agenda"), L("Decisions"), L("Action Items")]) + [("Normal", "")]
        case .letter:
            return [("Normal", date), ("Normal", L("To:")), ("Subtitle", L("Subject:")), ("Normal", L("Dear …,")),
                    ("Normal", ""), ("Normal", L("Sincerely,")), ("Normal", ""), ("Normal", "")]
        }
    }

    /// The template as editor text, through the same conversion as an opened .docx: Word's styles
    /// (true headings) and, for Hebrew, right-to-left paragraphs.
    /// - Parameter styles: the document's styles; nil = the built-in ones in the default font.
    func makeText(rightToLeft: Bool = isHebrewUI, styles: [DocStyle]? = nil, date: Date = Date()) -> NSAttributedString {
        let styles = styles ?? Self.styles(bodyFont: KtavSettings.shared.defaultFontFamily,
                                           bodySize: KtavSettings.shared.defaultFontSize, rightToLeft: rightToLeft)
        var model = DocModel()
        model.styles = styles
        model.rtlSection = rightToLeft
        let locale = rightToLeft ? "he_IL" : Locale.current.identifier
        model.blocks = content(date: DateText.gregorian(date, localeIdentifier: locale)).map { id, text in
            let style = styles.style(id: id) ?? styles.normal
            var run = style?.run ?? DocRun("")
            if rightToLeft { run = EditorTextView.complexRun(run) ?? run }
            run.content = .text(text)
            var p = style?.paragraph ?? DocParagraph()
            p.styleId = style?.id
            p.isRTL = rightToLeft
            p.runs = text.isEmpty ? [] : [run]
            if text.isEmpty { p.markRun = run }
            return .paragraph(p)
        }
        return DocxImport.attributedString(blocks: model.blocks, model: model,
                                           contentWidth: KtavSettings.shared.defaultGeometry.contentWidth)
    }

    private static func styles(bodyFont: String, bodySize: Double, rightToLeft: Bool) -> [DocStyle] {
        WordStyles.builtIn(bodyFont: bodyFont, bodySize: bodySize, rtl: rightToLeft)
    }

    /// Fills a new document.
    func fill(_ document: KtavDocument, rightToLeft: Bool = isHebrewUI) {
        document.styles = Self.styles(bodyFont: document.bodyFontFamily, bodySize: document.bodyFontSize, rightToLeft: rightToLeft)
        document.textStorage.setAttributedString(makeText(rightToLeft: rightToLeft, styles: document.styles))
    }
}

extension AppDelegate {

    /// File ▸ Template Gallery… (also with no document open).
    @objc func showTemplateGallery(_ sender: Any?) {
        TemplateGallery.shared.present { [weak self] in self?.createDocument(from: $0) }
    }

    /// File ▸ New from Template: the sender's tag is the template.
    @objc func newFromTemplate(_ sender: Any?) {
        guard let template = DocumentTemplate(rawValue: EditorTextView.tag(of: sender)) else { return }
        createDocument(from: template)
    }

    @discardableResult
    func createDocument(from template: DocumentTemplate) -> KtavDocument? {
        do {
            let document = try KtavDocument(type: KtavFileFormat.docxUTI)
            template.fill(document)
            NSDocumentController.shared.addDocument(document)
            document.makeWindowControllers()
            document.showWindows()
            document.updateChangeCount(.changeDone)   // there is text to save
            return document
        } catch {
            NSApp.presentError(error)
            return nil
        }
    }
}
