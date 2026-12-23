import AppKit

/// A template's preview and name; a radio button that also moves the choice with the arrow keys.
private final class TemplateCard: NSButton {
    /// −1 = the card on the left, 1 = the card on the right.
    var onArrow: ((Int) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 12, yRadius: 12)
        let selected = state == .on || isHighlighted
        let accent = NSColor.controlAccentColor
        (selected ? accent.withAlphaComponent(0.13) : NSColor.controlBackgroundColor).setFill()
        shape.fill()
        (selected ? accent : NSColor.separatorColor).setStroke()
        shape.lineWidth = selected ? 2 : 1
        shape.stroke()
        super.draw(dirtyRect)
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 12, yRadius: 12).fill()
    }

    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onArrow?(-1)
        case 124: onArrow?(1)
        default: super.keyDown(with: event)
        }
    }
}

/// The template gallery: a panel of its own, so it works with no document open. Double-click or
/// Return creates the document, Esc cancels.
final class TemplateGallery: NSWindowController {
    static let shared = TemplateGallery()

    private var create: ((DocumentTemplate) -> Void)?
    private var cards: [TemplateCard] = []
    private(set) var selected: DocumentTemplate = .report

    init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 380),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = L("Choose a Template")
        super.init(window: panel)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 380))
        panel.contentView = content
        let direction: NSUserInterfaceLayoutDirection = isHebrewUI ? .rightToLeft : .leftToRight

        for template in DocumentTemplate.allCases {
            let card = TemplateCard(title: template.title, image: Self.preview(template), target: self, action: #selector(choose(_:)))
            card.imagePosition = .imageAbove
            card.imageScaling = .scaleNone
            card.isBordered = false
            card.setButtonType(.pushOnPushOff)
            card.font = .systemFont(ofSize: 14, weight: .medium)
            card.tag = template.rawValue
            card.setAccessibilityRole(.radioButton)
            card.setAccessibilityLabel(template.title)
            card.widthAnchor.constraint(equalToConstant: 190).isActive = true
            card.heightAnchor.constraint(equalToConstant: 278).isActive = true
            card.onArrow = { [weak self] step in self?.moveSelection(by: isHebrewUI ? -step : step) }
            cards.append(card)
        }
        let row = NSStackView(views: cards)
        row.spacing = 18
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.radioGroup)
        row.setAccessibilityLabel(L("Choose a Template"))
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancelPanel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let confirm = NSButton(title: L("Create"), target: self, action: #selector(accept(_:)))
        confirm.keyEquivalent = "\r"
        let actions = NSStackView(views: [cancel, confirm])
        actions.spacing = 12
        content.userInterfaceLayoutDirection = direction
        for stack in [row, actions] {
            stack.userInterfaceLayoutDirection = direction
            stack.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(stack)
        }
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            row.topAnchor.constraint(equalTo: content.topAnchor, constant: 28),
            actions.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
        ])
        select(.report)
        panel.initialFirstResponder = cards.first
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows the gallery; `create` gets the chosen template.
    func present(create: @escaping (DocumentTemplate) -> Void) {
        self.create = create
        // The default font may have changed in Settings.
        for (card, template) in zip(cards, DocumentTemplate.allCases) { card.image = Self.preview(template) }
        if window?.isVisible == false { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func select(_ template: DocumentTemplate) {
        selected = template
        for card in cards {
            card.state = card.tag == template.rawValue ? .on : .off
            card.setAccessibilityValue(card.state == .on ? 1 : 0)
        }
    }

    private func moveSelection(by step: Int) {
        guard let template = DocumentTemplate(rawValue: selected.rawValue + step) else { return }
        select(template)
        window?.makeFirstResponder(cards.first { $0.tag == template.rawValue })
    }

    @objc private func choose(_ sender: NSButton) {
        guard let template = DocumentTemplate(rawValue: sender.tag) else { return }
        select(template)
        if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount == 2 { accept(nil) }
    }

    @objc private func cancelPanel(_ sender: Any?) { close() }

    @objc private func accept(_ sender: Any?) {
        close()
        create?(selected)
    }

    /// The template's first page in small, black on white paper in light and dark mode.
    private static func preview(_ template: DocumentTemplate) -> NSImage {
        let text = template.makeText()
        return NSImage(size: NSSize(width: 154, height: 216), flipped: true) { bounds in
            let paper = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 5), xRadius: 3, yRadius: 3)
            NSColor.white.setFill()
            paper.fill()
            NSColor.black.withAlphaComponent(0.18).setStroke()
            paper.stroke()
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let scale = NSAffineTransform()
            scale.translateX(by: 13, yBy: 20)
            scale.scale(by: 0.36)
            scale.concat()
            text.draw(with: NSRect(x: 0, y: 0, width: 355, height: 480), options: [.usesLineFragmentOrigin, .usesFontLeading])
            return true
        }
    }
}
