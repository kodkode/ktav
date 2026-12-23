import AppKit
import KtavCore

/// Ribbon geometry shared by the ribbon views.
enum RibbonMetrics {
    static let tabRowHeight: CGFloat = 30
    static let bodyHeight: CGFloat = 92
    static let contentTop: CGFloat = 3
    static let contentHeight: CGFloat = 70
    static let smallHeight: CGFloat = 22
    static let largeHeight: CGFloat = 66
    static let largeLabelFont = WordTheme.font(11)
    static let smallLabelFont = WordTheme.font(11.5)
}

/// A Word "ScreenTip": bold title (with the shortcut) and a one-line description.
struct RibbonTip {
    var title: String
    var shortcut: String?
    var detail: String?

    init(_ title: String, _ shortcut: String? = nil, _ detail: String? = nil) {
        self.title = title
        self.shortcut = shortcut
        self.detail = detail
    }

    /// Plain-text form ("Bold (⌘B)\nMake your text bold.") for accessibility and standard tooltips.
    var plainText: String {
        var s = title
        // Keys are isolated so they keep their order inside Hebrew text.
        if let k = shortcut { s += " (\u{2068}\(k)\u{2069})" }
        if let d = detail { s += "\n" + d }
        return s
    }
}

// MARK: - ScreenTip window

/// One shared, non-activating tooltip window used by ribbon controls.
final class RibbonToolTip {
    static let shared = RibbonToolTip()

    private var panel: NSPanel?
    private let label = NSTextField(labelWithString: "")
    private var timer: Timer?
    private weak var owner: NSView?

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.cancel() }
    }

    func schedule(for view: NSView, tip: RibbonTip, delay: TimeInterval = 0.6) {
        cancel()
        owner = view
        let t = Timer(timeInterval: delay, repeats: false) { [weak self, weak view] _ in
            guard let self, let view, view.window != nil, self.owner === view else { return }
            self.show(tip, for: view)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func hide(for view: NSView) {
        if owner === view { cancel() }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        owner = nil
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .floating
        p.hidesOnDeactivate = true
        p.isReleasedWhenClosed = false
        let box = TipBackgroundView()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.preferredMaxLayoutWidth = 280
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -9),
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -7),
        ])
        p.contentView = box
        panel = p
        return p
    }

    private func show(_ tip: RibbonTip, for view: NSView) {
        guard let window = view.window else { return }
        let p = panel ?? makePanel()
        p.appearance = view.effectiveAppearance
        let para = NSMutableParagraphStyle()
        para.alignment = .natural
        para.paragraphSpacing = 3
        para.baseWritingDirection = isHebrewUI ? .rightToLeft : .leftToRight
        let text = NSMutableAttributedString()
        var title = tip.title
        if let k = tip.shortcut { title += " (\u{2068}\(k)\u{2069})" }
        text.append(NSAttributedString(string: title, attributes: [
            .font: WordTheme.font(12, .semibold), .foregroundColor: WordTheme.tooltipText, .paragraphStyle: para,
        ]))
        if let d = tip.detail {
            text.append(NSAttributedString(string: "\n" + d, attributes: [
                .font: WordTheme.font(11.5), .foregroundColor: WordTheme.tooltipText, .paragraphStyle: para,
            ]))
        }
        label.attributedStringValue = text
        p.contentView?.layoutSubtreeIfNeeded()
        let size = p.contentView?.fittingSize ?? NSSize(width: 200, height: 40)
        let r = window.convertToScreen(view.convert(view.bounds, to: nil))
        // Like Word, below the ribbon group rather than over the controls under the button.
        var bottom = r.minY
        var ancestor = view.superview
        while let a = ancestor {
            if a is RibbonGroup {
                bottom = min(bottom, window.convertToScreen(a.convert(a.bounds, to: nil)).minY)
                break
            }
            ancestor = a.superview
        }
        var origin = NSPoint(x: view.isRTLLayout ? r.maxX - size.width : r.minX, y: bottom - size.height - 4)
        if let screen = window.screen ?? NSScreen.main {
            let vis = screen.visibleFrame
            origin.x = max(vis.minX + 4, min(origin.x, vis.maxX - size.width - 4))
            if origin.y < vis.minY + 4 { origin.y = r.maxY + 6 }
        }
        p.setFrame(NSRect(origin: origin, size: size), display: true)
        p.orderFront(nil)
    }
}

