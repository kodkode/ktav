import AppKit
import KtavCore

enum DocumentSearch {
    static func matches(_ query: String, in text: NSAttributedString, matchCase: Bool, whole: Bool) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let ns = text.string as NSString
        let options: NSString.CompareOptions = matchCase ? [] : [.caseInsensitive]
        var ranges: [NSRange] = []
        var start = 0
        func word(at i: Int) -> Bool {
            guard i >= 0, i < ns.length else { return false }
            let cluster = ns.substring(with: ns.rangeOfComposedCharacterSequence(at: i))
            return cluster.contains { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "׳" || $0 == "״" || $0 == "־" }
        }
        while start < ns.length {
            let r = ns.range(of: query, options: options, range: NSRange(location: start, length: ns.length - start))
            guard r.location != NSNotFound, r.length > 0 else { break }
            start = NSMaxRange(r)
            if whole && (word(at: r.location - 1) || word(at: start)) { continue }
            guard ns.rangeOfComposedCharacterSequences(for: r) == r else { continue }
            ranges.append(r)
        }
        return ranges
    }

    @discardableResult
    static func replace(_ ranges: [NSRange], with replacement: String, in editor: EditorTextView) -> Bool {
        guard let storage = editor.textStorage, editor.isEditable, !ranges.isEmpty else { return false }
        var end = 0
        for r in ranges {
            guard r.location >= end, r.length > 0, NSMaxRange(r) <= storage.length else { return false }
            end = NSMaxRange(r)
            let value = storage.mutableString.substring(with: r)
            guard value.rangeOfCharacter(from: .newlines) == nil, !value.contains("\u{FFFC}"),
                  !value.contains("\u{C}") else { return false }
            var protected = false
            storage.enumerateAttribute(.ktavNote, in: r) { note, _, stop in
                if note != nil { protected = true; stop.pointee = true }
            }
            if protected { return false }
        }
        editor.breakUndoCoalescing()
        guard editor.shouldChangeText(inRanges: ranges.map { NSValue(range: $0) },
                                      replacementStrings: Array(repeating: replacement, count: ranges.count)) else { return false }
        storage.beginEditing()
        for r in ranges.reversed() {
            let attrs = storage.attributes(at: r.location, effectiveRange: nil)
            storage.replaceCharacters(in: r, with: NSAttributedString(string: replacement, attributes: attrs))
        }
        storage.endEditing()
        editor.didChangeText()
        editor.setSelectedRange(NSRange(location: ranges[0].location, length: replacement.utf16.count))
        editor.undoManager?.setActionName(L("Replace"))
        editor.breakUndoCoalescing()
        return true
    }
}

