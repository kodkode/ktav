import AppKit

private final class TemplateCard: NSButton {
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
}

/// Accessible from the File menu even when no document is open.
final class TemplateGallery: NSWindowController {
    static let shared = TemplateGallery()
    private var create: ((DocumentTemplate) -> Void)?
    private var cards: [NSButton] = []
    private(set) var selected: DocumentTemplate = .report

    init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 380),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = L("Choose a Template")
        super.init(window: panel)
        let content = panel.contentView!
        if isHebrewUI { content.userInterfaceLayoutDirection = .rightToLeft }
        for template in DocumentTemplate.allCases {
            let card = TemplateCard(title: template.title, image: Self.preview(template),
                                target: self, action: #selector(choose(_:)))
            card.imagePosition = .imageAbove
            card.imageScaling = .scaleNone
            card.isBordered = false
            card.setButtonType(.pushOnPushOff)
            card.font = .systemFont(ofSize: 14, weight: .medium)
            card.tag = template.rawValue
            card.widthAnchor.constraint(equalToConstant: 190).isActive = true
            card.heightAnchor.constraint(equalToConstant: 266).isActive = true
            cards.append(card)
        }
        cards[0].state = .on
        let row = NSStackView(views: cards)
        row.spacing = 18
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(dismissPanel))
        cancel.keyEquivalent = "\u{1b}"
        let confirm = NSButton(title: L("Create"), target: self, action: #selector(accept))
        confirm.keyEquivalent = "\r"
        let actions = NSStackView(views: [cancel, confirm])
        actions.spacing = 12
        for stack in [row, actions] {
            if isHebrewUI { stack.userInterfaceLayoutDirection = .rightToLeft }
            stack.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(stack)
        }
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            row.topAnchor.constraint(equalTo: content.topAnchor, constant: 28),
            actions.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24)
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func present(create: @escaping (DocumentTemplate) -> Void) {
        self.create = create
        if window?.isVisible == false { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func choose(_ sender: NSButton) {
        guard let template = DocumentTemplate(rawValue: sender.tag) else { return }
        selected = template
        for card in cards { card.state = card === sender ? .on : .off }
        if NSApp.currentEvent?.type == .leftMouseUp, NSApp.currentEvent?.clickCount == 2 { accept() }
    }

    @objc private func dismissPanel() { close() }

    @objc private func accept() {
        close()
        create?(selected)
    }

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
            text.draw(with: NSRect(x: 0, y: 0, width: 355, height: 480),
                      options: [.usesLineFragmentOrigin, .usesFontLeading])
            return true
        }
    }
}