private final class TipBackgroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
        WordTheme.dynamic(.white, WordTheme.rgb(0x2D2C2B)).setFill()
        path.fill()
        WordTheme.dynamic(WordTheme.rgb(0xC8C6C4), WordTheme.rgb(0x605E5C)).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

// MARK: - Popovers

/// Shows one dropdown popover at a time (colour pickers, galleries, the table grid…).
enum RibbonPopover {
    private final class Delegate: NSObject, NSPopoverDelegate {
        var onClose: (() -> Void)?
        func popoverDidClose(_ notification: Notification) {
            let handler = onClose
            onClose = nil
            if (notification.object as? NSPopover) === RibbonPopover.current { RibbonPopover.current = nil }
            handler?()
        }
    }

    fileprivate static var current: NSPopover?
    private static let delegate = Delegate()

    static var isShown: Bool { current?.isShown ?? false }

    /// `content` must have its final frame size.
    static func show(_ content: NSView, relativeTo view: NSView, onClose: (() -> Void)? = nil) {
        close()
        RibbonToolTip.shared.cancel()
        let vc = NSViewController()
        vc.view = content
        let p = NSPopover()
        p.behavior = .transient
        p.animates = false
        p.contentViewController = vc
        p.contentSize = content.frame.size
        delegate.onClose = onClose
        p.delegate = delegate
        current = p
        p.show(relativeTo: view.bounds, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
    }

    static func close() {
        if let p = current, p.isShown { p.close() }
        current = nil
    }
}

// MARK: - Button

/// A flat, Word-style ribbon button: large (32-pt icon, label underneath) or small (16-pt icon,
/// optional label), push / toggle / dropdown / split (main part + ▾ part with separate hover).
final class RibbonButton: NSView {
    enum Size { case large, small }
    enum Behavior { case push, toggle, menu, split }
    enum Part { case main, arrow }

    let size: Size
    let behavior: Behavior

    var label: String { didSet { labelChanged() } }
    var icon: RibbonIcon { didSet { needsDisplay = true } }
    var showsLabel = true { didSet { if oldValue != showsLabel { labelChanged() } } }
    var isOn = false { didSet { if oldValue != isOn { needsDisplay = true } } }
    var isEnabled = true {
        didSet {
            guard oldValue != isEnabled else { return }
            if !isEnabled { hoverPart = nil; pressedPart = nil }
            needsDisplay = true
        }
    }
    /// A colour bar under the icon (Font Color, Text Highlight Color); nil colour = "No Color".
    var hasColorBar = false
    var barColor: NSColor? { didSet { needsDisplay = true } }

    weak var target: AnyObject?
    var action: Selector?
    private var storedTag = 0
    override var tag: Int {
        get { storedTag }
        set { storedTag = newValue }
    }
    var representedObject: Any?
    /// Builds the dropdown menu (behaviour `.menu` or the ▾ part of `.split`).
    var menuProvider: (() -> NSMenu?)?
    /// Shows a custom dropdown (popover) instead of a menu.
    var dropdown: ((RibbonButton) -> Void)?
    var tip: RibbonTip? {
        didSet {
            setAccessibilityHelp(tip?.detail)
            setAccessibilityLabel(accessibilityName)
        }
    }
    /// The label, or for an icon-only button its ScreenTip title ("Bold").
    private var accessibilityName: String { label.isEmpty ? (tip?.title ?? "") : label }

