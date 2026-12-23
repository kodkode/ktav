import AppKit
import KtavCore

/// Word's status bar: page position, word count (opens Word Count), paragraph direction on the
/// leading side; view buttons, the zoom slider and the zoom level (opens a zoom menu) on the
/// trailing side. Word-blue in the Colorful theme, light gray otherwise.
final class StatusBarView: NSView {
    private weak var controller: DocumentWindowController?
    private let pageItem = StatusTextItem()
    private let wordsItem = StatusTextItem()
    private let charactersItem = StatusTextItem()
    private let directionItem = StatusTextItem()
    private let printLayoutButton: StatusIconButton
    private let draftButton: StatusIconButton
    private let zoomOut = StatusIconButton(icon: .symbol("minus", "−"), label: L("Zoom Out"))
    private let zoomIn = StatusIconButton(icon: .symbol("plus", "+"), label: L("Zoom In"))
    private let slider = ZoomSlider()
    private let zoomItem = StatusTextItem()
    private let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    static let height: CGFloat = 24

    init(controller: DocumentWindowController) {
        self.controller = controller
        printLayoutButton = StatusIconButton(icon: .symbol("doc.richtext", "▤"), label: L("Print Layout"))
        draftButton = StatusIconButton(icon: .symbol("doc.plaintext", "≡"), label: L("Draft"))
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: Self.height))
        translatesAutoresizingMaskIntoConstraints = false

        wordsItem.onClick = { [weak controller] _ in controller?.showWordCount(nil) }
        wordsItem.toolTip = L("Word Count")
        charactersItem.onClick = { [weak controller] _ in controller?.showWordCount(nil) }
        charactersItem.toolTip = L("Word Count")
        directionItem.toolTip = L("Direction of the current paragraph. Change it with ⌃⌘→ / ⌃⌘← or Ctrl + Right/Left Shift.")
        directionItem.onClick = { [weak controller] item in
            guard let controller else { return }
            let menu = NSMenu()
            for (title, selector) in [(L("Right to Left"), "makeParagraphsRightToLeft:"), (L("Left to Right"), "makeParagraphsLeftToRight:"),
                                      (L("Automatic (by first letter)"), "makeParagraphsNaturalDirection:")] {
                let mi = NSMenuItem(title: title, action: #selector(DocumentWindowController.ribbonAction(_:)), keyEquivalent: "")
                mi.target = controller
                mi.identifier = NSUserInterfaceItemIdentifier(selector)
                menu.addItem(mi)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: item.isRTLLayout ? item.bounds.width : 0, y: 0), in: item)
        }
        printLayoutButton.toolTip = L("Print Layout")
        printLayoutButton.onClick = { [weak controller] in controller?.setViewModePage(nil) }
        draftButton.toolTip = L("Draft")
        draftButton.onClick = { [weak controller] in controller?.setViewModeDraft(nil) }
        zoomOut.toolTip = L("Zoom Out")
        zoomOut.onClick = { [weak controller] in controller?.zoomOut(nil) }
        zoomIn.toolTip = L("Zoom In")
        zoomIn.onClick = { [weak controller] in controller?.zoomIn(nil) }
        slider.onChange = { [weak controller] zoom in controller?.setZoom(zoom) }
        slider.toolTip = L("Zoom")
        zoomItem.toolTip = L("Zoom level")
        zoomItem.onClick = { [weak controller] item in
            guard let controller else { return }
            let menu = NSMenu()
            for percent in [50, 75, 100, 150, 200] {
                let mi = NSMenuItem(title: "\(percent)%", action: #selector(DocumentWindowController.zoomToPercent(_:)), keyEquivalent: "")
                mi.target = controller
                mi.tag = percent
                mi.state = abs(controller.scrollView.magnification * 100 - CGFloat(percent)) < 0.5 ? .on : .off
                menu.addItem(mi)
            }
            menu.addItem(.separator())
            let width = NSMenuItem(title: L("Page Width"), action: #selector(DocumentWindowController.zoomFitWidth(_:)), keyEquivalent: "")
            width.target = controller
            menu.addItem(width)
            let one = NSMenuItem(title: L("One Page"), action: #selector(DocumentWindowController.zoomOnePage(_:)), keyEquivalent: "")
            one.target = controller
            menu.addItem(one)
            // A right-to-left menu (the Hebrew interface) hangs from its top-right corner: anchor it
            // at the label's right edge so it opens under the label, not over the slider. The
            // menu's own direction decides (the zoom controls are laid out left to right).
            let rtlMenu = menu.userInterfaceLayoutDirection == .rightToLeft
            menu.popUp(positioning: nil, at: NSPoint(x: rtlMenu ? item.bounds.width : 0, y: 0), in: item)
        }
        zoomItem.fixedWidth = 44

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        // Zoom controls keep their physical order (− slider +) in both interface directions.
        let zoomStack = NSStackView(views: [zoomOut, slider, zoomIn, zoomItem])
        zoomStack.orientation = .horizontal
        zoomStack.spacing = 2
        zoomStack.userInterfaceLayoutDirection = .leftToRight

        let stack = NSStackView(views: [pageItem, wordsItem, charactersItem, directionItem, spacer, printLayoutButton, draftButton, zoomStack])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 4
        stack.setCustomSpacing(12, after: draftButton)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        // When the window is narrow, the characters go first, then the direction and the view buttons.
        stack.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 500), for: charactersItem)
        stack.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 600), for: directionItem)
        stack.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 700), for: printLayoutButton)
        stack.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 700), for: draftButton)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            slider.widthAnchor.constraint(equalToConstant: 110),
            slider.heightAnchor.constraint(equalToConstant: Self.height),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isOpaque: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }

    private func n(_ v: Int) -> String { numberFormatter.string(from: NSNumber(value: v)) ?? String(v) }

    func updatePosition(page: Int, pages: Int, direction: NSWritingDirection, explicit: NSWritingDirection) {
        pageItem.text = String(format: L("Page %@ of %@"), n(page), n(pages))
        let arrow = direction == .rightToLeft ? "\u{2066}←\u{2069}" : "\u{2066}→\u{2069}"
        var text = (direction == .rightToLeft ? L("Right to Left") : L("Left to Right")) + " " + arrow
        if explicit == .natural { text += " (" + L("auto") + ")" }
        directionItem.text = text
    }

    func updateStats(_ s: DocumentStats) {
        // Plural-aware ("1 word", "מילה אחת") via Localizable.stringsdict.
        wordsItem.text = String.localizedStringWithFormat(L("%d words"), s.words)
        charactersItem.text = String.localizedStringWithFormat(L("%d characters"), s.characters)
    }

    func updateZoom(_ zoom: CGFloat) {
        slider.zoom = zoom
        zoomItem.text = "\(Int((zoom * 100).rounded()))%"
    }

    func updateMode(_ mode: EditorViewMode) {
        printLayoutButton.isOn = mode == .page
        draftButton.isOn = mode == .draft
    }

    func themeChanged() {
        setNeedsDisplayRecursively()
    }

    override func draw(_ dirtyRect: NSRect) {
        WordTheme.statusBackground.setFill()
        dirtyRect.fill()
        WordTheme.statusBorder.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}

