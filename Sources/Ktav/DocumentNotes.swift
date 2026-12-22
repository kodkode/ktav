import AppKit
import KtavCore

extension NSAttributedString.Key {
    static let ktavNote = NSAttributedString.Key("KtavNoteBody")
}

enum DocumentNotes {
    struct Entry {
        let range: NSRange
        let note: DocNote
        let number: Int
    }

    static func entries(in text: NSAttributedString) -> [Entry] {
        var results: [Entry] = []
        var numbers: [DocNote.Kind: Int] = [:]
        let ns = text.string as NSString
        text.enumerateAttribute(.ktavNote, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let body = value as? String else { return }
            for index in range.location..<NSMaxRange(range) {
                let c = ns.character(at: index)
                guard c == 0x2020 || c == 0x2021 else { continue }
                let kind: DocNote.Kind = c == 0x2020 ? .footnote : .endnote
                numbers[kind, default: 0] += 1
                results.append(Entry(range: NSRange(location: index, length: 1), note: DocNote(kind: kind, text: body),
                                     number: numbers[kind] ?? 1))
            }
        }
        return results
    }

    static func marker(_ note: DocNote, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        var attrs = attributes
        attrs.removeValue(forKey: .link)
        attrs.removeValue(forKey: .attachment)
        attrs[.ktavNote] = note.text
        attrs[.toolTip] = note.text
        attrs[.superscript] = 1
        return NSAttributedString(string: note.kind == .footnote ? "†" : "‡", attributes: attrs)
    }
}

extension DocumentNotes {
    static func flattened(_ text: NSAttributedString) -> NSAttributedString {
        let entries = entries(in: text)
        let output = NSMutableAttributedString(attributedString: text)
        guard !entries.isEmpty else { return output }
        for entry in entries.reversed() {
            let symbol = entry.note.kind == .footnote ? "†" : "‡"
            output.replaceCharacters(in: entry.range, with: "\(symbol)\(entry.number)")
        }
        let all = NSRange(location: 0, length: output.length)
        output.removeAttribute(.ktavNote, range: all)
        output.removeAttribute(.toolTip, range: all)
        for kind in DocNote.Kind.allCases {
            let group = entries.filter { $0.note.kind == kind }
            guard !group.isEmpty else { continue }
            let title = kind == .footnote ? L("Footnotes") : L("Endnotes")
            var attrs = TextDefaults.typingAttributes()
            attrs[.font] = NSFont.boldSystemFont(ofSize: 14)
            output.append(NSAttributedString(string: "\n\n" + title + "\n", attributes: attrs))
            attrs[.font] = TextDefaults.bodyFont()
            for entry in group {
                output.append(NSAttributedString(string: "\(entry.number). \(entry.note.text)\n", attributes: attrs))
            }
        }
        return output
    }
}

extension EditorTextView {
    func setNote(_ note: DocNote?, range: NSRange) {
        guard isEditable, let storage = textStorage, NSMaxRange(range) <= storage.length else { return }
        if range.length > 0 {
            guard range.length == 1, storage.attribute(.ktavNote, at: range.location, effectiveRange: nil) != nil else { return }
        }
        var attrs = range.location < storage.length ? storage.attributes(at: range.location, effectiveRange: nil) : typingAttributes
        let replacement = note.map { DocumentNotes.marker($0, attributes: attrs) } ?? NSAttributedString(string: "")
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: replacement.string) else { return }
        storage.replaceCharacters(in: range, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + replacement.length, length: 0))
        for key in [NSAttributedString.Key.ktavNote, .superscript, .toolTip, .attachment, .link] { attrs.removeValue(forKey: key) }
        typingAttributes = attrs
        undoManager?.setActionName(L("Edit Note"))
        breakUndoCoalescing()
    }

    func showNote(_ kind: DocNote.Kind, existing: DocumentNotes.Entry? = nil) {
        guard let window else { return }
        let range = existing?.range ?? NSRange(location: NSMaxRange(selectedRange()), length: 0)
        let alert = NSAlert()
        alert.messageText = kind == .footnote ? L("Footnote") : L("Endnote")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 84))
        field.usesSingleLineMode = false
        field.lineBreakMode = .byWordWrapping
        field.stringValue = existing?.note.text ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: existing == nil ? L("Insert") : L("OK"))
        alert.addButton(withTitle: L("Cancel"))
        if existing != nil { alert.addButton(withTitle: L("Delete")) }
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if response == .alertFirstButtonReturn, !text.isEmpty {
                self?.setNote(DocNote(kind: kind, text: text), range: range)
            } else if response == .alertThirdButtonReturn, existing != nil {
                self?.setNote(nil, range: range)
            }
        }
    }
}