    private var hoverPart: Part? { didSet { if oldValue != hoverPart { needsDisplay = true } } }
    private var pressedPart: Part? { didSet { if oldValue != pressedPart { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    private static let arrowWidth: CGFloat = 12
    private static let largeSplitY: CGFloat = 37

    init(size: Size, behavior: Behavior = .push, label: String, icon: RibbonIcon) {
        self.size = size
        self.behavior = behavior
        self.label = label
        self.icon = icon
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(behavior == .menu ? .menuButton : .button)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func labelChanged() {
        setAccessibilityLabel(accessibilityName)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    // MARK: Geometry

    private var labelFont: NSFont { size == .large ? RibbonMetrics.largeLabelFont : RibbonMetrics.smallLabelFont }

    private func textWidth(_ s: String) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: labelFont]).width)
    }

    private var hasArrow: Bool { behavior == .menu || behavior == .split }

    /// Large-button label: one or two lines; the dropdown ▾ goes on the second line.
    private var largeLines: [String] {
        let words = label.split(separator: " ").map(String.init)
        if words.count >= 2 && (textWidth(label) > 52 || hasArrow && words.count >= 2 && textWidth(label) > 40) {
            // Split where the two lines are most balanced.
            var best = (1, CGFloat.greatestFiniteMagnitude)
            for i in 1..<words.count {
                let a = words[..<i].joined(separator: " "), b = words[i...].joined(separator: " ")
                let w = max(textWidth(a), textWidth(b) + (hasArrow ? 10 : 0))
                if w < best.1 { best = (i, w) }
            }
            return [words[..<best.0].joined(separator: " "), words[best.0...].joined(separator: " ")]
        }
        return [label]
    }

    override var intrinsicContentSize: NSSize {
        switch size {
        case .large:
            let lines = largeLines
            var w = lines.map(textWidth).max() ?? 0
            if hasArrow && lines.count == 2 { w = max(textWidth(lines[0]), textWidth(lines[1]) + 10) }
            return NSSize(width: max(44, ceil(w) + 12), height: RibbonMetrics.largeHeight)
        case .small:
            var w: CGFloat = 3 + 16 + 3
            if showsLabel && !label.isEmpty { w += 2 + textWidth(label) + 3 }
            if behavior == .menu { w += 9 }
            if behavior == .split { w += Self.arrowWidth }
            return NSSize(width: w, height: RibbonMetrics.smallHeight)
        }
    }

    /// Rects of the main and arrow parts in LTR coordinates (mirror before use).
    private var partRects: (main: NSRect, arrow: NSRect?) {
        let b = bounds
        switch (size, behavior) {
        case (.large, .split):
            return (NSRect(x: 0, y: 0, width: b.width, height: Self.largeSplitY),
                    NSRect(x: 0, y: Self.largeSplitY, width: b.width, height: b.height - Self.largeSplitY))
        case (.small, .split):
            return (NSRect(x: 0, y: 0, width: b.width - Self.arrowWidth, height: b.height),
                    NSRect(x: b.width - Self.arrowWidth, y: 0, width: Self.arrowWidth, height: b.height))
        case (_, .menu):
            return (b, b)
        default:
            return (b, nil)
        }
    }

    private func part(at p: NSPoint) -> Part {
        switch behavior {
        case .menu: return .arrow
        case .split:
            if let a = partRects.arrow, mirrored(a).contains(p) { return .arrow }
            return .main
        default: return .main
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let rtl = isRTLLayout
        let parts = partRects
        let alpha: CGFloat = isEnabled ? 1 : 0.4

        // Backgrounds
        func fill(_ r: NSRect, _ color: NSColor, border: NSColor? = nil) {
            let path = NSBezierPath(roundedRect: mirrored(r).insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5)
            color.setFill()
            path.fill()
            if let border {
                border.setStroke()
                path.lineWidth = 1
                path.stroke()
            }
        }
        if isOn {
            fill(behavior == .split ? parts.main : bounds, WordTheme.checkedFill, border: WordTheme.checkedBorder)
        }
        if isEnabled {
            if let pressed = pressedPart {
                let r = pressed == .arrow ? (parts.arrow ?? bounds) : parts.main
                fill(behavior == .menu ? bounds : r, WordTheme.pressed)
            } else if let hover = hoverPart {
                if behavior == .split, let arrow = parts.arrow {
                    // The hovered part is filled, the other one outlined (as in Word).
                    let (hot, other) = hover == .arrow ? (arrow, parts.main) : (parts.main, arrow)
                    fill(hot, isOn && hover == .main ? WordTheme.pressed : WordTheme.hover)
                    let path = NSBezierPath(roundedRect: mirrored(other).insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5)
                    WordTheme.hover.setStroke()
                    path.lineWidth = 1
                    path.stroke()
                } else {
                    fill(bounds, isOn ? WordTheme.pressed : WordTheme.hover)
                }
            }
        }

        let colors = IconColors.ribbon()
        let textColor = WordTheme.resolved(WordTheme.controlText).withAlphaComponent(alpha)
        switch size {
        case .large:
            var iconRect = NSRect(x: (bounds.width - 32) / 2, y: 3, width: 32, height: 32)
            if hasColorBar { iconRect = NSRect(x: (bounds.width - 28) / 2, y: 2, width: 28, height: 28) }
            icon.draw(in: iconRect, colors: colors, rtl: rtl, alpha: alpha)
            if hasColorBar { drawColorBar(NSRect(x: iconRect.minX + 2, y: iconRect.maxY + 1, width: iconRect.width - 4, height: 4)) }
            let lines = largeLines
            let attrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: textColor]
            var y: CGFloat = 38
            for (i, line) in lines.enumerated() {
                let s = NSAttributedString(string: line, attributes: attrs)
                let w = s.size().width
                let isLast = i == lines.count - 1
                let withArrow = hasArrow && isLast && lines.count == 2
                let total = w + (withArrow ? 9 : 0)
                let x0 = (bounds.width - total) / 2
                // The ▾ follows the text: on its trailing side.
                let textX = rtl && withArrow ? x0 + 9 : x0
                s.draw(at: NSPoint(x: textX, y: y))
                if withArrow {
                    let ax = rtl ? x0 + 2 : x0 + w + 4
                    drawChevron(at: NSPoint(x: ax + 2.5, y: y + 8), color: textColor)
                }
                y += 13
            }
            if hasArrow && lines.count == 1 {
                drawChevron(at: NSPoint(x: bounds.midX, y: y + 6), color: textColor)
            }
        case .small:
            var iconRect = NSRect(x: 3, y: 3, width: 16, height: 16)
            if hasColorBar { iconRect = NSRect(x: 4, y: 1.5, width: 14, height: 14) }
            icon.draw(in: mirrored(iconRect), colors: colors, rtl: rtl, alpha: alpha)
            if hasColorBar { drawColorBar(mirrored(NSRect(x: 3, y: 16.5, width: 16, height: 3.5))) }
            var x: CGFloat = 22
            if showsLabel && !label.isEmpty {
                let s = NSAttributedString(string: label, attributes: [.font: labelFont, .foregroundColor: textColor])
                let w = s.size().width
                let r = mirrored(NSRect(x: x + 2, y: 0, width: w, height: bounds.height))
                s.draw(at: NSPoint(x: r.minX, y: (bounds.height - s.size().height) / 2))
                x += 2 + w + 3
            }
            if behavior == .menu {
                drawChevron(at: NSPoint(x: mirrored(NSRect(x: x, y: 0, width: 7, height: 1)).midX, y: bounds.midY + 0.5), color: textColor)
            }
            if behavior == .split, let arrow = parts.arrow {
                let a = mirrored(arrow)
                drawChevron(at: NSPoint(x: a.midX, y: a.midY + 0.5), color: textColor)
            }
        }
    }

    private func drawChevron(at center: NSPoint, color: NSColor) {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: center.x - 3, y: center.y - 1.5))
        p.line(to: NSPoint(x: center.x + 3, y: center.y - 1.5))
        p.line(to: NSPoint(x: center.x, y: center.y + 1.8))
        p.close()
        color.setFill()
        p.fill()
    }