// MARK: - Status bar items

/// Text in the status bar; clickable when `onClick` is set (hover highlight).
final class StatusTextItem: NSView {
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
            setAccessibilityLabel(text)
        }
    }
    var onClick: ((StatusTextItem) -> Void)? {
        didSet { setAccessibilityRole(onClick == nil ? .staticText : .button) }
    }
    var fixedWidth: CGFloat?
    private var hovering = false { didSet { if oldValue != hovering { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private var attributed: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: WordTheme.font(11.5), .foregroundColor: WordTheme.statusText])
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: fixedWidth ?? (ceil(attributed.size().width) + 12), height: StatusBarView.height - 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering && onClick != nil {
            WordTheme.statusHover.setFill()
            bounds.insetBy(dx: 0, dy: 1).fill()
        }
        let a = attributed
        let size = a.size()
        a.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) {
        onClick?(self)
        hovering = false
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick(self)
        return true
    }
}

/// A small icon toggle in the status bar (view buttons, zoom − / +).
final class StatusIconButton: NSView {
    let icon: RibbonIcon
    var onClick: (() -> Void)?
    var isOn = false { didSet { if oldValue != isOn { needsDisplay = true } } }
    private var hovering = false { didSet { if oldValue != hovering { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    init(icon: RibbonIcon, label: String) {
        self.icon = icon
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 22) }

    override func draw(_ dirtyRect: NSRect) {
        if isOn || hovering {
            (hovering ? WordTheme.statusHover : WordTheme.statusChecked).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 2), xRadius: 2, yRadius: 2).fill()
        }
        let c = WordTheme.resolved(WordTheme.statusText)
        icon.draw(in: NSRect(x: (bounds.width - 14) / 2, y: (bounds.height - 14) / 2, width: 14, height: 14),
                  colors: IconColors(primary: c, accent: c, dark: WordTheme.drawingDark), rtl: isRTLLayout)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
    override func mouseDown(with event: NSEvent) {}

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

/// Word's zoom slider: 25 %…100 % on the left half, 100 %…400 % on the right, a tick at 100 %.
final class ZoomSlider: NSView {
    var zoom: CGFloat = 1 { didSet { if abs(oldValue - zoom) > 0.0005 { needsDisplay = true } } }
    var onChange: ((CGFloat) -> Void)?
    static let minZoom: CGFloat = 0.25, maxZoom: CGFloat = 4

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(L("Zoom"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private var track: NSRect { NSRect(x: 5, y: bounds.midY - 0.5, width: bounds.width - 10, height: 1) }

    private func position(for z: CGFloat) -> CGFloat {
        let t = track
        let f: CGFloat = z <= 1 ? (z - Self.minZoom) / (1 - Self.minZoom) * 0.5 : 0.5 + (z - 1) / (Self.maxZoom - 1) * 0.5
        return t.minX + max(0, min(1, f)) * t.width
    }

    private func zoom(at x: CGFloat) -> CGFloat {
        let t = track
        let f = max(0, min(1, (x - t.minX) / max(1, t.width)))
        var z = f <= 0.5 ? Self.minZoom + f / 0.5 * (1 - Self.minZoom) : 1 + (f - 0.5) / 0.5 * (Self.maxZoom - 1)
        if abs(x - position(for: 1)) < 4 { z = 1 }   // snaps to 100 %
        return (z * 100).rounded() / 100
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = WordTheme.resolved(WordTheme.statusText)
        ink.withAlphaComponent(0.75).setFill()
        track.fill()
        let mid = position(for: 1)
        NSRect(x: mid - 0.5, y: bounds.midY - 4, width: 1, height: 8).fill()
        let x = position(for: zoom)
        ink.setFill()
        NSBezierPath(roundedRect: NSRect(x: x - 2.5, y: bounds.midY - 6, width: 5, height: 12), xRadius: 1.5, yRadius: 1.5).fill()
    }

    override func mouseDown(with event: NSEvent) { update(with: event) }
    override func mouseDragged(with event: NSEvent) { update(with: event) }

    private func update(with event: NSEvent) {
        let z = zoom(at: convert(event.locationInWindow, from: nil).x)
        zoom = z
        onChange?(z)
    }

    override func accessibilityValue() -> Any? { NSNumber(value: Double(zoom * 100)) }
    override func accessibilityPerformIncrement() -> Bool { onChange?(min(Self.maxZoom, zoom * 1.1)); return true }
    override func accessibilityPerformDecrement() -> Bool { onChange?(max(Self.minZoom, zoom / 1.1)); return true }
}
