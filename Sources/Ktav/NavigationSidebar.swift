import AppKit
import KtavCore

/// The pane beside the pages: the document's headings, search and replace, and its footnotes and
/// endnotes. Everything it shows belongs to the body text, so opening an entry leaves
/// header/footer editing first (`DocumentWindowController.revealInBody`).
final class NavigationSidebar: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    enum Section: Int { case headings, search, notes }

    private struct Row {
        let title: String
        let range: NSRange
        var level = 1
        var note: DocumentNotes.Entry?
    }

    static let width: CGFloat = 270

    weak var controller: DocumentWindowController?
    private var rows: [Row] = []
    private var pending: DispatchWorkItem?
    private let tabs = NSSegmentedControl(labels: [L("Headings"), L("Find"), L("Notes")], trackingMode: .selectOne,
                                          target: nil, action: nil)
    let query = NSSearchField()
    let replacement = NSTextField()
    private let matchCase = NSButton(checkboxWithTitle: L("Match Case"), target: nil, action: nil)
    private let whole = NSButton(checkboxWithTitle: L("Whole Words"), target: nil, action: nil)
    private let results = NSTableView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let searchControls = NSStackView()
    private let editNote = NSButton(title: L("Edit Note"), target: nil, action: nil)
    private let replaceOne = NSButton(title: L("Replace"), target: nil, action: nil)
    let replaceAll = NSButton(title: L("Replace All"), target: nil, action: nil)

    var section: Section { Section(rawValue: tabs.selectedSegment) ?? .headings }
    var titles: [String] { rows.map(\.title) }

    init(controller: DocumentWindowController) {
        self.controller = controller
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Navigation Sidebar"))
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(sectionChanged)
        query.delegate = self
        query.target = self
        query.action = #selector(nextResult)
        query.sendsSearchStringImmediately = false
        query.sendsWholeSearchString = true
        query.placeholderString = L("Find")
        query.setAccessibilityLabel(L("Find"))
        replacement.placeholderString = L("Replace")
        replacement.setAccessibilityLabel(L("Replace"))
        for button in [matchCase, whole] { button.target = self; button.action = #selector(optionsChanged) }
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
        results.backgroundColor = .clear
        let scroll = NSScrollView()
        scroll.documentView = results
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)

        let close = NSButton(title: "", target: controller, action: #selector(DocumentWindowController.toggleNavigation(_:)))
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("Close"))
        close.setAccessibilityLabel(L("Close"))
        close.toolTip = L("Close")
        close.isBordered = false
        let top = NSStackView(views: [tabs, NSView(), close])
        let stack = NSStackView(views: [top, searchControls, status, scroll, editNote])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.alignment = .leading
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let edge = NSBox()
        edge.boxType = .separator
        edge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(edge)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            widthAnchor.constraint(equalToConstant: Self.width),
            edge.topAnchor.constraint(equalTo: topAnchor),
            edge.bottomAnchor.constraint(equalTo: bottomAnchor),
            edge.trailingAnchor.constraint(equalTo: trailingAnchor),
            edge.widthAnchor.constraint(equalToConstant: 1),
            top.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            searchControls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            query.widthAnchor.constraint(equalTo: searchControls.widthAnchor),
            replacement.widthAnchor.constraint(equalTo: searchControls.widthAnchor),
        ])
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Showing

    func open(_ section: Section) {
        isHidden = false
        tabs.selectedSegment = section.rawValue
        reload()
        if section == .search { window?.makeFirstResponder(query) }
        controller?.refreshFormatting()   // the ribbon's checkbox
    }

    /// The text changed: refresh once typing pauses, only while the pane is open.
    func scheduleReload() {
        guard !isHidden else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    func cancelReload() {
        pending?.cancel()
        pending = nil
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSControl === query { scheduleReload() }
    }

    @objc private func sectionChanged() { open(section) }
    @objc private func optionsChanged() { reload() }

    func reload() {
        cancelReload()
        guard let controller, !isHidden else { return }
        let text = controller.engine.textStorage
        searchControls.isHidden = section != .search
        editNote.isHidden = section != .notes
        switch section {
        case .headings:
            rows = DocumentHeading.scan(text, styles: controller.ktavDocument?.styles ?? []).map {
                Row(title: $0.title, range: $0.range, level: $0.level)
            }
            status.stringValue = rows.isEmpty ? L("Apply heading styles to build an outline.") : ""
        case .search:
            let ns = text.mutableString
            rows = liveMatches().map { r in
                let start = max(0, r.location - 20)
                let part = ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(ns.length - start, 75)))
                let title = ns.substring(with: part).components(separatedBy: .newlines).joined(separator: " ")
                return Row(title: title, range: r)
            }
            status.stringValue = query.stringValue.isEmpty ? "" : String(format: L("Matches: %d"), rows.count)
        case .notes:
            rows = DocumentNotes.entries(in: text).map { entry in
                let line = entry.text.components(separatedBy: .newlines).joined(separator: " ")
                return Row(title: "\(entry.label)  \(line)", range: entry.range, note: entry)
            }
            status.stringValue = rows.isEmpty ? L("Add a footnote or endnote from Insert.") : ""
        }
        status.isHidden = status.stringValue.isEmpty
        results.deselectAll(nil)
        results.reloadData()
        replaceAll.isEnabled = !rows.isEmpty
        updateButtons()
    }

    private func liveMatches() -> [NSRange] {
        guard let text = controller?.engine.textStorage else { return [] }
        return DocumentSearch.matches(query.stringValue, in: text, matchCase: matchCase.state == .on, whole: whole.state == .on, skippingNotes: true)
    }

    // MARK: - List

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = rows[row]
        let label = NSTextField(labelWithString: String(repeating: "    ", count: entry.level - 1) + entry.title)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = entry.note.map { ($0.kind == .footnote ? L("Footnote") : L("Endnote")) + "\n" + $0.text } ?? entry.title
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

    // MARK: - Actions

    @objc private func nextResult() {
        if pending != nil || query.stringValue.isEmpty { reload() }
        guard !rows.isEmpty else { return }
        let next = (results.selectedRow + 1) % rows.count
        results.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        results.scrollRowToVisible(next)
    }

    /// Shows the selected entry in the document. Ranges are only used while they are current
    /// (`pending` means the text has changed since they were computed).
    @objc private func jump() {
        guard pending == nil, rows.indices.contains(results.selectedRow) else { return }
        controller?.revealInBody(rows[results.selectedRow].range)
    }

    @objc private func activate() {
        if section == .notes {
            editSelectedNote()
        } else {
            jump()
            controller?.focusEditor()
        }
    }

    @objc private func editSelectedNote() {
        guard pending == nil, rows.indices.contains(results.selectedRow), let entry = rows[results.selectedRow].note else { return }
        controller?.revealInBody(entry.range)
        controller?.bodyTextView?.showNote(entry.kind, existing: entry)
    }

    @objc private func replaceMatches(_ sender: NSButton) {
        guard let controller, section == .search else { return }
        if pending != nil {
            reload()
            if sender === replaceOne { return }
        }
        // The text may have changed in another window: only replace what the list shows.
        let live = liveMatches()
        guard live == rows.map(\.range) else { reload(); return }
        let selected = results.selectedRow
        let ranges = sender === replaceAll ? live : (live.indices.contains(selected) ? [live[selected]] : [])
        guard let first = ranges.first else { return }
        controller.revealInBody(first)
        guard let editor = controller.bodyTextView else { return }
        if !DocumentSearch.replace(ranges, with: replacement.stringValue, in: editor) { NSSound.beep() }
        reload()
    }
}
