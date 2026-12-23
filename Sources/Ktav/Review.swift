import AppKit
import UniformTypeIdentifiers

/// Comments and text checkpoints of an editing session. They live outside the document (never in a
/// saved .docx) and are lost when it closes unless saved to a separate file.
struct ReviewBook: Codable {
    struct Comment: Codable {
        let quote: String
        let body: String
        var resolved = false
    }
    struct Revision: Codable {
        let date: Date
        let text: String
    }
    var comments: [Comment] = []
    var revisions: [Revision] = []

    mutating func checkpoint(_ text: String) {
        guard revisions.last?.text != text else { return }
        revisions.append(Revision(date: Date(), text: text))
    }

    // Bound the quadratic part of CollectionDifference for unrelated manuscripts.
    static func compare(_ old: String, _ new: String) -> String {
        guard old != new else { return L("No text changes") }
        func paragraphs(_ text: String) -> [String] {
            text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        }
        let a = paragraphs(old)
        let b = paragraphs(new)
        guard a != b else { return L("No text changes") }
        var start = 0, end = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        while end < min(a.count, b.count) - start, a[a.count-1-end] == b[b.count-1-end] { end += 1 }
        let left = Array(a[start..<(a.count-end)])
        let right = Array(b[start..<(b.count-end)])
        var lines: [String] = []
        func emit(_ sign: String, _ index: Int, _ value: String) {
            lines.append("\(sign) \(start + index + 1)  \(value)")
        }
        if left.count + right.count > 1500 || old.utf8.count + new.utf8.count > 2_000_000 {
            for (i, line) in left.enumerated() { emit("−", i, line) }
            for (i, line) in right.enumerated() { emit("+", i, line) }
        } else {
            let changes = right.difference(from: left)
            for change in changes.removals {
                if case let .remove(i, line, _) = change { emit("−", i, line) }
            }
            for change in changes.insertions {
                if case let .insert(i, line, _) = change { emit("+", i, line) }
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Review commands (Review menu and ribbon tab)

extension DocumentWindowController {
    /// Whether a review command applies now; nil for other commands.
    func validateReviewItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(startTracking(_:)):
            item.state = ktavDocument?.reviewBase == nil ? .off : .on
            return item.state == .off
        case #selector(reviewChanges(_:)): return ktavDocument?.reviewBase != nil
        case #selector(addComment(_:)): return !engine.isEditingHeaderFooter && (bodyTextView?.selectedRange().length ?? 0) > 0
        case #selector(showComments(_:)): return ktavDocument?.review.comments.isEmpty == false
        case #selector(reviewHistory(_:)): return ktavDocument?.review.revisions.isEmpty == false
        case #selector(saveReview(_:)):
            return ktavDocument.map { !$0.review.comments.isEmpty || !$0.review.revisions.isEmpty } ?? false
        default: return nil
        }
    }

    @objc func startTracking(_ sender: Any?) {
        guard let doc = ktavDocument, doc.reviewBase == nil else { return }
        doc.reviewBase = NSAttributedString(attributedString: doc.textStorage)
        doc.review.checkpoint(doc.textStorage.string)
    }

    @discardableResult
    func finishTracking(reject: Bool) -> Bool {
        guard let doc = ktavDocument, let original = doc.reviewBase else { return false }
        if reject {
            leaveHeaderFooterEditingForBodyCommand()
            guard let editor = bodyTextView, editor.isEditable else { return false }
            let range = NSRange(location: 0, length: doc.textStorage.length)
            editor.breakUndoCoalescing()
            guard editor.shouldChangeText(in: range, replacementString: original.string) else { return false }
            doc.textStorage.setAttributedString(original)
            editor.didChangeText()
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.undoManager?.setActionName(L("Reject All Changes"))
            editor.breakUndoCoalescing()
        }
        doc.review.checkpoint(doc.textStorage.string)
        doc.reviewBase = nil
        return true
    }

    @objc func reviewChanges(_ sender: Any?) {
        guard let doc = ktavDocument, let original = doc.reviewBase else { return }
        let alert = report(L("Tracked Changes"), ReviewBook.compare(original.string, doc.textStorage.string))
        alert.informativeText = L("The preview compares text. Reject restores the entire original body, including formatting and images.")
        alert.addButton(withTitle: L("Continue Editing"))
        alert.addButton(withTitle: L("Accept All Changes"))
        alert.addButton(withTitle: L("Reject All Changes"))
        let choice = alert.runModal()
        if choice == .alertSecondButtonReturn || choice == .alertThirdButtonReturn {
            finishTracking(reject: choice == .alertThirdButtonReturn)
        }
    }

    private func report(_ title: String, _ body: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 520, height: 300)
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.font = .systemFont(ofSize: 14)
            view.textContainerInset = NSSize(width: 10, height: 10)
            view.string = body
        }
        alert.accessoryView = scroll
        return alert
    }