    private func drawColorBar(_ r: NSRect) {
        if let c = barColor {
            c.withAlphaComponent(isEnabled ? 1 : 0.4).setFill()
            r.fill()
        } else {
            WordTheme.resolved(WordTheme.icon).withAlphaComponent(0.5).setStroke()
            let p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
            p.lineWidth = 1
            p.stroke()
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { RibbonToolTip.shared.hide(for: self) }
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        hoverPart = part(at: convert(event.locationInWindow, from: nil))
        if let tip { RibbonToolTip.shared.schedule(for: self, tip: tip) }
    }

    override func mouseMoved(with event: NSEvent) {
        guard isEnabled, pressedPart == nil else { return }
        hoverPart = part(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        hoverPart = nil
        RibbonToolTip.shared.hide(for: self)
    }

    override func mouseDown(with event: NSEvent) {
        RibbonToolTip.shared.hide(for: self)
        guard isEnabled else { return }
        let p = convert(event.locationInWindow, from: nil)
        if part(at: p) == .arrow {
            pressedPart = .arrow
            displayIfNeeded()
            openDropdown()
            pressedPart = nil
            refreshHover()
            return
        }
        pressedPart = .main
        isTrackingMain = true
    }

    private var isTrackingMain = false

    override func mouseDragged(with event: NSEvent) {
        guard isTrackingMain else { return }
        let inside = mirrored(partRects.main).contains(convert(event.locationInWindow, from: nil))
        pressedPart = inside ? .main : nil
        hoverPart = inside ? .main : nil
    }

    override func mouseUp(with event: NSEvent) {
        guard isTrackingMain else { return }
        isTrackingMain = false
        let inside = mirrored(partRects.main).contains(convert(event.locationInWindow, from: nil))
        pressedPart = nil
        if inside && isEnabled { performMain() }
        refreshHover()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func refreshHover() {
        guard let window else { hoverPart = nil; return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        hoverPart = bounds.contains(p) && isEnabled ? part(at: p) : nil
    }

    func performMain() {
        guard let action else { return }
        NSApp.sendAction(action, to: target, from: self)
    }

    /// Opens the dropdown: the custom handler (popover) or the menu, under the button.
    func openDropdown() {
        if let dropdown {
            dropdown(self)
            return
        }
        guard let menu = menuProvider?() else { return }
        menu.userInterfaceLayoutDirection = userInterfaceLayoutDirection
        let x = isRTLLayout ? bounds.width : 0
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: bounds.height + 2), in: self)
    }

    // MARK: Accessibility

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        if behavior == .menu { openDropdown() } else { performMain() }
        return true
    }

    /// The ▾ of a dropdown or split button (colour pickers, list libraries, Paste options…).
    override func accessibilityPerformShowMenu() -> Bool {
        guard isEnabled, hasArrow else { return false }
        openDropdown()
        return true
    }

    /// On/off for the buttons that show it: toggles, split buttons (Bullets, Numbering…) and a
    /// push button shown pressed (Format Painter).
    override func accessibilityValue() -> Any? {
        behavior == .toggle || behavior == .split || isOn ? NSNumber(value: isOn) : nil
    }
}

// MARK: - Chrome text field

/// An editable text field in the window chrome (the title-bar search box, the ribbon's font,
/// size and Layout boxes). The shared field editor would register its typing with the window's
/// undo manager, which is the document's: NSDocument counts every closed undo group as a change,
/// so typing a search marked the document edited (and autosave rewrote the file). The field
/// gives the field editor its own undo manager instead: typing is undone inside the box and
/// never touches the document.
class ChromeTextField: NSTextField {
    private let fieldUndoManager = UndoManager()

