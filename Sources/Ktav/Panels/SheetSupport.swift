import AppKit

/// Base class for small modal sheets built in code. Keeps itself alive while the sheet is open.
class SheetController: NSObject {
    private(set) var panel: NSPanel!
    private var keepAlive: SheetController?

    /// Builds the sheet: `content` above an OK/Cancel button row.
    func makePanel(content: NSView, okTitle: String = L("OK")) {
        let ok = NSButton(title: okTitle, target: self, action: #selector(okPressed(_:)))
        ok.keyEquivalent = "\r"
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancelPressed(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [NSView(), cancel, ok])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.views.first?.setContentHuggingPriority(.init(1), for: .horizontal)

        let stack = NSStackView(views: [content, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
        ])
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        p.contentView = container
        container.layoutSubtreeIfNeeded()
        let fit = container.fittingSize
        p.setContentSize(NSSize(width: max(360, fit.width), height: max(120, fit.height)))
        panel = p
    }

    func present(on window: NSWindow) {
        keepAlive = self
        window.beginSheet(panel) { [weak self] _ in self?.keepAlive = nil }
    }

    /// Override to apply the values; return false to keep the sheet open.
    func commit() -> Bool { true }

    @objc func okPressed(_ sender: Any?) {
        guard commit() else { NSSound.beep(); return }
        close()
    }

    @objc func cancelPressed(_ sender: Any?) { close() }

    func close() {
        if let parent = panel.sheetParent { parent.endSheet(panel) } else { panel.orderOut(nil) }
    }

    // MARK: Small UI helpers

    static func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.alignment = .natural
        return l
    }

    static func numberField(_ value: Double, width: CGFloat = 70) -> NSTextField {
        let f = NSTextField(string: "")
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.minimumFractionDigits = 0
        nf.maximumFractionDigits = 2
        nf.minimum = 0
        f.formatter = nf
        f.doubleValue = value
        f.alignment = .right
        f.widthAnchor.constraint(equalToConstant: width).isActive = true
        return f
    }

    static func popup(_ titles: [String], selected: Int) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.addItems(withTitles: titles)
        if selected >= 0 && selected < titles.count { p.selectItem(at: selected) }
        return p
    }

    static func grid(_ rows: [[NSView]]) -> NSGridView {
        let g = NSGridView(views: rows)
        g.rowSpacing = 10
        g.columnSpacing = 10
        g.column(at: 0).xPlacement = .trailing
        return g
    }
}
