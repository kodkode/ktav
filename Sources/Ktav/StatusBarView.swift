import AppKit
import KtavCore

/// Bottom bar: page position, word/character counts, paragraph direction and zoom.
final class StatusBarView: NSView {
    private weak var controller: DocumentWindowController?
    private let pageLabel = NSTextField(labelWithString: "")
    private let wordsLabel = NSTextField(labelWithString: "")
    private let charsLabel = NSTextField(labelWithString: "")
    private let directionLabel = NSTextField(labelWithString: "")
    private let zoomSlider = NSSlider(value: 100, minValue: 25, maxValue: 400, target: nil, action: nil)
    private let zoomLabel = NSTextField(labelWithString: "100%")
    private let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    init(controller: DocumentWindowController) {
        self.controller = controller
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 26))
        for l in [pageLabel, wordsLabel, charsLabel, directionLabel, zoomLabel] {
            l.font = NSFont.systemFont(ofSize: 12)
            l.textColor = .secondaryLabelColor
            l.lineBreakMode = .byTruncatingTail
        }
        for label in [pageLabel, zoomLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            label.textColor = .labelColor
        }
        directionLabel.toolTip = L("Direction of the current paragraph. Change it with ⌃⌘→ / ⌃⌘← or Ctrl + Right/Left Shift.")
        zoomSlider.controlSize = .small
        zoomSlider.setAccessibilityLabel(L("Zoom"))
        zoomSlider.toolTip = L("Zoom")
        zoomSlider.target = controller
        zoomSlider.action = #selector(DocumentWindowController.zoomSliderChanged(_:))
        zoomSlider.isContinuous = true
        zoomSlider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        zoomLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [pageLabel, dot(), wordsLabel, dot(), charsLabel, dot(), directionLabel, spacer, zoomSlider, zoomLabel])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func dot() -> NSTextField {
        let l = NSTextField(labelWithString: "·")
        l.textColor = .tertiaryLabelColor
        return l
    }

    private func n(_ v: Int) -> String { numberFormatter.string(from: NSNumber(value: v)) ?? String(v) }

    func updatePosition(page: Int, pages: Int, direction: NSWritingDirection, explicit: NSWritingDirection) {
        pageLabel.stringValue = String(format: L("Page %@ of %@"), n(page), n(pages))
        let dirText = direction == .rightToLeft ? L("Right to Left") + " ←" : L("Left to Right") + " →"
        directionLabel.stringValue = explicit == .natural ? dirText + " (" + L("auto") + ")" : dirText
    }

    func updateStats(_ s: DocumentStats) {
        // Plural-aware ("1 word", "מילה אחת") via Localizable.stringsdict.
        wordsLabel.stringValue = String.localizedStringWithFormat(L("%d words"), s.words)
        charsLabel.stringValue = String.localizedStringWithFormat(L("%d characters"), s.characters)
    }

    func updateZoom(_ zoom: CGFloat) {
        zoomSlider.doubleValue = Double(zoom * 100)
        zoomLabel.stringValue = "\(Int((zoom * 100).rounded()))%"
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}