    // NSTextViewDelegate (the field being edited is the field editor's delegate).
    @objc(undoManagerForTextView:)
    func undoManager(forFieldEditor view: NSTextView) -> UndoManager? {
        fieldUndoManager
    }

    override func textDidEndEditing(_ notification: Notification) {
        // The actions refer to the field editor's text of this editing session.
        fieldUndoManager.removeAllActions()
        super.textDidEndEditing(notification)
    }
}

// MARK: - Editable box with a dropdown (font name, font size)

/// Word's font name / size box: an editable field with a ▾ that opens a menu.
final class RibbonComboField: NSView, NSTextFieldDelegate {
    let field = ChromeTextField()
    var menuProvider: (() -> NSMenu?)?
    var onCommit: ((String) -> Void)?
    /// Returns the completion for a typed prefix (font names).
    var completion: ((String) -> String?)?
    var isEnabled = true {
        didSet {
            guard oldValue != isEnabled else { return }
            field.isEnabled = isEnabled
            needsDisplay = true
        }
    }
    var tip: RibbonTip?

    private let width: CGFloat
    private var hovering = false { didSet { if oldValue != hovering { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?
    private var lastTyped = ""
    private static let chevronWidth: CGFloat = 15

    init(width: CGFloat, accessibilityLabel: String) {
        self.width = width
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: RibbonMetrics.smallHeight))
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = WordTheme.font(12)
        field.textColor = .textColor
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byTruncatingTail
        field.delegate = self
        field.target = self
        field.action = #selector(commit(_:))
        field.setAccessibilityLabel(accessibilityLabel)
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.chevronWidth),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: width, height: RibbonMetrics.smallHeight) }