    @objc func addComment(_ sender: Any?) {
        guard let doc = ktavDocument, !engine.isEditingHeaderFooter,
              let selection = bodyTextView?.selectedRange(), selection.length > 0 else { return }
        let quote = doc.textStorage.attributedSubstring(from: selection).string
        let alert = NSAlert()
        alert.messageText = L("Add Comment")
        alert.informativeText = String(quote.prefix(240))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 400, height: 26))
        field.setAccessibilityLabel(alert.messageText)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: L("Add Comment"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let body = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { doc.review.comments.append(.init(quote: quote, body: body)) }
    }

    @objc func showComments(_ sender: Any?) {
        guard let doc = ktavDocument else { return }
        var index = 0
        while doc.review.comments.indices.contains(index) {
            let entry = doc.review.comments[index]
            let alert = report("\(L("Comments"))  \(index + 1) / \(doc.review.comments.count)", "“\(entry.quote)”\n\n\(entry.body)")
            alert.addButton(withTitle: L("Close"))
            alert.addButton(withTitle: entry.resolved ? L("Reopen Comment") : L("Resolve Comment"))
            if doc.review.comments.count > 1 { alert.addButton(withTitle: L("Next Comment")) }
            let matches = entry.quote.isEmpty ? [] : DocumentSearch.matches(entry.quote, in: doc.textStorage, matchCase: true, whole: false)
            let jump = matches.count == 1 ? alert.addButton(withTitle: L("Show Quoted Text")) : nil
            let choice = alert.runModal()
            if let jump, let button = alert.buttons.firstIndex(of: jump), let range = matches.first,
               choice.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + button {
                revealInBody(range)
                focusEditor()
                return
            }
            switch choice {
            case .alertSecondButtonReturn: doc.review.comments[index].resolved.toggle()
            case .alertThirdButtonReturn: index = (index + 1) % doc.review.comments.count
            default: return
            }
        }
    }

    @objc func checkpoint(_ sender: Any?) {
        guard let doc = ktavDocument else { return }
        doc.review.checkpoint(doc.textStorage.string)
    }

    @objc func reviewHistory(_ sender: Any?) {
        guard let doc = ktavDocument, !doc.review.revisions.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = L("Compare Checkpoint")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 350, height: 28))
        for (i, revision) in doc.review.revisions.enumerated().reversed() {
            popup.addItem(withTitle: "#\(i+1)  " + revision.date.formatted(date: .abbreviated, time: .standard))
            popup.lastItem?.tag = i
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: L("Compare"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, let index = popup.selectedItem?.tag else { return }
        let old = doc.review.revisions[index].text
        let preview = report(L("Compare Checkpoint"), ReviewBook.compare(old, doc.textStorage.string))
        preview.addButton(withTitle: L("Close"))
        preview.addButton(withTitle: L("View Original Text"))
        if preview.runModal() == .alertSecondButtonReturn { report(L("Original Text"), old).runModal() }
    }

    @objc func compareDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["docx", "rtf", "rtfd", "odt", "txt"].compactMap { UTType(filenameExtension: $0) }
        guard let doc = ktavDocument, panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let other = KtavDocument()
            try other.read(from: url, ofType: UTType(filenameExtension: url.pathExtension)?.identifier ?? "")
            report(url.lastPathComponent, ReviewBook.compare(other.textStorage.string, doc.textStorage.string)).runModal()
        } catch { NSApp.presentError(error) }
    }

    @objc func saveReview(_ sender: Any?) {
        guard let doc = ktavDocument else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = doc.displayName + ".review.json"
        panel.message = L("Includes private comments and previous text. Keep this file separate from shared documents.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try JSONEncoder().encode(doc.review).write(to: url, options: .atomic) }
        catch { NSApp.presentError(error) }
    }

    @objc func loadReview(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard let doc = ktavDocument, panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let book = try JSONDecoder().decode(ReviewBook.self, from: Data(contentsOf: url))
            doc.review.comments += book.comments
            doc.review.revisions += book.revisions
        } catch { NSApp.presentError(error) }
    }
}