final class NavigationSidebar: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    enum Section: Int { case headings, search, notes }
    private struct Row {
        let title: String
        let range: NSRange
        var level = 1
        var note: DocumentNotes.Entry?
    }
    weak var controller: DocumentWindowController?
    private var rows: [Row] = []
    private var pending: DispatchWorkItem?
    private let tabs = NSSegmentedControl(labels: [L("Headings"), L("Find"), L("Notes")], trackingMode: .selectOne, target: nil, action: nil)
    private let query = NSSearchField()
    private let replacement = NSTextField()
    private let matchCase = NSButton(checkboxWithTitle: L("Match Case"), target: nil, action: nil)
    private let whole = NSButton(checkboxWithTitle: L("Whole Words"), target: nil, action: nil)
    private let results = NSTableView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let searchControls = NSStackView()
    private let editNote = NSButton(title: L("Edit Note"), target: nil, action: nil)
    private let replaceOne = NSButton(title: L("Replace"), target: nil, action: nil)
    private let replaceAll = NSButton(title: L("Replace All"), target: nil, action: nil)
    var section: Section { Section(rawValue: tabs.selectedSegment) ?? .headings }

    init(controller: DocumentWindowController) {
        self.controller = controller
        super.init(frame: .zero)
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(changed)
        query.delegate = self
        query.target = self
        query.action = #selector(nextResult)
        query.sendsSearchStringImmediately = false
        query.sendsWholeSearchString = true
        query.placeholderString = L("Find")
        replacement.placeholderString = L("Replace")
        replacement.setAccessibilityLabel(L("Replace"))
        for button in [matchCase, whole] { button.target = self; button.action = #selector(changed) }
        for button in [replaceOne, replaceAll] { button.target = self; button.action = #selector(replaceMatches(_:)) }
        editNote.target = self
        editNote.action = #selector(editSelectedNote)
        searchControls.orientation = .vertical
        searchControls.alignment = .leading
        searchControls.spacing = 6
        for view in [query, replacement, matchCase, whole, NSStackView(views: [replaceOne, replaceAll])] as [NSView] {
            searchControls.addArrangedSubview(view)
        }
        let column = NSTableColumn(identifier: .init("entry"))
        column.resizingMask = .autoresizingMask
        results.addTableColumn(column)
        results.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        results.headerView = nil
        results.dataSource = self
        results.delegate = self
        results.rowHeight = 28
        results.target = self
        results.action = #selector(jump)
        results.doubleAction = #selector(activate)
        results.style = .sourceList
        let scroll = NSScrollView()
        scroll.documentView = results
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: L("Close"))!, target: controller,
                             action: #selector(DocumentWindowController.toggleNavigation(_:)))
        close.isBordered = false
        let top = NSStackView(views: [tabs, close])
        let stack = NSStackView(views: [top, searchControls, status, scroll, editNote])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.alignment = .leading
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            widthAnchor.constraint(equalToConstant: 270),
            top.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            searchControls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            query.widthAnchor.constraint(equalTo: searchControls.widthAnchor),
            replacement.widthAnchor.constraint(equalTo: searchControls.widthAnchor)
        ])
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func open(_ section: Section) {
        isHidden = false
        tabs.selectedSegment = section.rawValue
        reload()
        if section == .search { window?.makeFirstResponder(query) }
    }

    func scheduleReload() {
        guard !isHidden else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    func controlTextDidChange(_ obj: Notification) { scheduleReload() }
    @objc private func changed() { open(section) }

    @objc private func nextResult() {
        if pending != nil || query.stringValue.isEmpty { reload() }
        guard !rows.isEmpty else { return }
        let next = (results.selectedRow + 1) % rows.count
        results.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        results.scrollRowToVisible(next)
        jump()
    }

    func reload() {
        pending?.cancel()
        pending = nil
        guard let text = controller?.engine.textStorage, !isHidden else { return }
        searchControls.isHidden = section != .search
        editNote.isHidden = section != .notes
        switch section {
        case .headings:
            rows = DocumentHeading.scan(text).map { Row(title: $0.title, range: $0.range, level: $0.level) }
            status.stringValue = rows.isEmpty ? L("Apply heading styles to build an outline.") : ""
        case .search:
            let ns = text.mutableString
            rows = DocumentSearch.matches(query.stringValue, in: text, matchCase: matchCase.state == .on, whole: whole.state == .on).map { r in
                let start = max(0, r.location - 20)
                let part = ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(ns.length - start, 75)))
                return Row(title: ns.substring(with: part).replacingOccurrences(of: "\n", with: " "), range: r)
            }
            status.stringValue = query.stringValue.isEmpty ? "" : String(format: L("Matches: %d"), rows.count)
        case .notes:
            rows = DocumentNotes.entries(in: text).map { entry in
                let symbol = entry.note.kind == .footnote ? "†" : "‡"
                return Row(title: "\(symbol)\(entry.number)  \(entry.note.text)", range: entry.range, note: entry)
            }
            status.stringValue = rows.isEmpty ? L("Add a footnote or endnote from Insert.") : ""
        }
        results.deselectAll(nil)
        results.reloadData()
        replaceAll.isEnabled = !rows.isEmpty
        updateButtons()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = rows[row]
        let label = NSTextField(labelWithString: String(repeating: "    ", count: entry.level - 1) + entry.title)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = entry.title
        label.font = .systemFont(ofSize: 13, weight: section == .headings && entry.level == 1 ? .semibold : .regular)
        return label
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
        if results.selectedRow >= 0 { jump() }
    }
    private func updateButtons() {
        editNote.isEnabled = results.selectedRow >= 0
        replaceOne.isEnabled = results.selectedRow >= 0
    }
    @objc private func jump() {
        guard pending == nil, rows.indices.contains(results.selectedRow), let editor = controller?.engine.activeTextView else { return }
        let range = rows[results.selectedRow].range
        guard NSMaxRange(range) <= (editor.textStorage?.length ?? 0) else { return }
        editor.setSelectedRange(range)
        editor.scrollRangeToVisible(range)
    }
    @objc private func activate() {
        if section == .notes { editSelectedNote() } else { jump(); controller?.focusEditor() }
    }
    @objc private func editSelectedNote() {
        guard pending == nil, rows.indices.contains(results.selectedRow), let entry = rows[results.selectedRow].note else { return }
        controller?.engine.activeTextView?.showNote(entry.note.kind, existing: entry)
    }
    @objc private func replaceMatches(_ sender: NSButton) {
        guard let controller, let editor = controller.engine.activeTextView, section == .search else { return }
        if pending != nil {
            reload()
            if sender === replaceOne { return }
        }
        // Revalidate the results against live storage, including changes from another window.
        let live = DocumentSearch.matches(query.stringValue, in: controller.engine.textStorage,
                                          matchCase: matchCase.state == .on, whole: whole.state == .on)
        guard live == rows.map(\.range) else { reload(); return }
        let ranges = sender === replaceAll ? live : (live.indices.contains(results.selectedRow) ? [live[results.selectedRow]] : [])
        guard !ranges.isEmpty else { return }
        controller.focusEditor()
        if !DocumentSearch.replace(ranges, with: replacement.stringValue, in: editor) { NSSound.beep() }
        reload()
    }
}