    var isEditing: Bool { field.currentEditor() != nil }

    /// Shows `value` unless the user is typing in the box.
    func setValueIfIdle(_ value: String) {
        if !isEditing && field.stringValue != value { field.stringValue = value }
    }

    private var chevronRect: NSRect {
        mirrored(NSRect(x: bounds.width - Self.chevronWidth, y: 0, width: Self.chevronWidth, height: bounds.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        WordTheme.fieldBackground.setFill()
        r.fill()
        let editing = isEditing
        (editing ? WordTheme.accentBlue : (hovering && isEnabled ? WordTheme.fieldBorderHover : WordTheme.fieldBorder)).setStroke()
        let p = NSBezierPath(rect: r)
        p.lineWidth = 1
        p.stroke()
        let c = chevronRect
        if hovering && isEnabled {
            WordTheme.hover.setFill()
            c.insetBy(dx: 1, dy: 1).fill()
        }
        let color = WordTheme.resolved(WordTheme.controlText).withAlphaComponent(isEnabled ? 1 : 0.4)
        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: c.midX - 3, y: c.midY - 1))
        tri.line(to: NSPoint(x: c.midX + 3, y: c.midY - 1))
        tri.line(to: NSPoint(x: c.midX, y: c.midY + 2.3))
        tri.close()
        color.setFill()
        tri.fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        if let tip, isEnabled { RibbonToolTip.shared.schedule(for: self, tip: tip) }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        RibbonToolTip.shared.hide(for: self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { RibbonToolTip.shared.hide(for: self) }
    }

    override func mouseDown(with event: NSEvent) {
        RibbonToolTip.shared.hide(for: self)
        guard isEnabled else { return }
        let p = convert(event.locationInWindow, from: nil)
        if chevronRect.contains(p) {
            showMenu()
        } else {
            window?.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
        }
    }

    func showMenu() {
        guard let menu = menuProvider?() else { return }
        menu.userInterfaceLayoutDirection = userInterfaceLayoutDirection
        menu.minimumWidth = bounds.width
        menu.popUp(positioning: nil, at: NSPoint(x: isRTLLayout ? bounds.width : 0, y: bounds.height + 1), in: self)
    }

    @objc private func commit(_ sender: Any?) {
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        onCommit?(value)
    }

    // MARK: NSTextFieldDelegate

    func controlTextDidBeginEditing(_ obj: Notification) {
        lastTyped = field.stringValue
        needsDisplay = true
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        let typed = editor.string
        defer { lastTyped = typed }
        guard let completion, !editor.hasMarkedText(),
              (typed as NSString).length > (lastTyped as NSString).length,
              editor.selectedRange().location == (typed as NSString).length,
              let match = completion(typed) else { return }
        let typedLength = (typed as NSString).length
        let full = match as NSString
        guard full.length > typedLength, match.lowercased().hasPrefix(typed.lowercased()) else { return }
        editor.string = typed + full.substring(from: typedLength)
        editor.setSelectedRange(NSRange(location: typedLength, length: full.length - typedLength))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            // Esc: give up and go back to the document (the next refresh shows the real value).
            if let wc = window?.windowController as? DocumentWindowController {
                wc.focusEditor()
                wc.refreshFormatting()
            }
            return true
        }
        if selector == #selector(NSResponder.moveDown(_:)) {
            showMenu()
            return true
        }
        return false
    }
}

