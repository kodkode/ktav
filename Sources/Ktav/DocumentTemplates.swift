import AppKit
import KtavCore

enum DocumentTemplate: Int, CaseIterable {
    case report, meeting, letter

    var title: String {
        switch self {
        case .report: return L("Project Report")
        case .meeting: return L("Meeting Notes")
        case .letter: return L("Formal Letter")
        }
    }

    func makeText() -> NSAttributedString {
        let result = NSMutableAttributedString()
        func append(_ value: String, _ id: String = "Normal") {
            let style = StyleCatalog.style(id: id) ?? StyleCatalog.normal
            let ps = NSMutableParagraphStyle()
            ps.headerLevel = style.headingLevel
            ps.baseWritingDirection = isHebrewUI ? .rightToLeft : .leftToRight
            if isHebrewUI { ps.alignment = .right }
            ps.paragraphSpacingBefore = style.spaceBefore
            ps.paragraphSpacing = style.spaceAfter
            ps.lineHeightMultiple = style.lineHeightMultiple
            result.append(NSAttributedString(string: value + "\n", attributes: [
                .font: TextDefaults.font(for: style), .ktavStyle: style.id, .paragraphStyle: ps,
                .foregroundColor: style.colorHex.flatMap { NSColor(hex: $0) } ?? NSColor.black
            ]))
        }
        let date = DateText.gregorian(Date(), localeIdentifier: isHebrewUI ? "he_IL" : Locale.current.identifier)
        switch self {
        case .report:
            append(title, "Title")
            append(date, "Subtitle")
            for section in [L("Summary"), L("Findings"), L("Recommendations")] {
                append(section, "Heading1")
                append("")
            }
        case .meeting:
            append(title, "Title")
            append(date, "Subtitle")
            append(L("Participants:"))
            for section in [L("Agenda"), L("Decisions"), L("Action Items")] {
                append(section, "Heading1")
                append("")
            }
        case .letter:
            append(date)
            append(L("To:"))
            append(L("Subject:"), "Subtitle")
            append(L("Dear …,"))
            append("")
            append(L("Sincerely,"))
            append("")
        }
        return result
    }
}

extension AppDelegate {
    @objc func showTemplateGallery(_ sender: Any?) {
        TemplateGallery.shared.present { [weak self] in self?.createDocument(from: $0) }
    }

    @objc func newFromTemplate(_ sender: NSMenuItem) {
        guard let template = DocumentTemplate(rawValue: sender.tag) else { return }
        createDocument(from: template)
    }

    private func createDocument(from template: DocumentTemplate) {
        do {
            let controller = NSDocumentController.shared
            guard let doc = try controller.makeUntitledDocument(ofType: KtavFileFormat.docxUTI) as? KtavDocument else { return }
            doc.textStorage.setAttributedString(template.makeText())
            controller.addDocument(doc)
            doc.makeWindowControllers()
            doc.showWindows()
            doc.updateChangeCount(.changeDone)
        } catch { NSApp.presentError(error) }
    }
}