// MARK: - Labelled number field with a stepper (Layout ▸ Paragraph)

final class RibbonSpinField: NSView, NSTextFieldDelegate {
    enum Kind { case indent, spacing }

    let kind: Kind
    var onCommit: ((CGFloat) -> Void)?
    /// Word's limit for indents and paragraph spacing (22 in), the Paragraph dialog's too.
    static let maxPoints: CGFloat = 1584
    /// A tighter limit for the value being applied (an indent leaves room for text, as on the ruler).
    var limit: (() -> CGFloat)?
    var isEnabled = true {
        didSet {
            guard oldValue != isEnabled else { return }
            field.isEnabled = isEnabled
            stepper.isEnabled = isEnabled
            iconView.alphaValue = isEnabled ? 1 : 0.4
            titleLabel.textColor = isEnabled ? WordTheme.controlText : .disabledControlTextColor
        }
    }

    private let titleLabel: NSTextField
    private let field = ChromeTextField()
    private let stepper = NSStepper()
    private let iconView: RibbonIconView
    private var points: CGFloat = 0
    private let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 2
        f.usesGroupingSeparator = false
        return f
    }()

    init(kind: Kind, title: String, icon: RibbonIcon, tip: String) {
        self.kind = kind
        titleLabel = NSTextField(labelWithString: title)
        iconView = RibbonIconView(icon: icon)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = RibbonMetrics.smallLabelFont
        titleLabel.textColor = WordTheme.controlText
        field.font = WordTheme.font(11.5)
        field.controlSize = .small
        field.alignment = .natural
        field.delegate = self
        field.target = self
        field.action = #selector(fieldCommitted(_:))
        field.setAccessibilityLabel(tip)
        field.toolTip = tip
        stepper.controlSize = .small
        stepper.minValue = 0
        stepper.maxValue = Double(Self.maxPoints)
        stepper.valueWraps = false
        stepper.autorepeat = true
        stepper.target = self
        stepper.action = #selector(stepped(_:))
        stepper.setAccessibilityLabel(tip)

        let stack = NSStackView(views: [iconView, titleLabel, field, stepper])
        stack.orientation = .horizontal
        stack.spacing = 3
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setCustomSpacing(6, after: titleLabel)
        stack.setCustomSpacing(1, after: field)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.widthAnchor.constraint(equalToConstant: 64),
            heightAnchor.constraint(equalToConstant: RibbonMetrics.smallHeight),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Width of the title column, so the fields of a group line up.
    func alignTitle(width: CGFloat) {
        titleLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: width).isActive = true
    }
    var titleWidth: CGFloat { titleLabel.intrinsicContentSize.width }

    private var unit: MeasurementUnit {
        switch kind {
        case .spacing: return .points
        case .indent: return KtavSettings.shared.units == .inches ? .inches : .centimeters
        }
    }

    private var unitSymbol: String {
        switch unit {
        case .points: return L("pt")
        case .inches: return L("in")
        case .centimeters: return L("cm")
        }
    }

    /// Indents step by 0.1 cm / 0.1 in, spacing by 6 pt (as in Word).
    private var stepInUnit: Double {
        switch unit {
        case .points: return 6
        case .inches: return 0.1
        case .centimeters: return 0.1
        }
    }

    func setPoints(_ value: CGFloat) {
        guard field.currentEditor() == nil else { return }
        points = value
        let v = unit.fromPoints(Double(value))
        let text = (formatter.string(from: NSNumber(value: v)) ?? String(v)) + " " + unitSymbol
        if field.stringValue != text { field.stringValue = text }
        stepper.increment = stepInUnit
        stepper.maxValue = unit.fromPoints(Double(Self.maxPoints))
        stepper.doubleValue = v
    }

    private func parse(_ s: String) -> Double? {
        var cleaned = ""
        var seenDigit = false
        for ch in s {
            if ch.isNumber && ch.isASCII { cleaned.append(ch); seenDigit = true }
            else if (ch == "." || ch == ",") && !cleaned.contains(".") { cleaned.append(".") }
            else if ch == "-" && !seenDigit && cleaned.isEmpty { cleaned.append(ch) }
            else if seenDigit && !ch.isWhitespace { break }
        }
        return Double(cleaned)
    }

    /// Applies a value given in the field's unit, within the limits.
    private func commit(_ value: Double) {
        let pts = CGFloat(unit.toPoints(max(0, value)))
        onCommit?(max(0, min(pts, Self.maxPoints, limit?() ?? Self.maxPoints)))
    }

    @objc private func fieldCommitted(_ sender: Any?) {
        guard let v = parse(field.stringValue) else { setPoints(points); return }
        commit(v)
    }

    @objc private func stepped(_ sender: NSStepper) {
        var v = sender.doubleValue
        // Text typed but not committed yet is the value the user sees: step from it (the stepper
        // still holds the value from before the typing).
        if let editor = field.currentEditor(), let typed = parse(editor.string) {
            v = typed + (sender.doubleValue > unit.fromPoints(Double(points)) ? stepInUnit : -stepInUnit)
        }
        commit((v / stepInUnit).rounded() * stepInUnit)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            if let wc = window?.windowController as? DocumentWindowController {
                wc.focusEditor()
                wc.refreshFormatting()
            }
            return true
        }
        if selector == #selector(NSResponder.moveUp(_:)) || selector == #selector(NSResponder.moveDown(_:)) {
            let base = parse(field.stringValue) ?? unit.fromPoints(Double(points))
            let next = base + (selector == #selector(NSResponder.moveUp(_:)) ? stepInUnit : -stepInUnit)
            commit(next)
            // The command went to the document, which took the keyboard: back to the field, so the
            // next arrow steps again.
            if !field.isHiddenOrHasHiddenAncestor { window?.makeFirstResponder(field) }
            return true
        }
        return false
    }
}

/// Draws a ribbon icon (for labels and fields).
final class RibbonIconView: NSView {
    var icon: RibbonIcon { didSet { needsDisplay = true } }

    init(icon: RibbonIcon) {
        self.icon = icon
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 16, height: 16) }

    override func draw(_ dirtyRect: NSRect) {
        icon.draw(in: bounds, colors: .ribbon(), rtl: isRTLLayout)
    }
}

/// A small heading inside a ribbon group ("Indent", "Spacing").
func ribbonCaption(_ text: String) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = WordTheme.font(11, .semibold)
    l.textColor = WordTheme.groupLabel
    l.translatesAutoresizingMaskIntoConstraints = false
    return l
}
