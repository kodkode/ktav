import AppKit
import KtavCore

/// Paints the Word-blue band behind the transparent title bar and the tab row. The title-bar
/// controls themselves are toolbar items (`TitleBarController`), so clicks, window dragging and
/// double-click-to-zoom are handled natively by the window.
final class ChromeBandView: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        WordTheme.band.setFill()
        dirtyRect.fill()
    }

    // Empty band areas move the window, like a title bar.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            RibbonTabBar.performTitleBarDoubleClick(window)
        } else {
            window?.performDrag(with: event)
        }
    }
}

/// The window's toolbar (unified compact style, in the title bar): Quick Access Toolbar after
/// the traffic lights, the document title in the centre and the search box on the trailing side.
final class TitleBarController: NSObject, NSToolbarDelegate {
    private weak var controller: DocumentWindowController?
    let toolbar: NSToolbar
    let quickAccess: QuickAccessToolbarView
    let titleView = TitleTextView()
    let searchBox: TitleSearchBox

    private static let qatID = NSToolbarItem.Identifier("KtavQuickAccess")
    private static let titleID = NSToolbarItem.Identifier("KtavTitle")
    private static let searchID = NSToolbarItem.Identifier("KtavSearch")

    init(controller: DocumentWindowController) {
        self.controller = controller
        quickAccess = QuickAccessToolbarView(controller: controller)
        searchBox = TitleSearchBox(controller: controller)
        toolbar = NSToolbar(identifier: "KtavTitleBar")
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        #if compiler(>=6.0)   // the macOS 15 SDK
        // Linked on macOS 15+, the title bar's context menu otherwise offers "Icon and Text" and
        // "Text Only", which show the custom views' labels or replace them with dead buttons.
        if #available(macOS 15.0, *) { toolbar.allowsDisplayModeCustomization = false }
        #endif
        toolbar.autosavesConfiguration = false
        toolbar.centeredItemIdentifiers = [Self.titleID]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.qatID, .flexibleSpace, Self.titleID, .flexibleSpace, Self.searchID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier {
        case Self.qatID:
            item.view = quickAccess
            item.label = L("Quick Access Toolbar")
        case Self.titleID:
            item.view = titleView
            item.label = L("Title")
        case Self.searchID:
            item.view = searchBox
            item.label = L("Search")
        default:
            return nil
        }
        item.isBordered = false
        return item
    }

    // MARK: Updates

    func setTitle(_ title: String, edited: Bool, saved: Bool) {
        var suffix = ""
        if edited { suffix = " — " + L("Edited") } else if saved { suffix = " — " + L("Saved") }
        titleView.setTitle(title, suffix: suffix)
    }

    func refresh() {
        quickAccess.refresh()
    }

    func themeChanged() {
        quickAccess.setNeedsDisplayRecursively()
        titleView.needsDisplay = true
        searchBox.themeChanged()
    }
}

// MARK: - Quick Access Toolbar

/// A white monochrome icon button on the band (hover: a lighter rounded rect).
final class BandButton: NSView {
    let icon: RibbonIcon
    var onClick: (() -> Void)?
    var isEnabled = true { didSet { if oldValue != isEnabled { needsDisplay = true } } }
    private var hovering = false { didSet { if oldValue != hovering { needsDisplay = true } } }
    private var pressed = false { didSet { if oldValue != pressed { needsDisplay = true } } }
    private var trackingArea: NSTrackingArea?

    init(icon: RibbonIcon, label: String) {
        self.icon = icon
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 24))
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 28, height: 24) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if isEnabled && (hovering || pressed) {
            (pressed ? WordTheme.bandPressed : WordTheme.bandHover).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        let r = NSRect(x: (bounds.width - 16) / 2, y: (bounds.height - 16) / 2, width: 16, height: 16)
        icon.draw(in: r, colors: .band(), rtl: isRTLLayout, alpha: isEnabled ? 1 : 0.45)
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
        guard isEnabled else { return }
        pressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let wasPressed = pressed
        pressed = false
        if inside && wasPressed && isEnabled { onClick?() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onClick?()
        return true
    }
}

/// Save, Undo, Redo and Print after the traffic lights.
final class QuickAccessToolbarView: NSView {
    private weak var controller: DocumentWindowController?
    private let save = BandButton(icon: Icons.save, label: L("Save"))
    private let undo = BandButton(icon: Icons.undo, label: L("Undo"))
    private let redo = BandButton(icon: Icons.redo, label: L("Redo"))
    private let print = BandButton(icon: Icons.print, label: L("Print"))

    init(controller: DocumentWindowController) {
        self.controller = controller
        super.init(frame: NSRect(x: 0, y: 0, width: 4 * 28 + 3 * 2, height: 24))
        translatesAutoresizingMaskIntoConstraints = false
        save.onClick = { [weak self] in self?.send("saveDocument:") }
        undo.onClick = { [weak self] in self?.send("undo:") }
        redo.onClick = { [weak self] in self?.send("redo:") }
        print.onClick = { [weak self] in self?.send("printDocument:") }
        save.toolTip = L("Save") + " (⌘S)"
        print.toolTip = L("Print") + " (⌘P)"
        let stack = NSStackView(views: [save, undo, redo, print])
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: 4 + 4 * 28 + 3 * 2, height: 24) }

    private func send(_ selector: String) {
        guard let controller else { return }
        controller.focusEditor()
        let sel = Selector(selector)
        NSApp.sendAction(sel, to: controller.resolveTarget(sel), from: self)
        controller.refreshAll()
    }

    /// Undo/Redo enabled state and tooltips ("Undo Typing (⌘Z)").
    func refresh() {
        let um = controller?.ktavDocument?.undoManager
        undo.isEnabled = um?.canUndo ?? false
        redo.isEnabled = um?.canRedo ?? false
        let undoTitle = um?.undoMenuItemTitle ?? L("Undo")
        let redoTitle = um?.redoMenuItemTitle ?? L("Redo")
        if undo.toolTip != undoTitle + " (⌘Z)" { undo.toolTip = undoTitle + " (⌘Z)" }
        if redo.toolTip != redoTitle + " (⇧⌘Z)" { redo.toolTip = redoTitle + " (⇧⌘Z)" }
    }
}

// MARK: - Title

/// The document title in the centre of the title bar. A plain, non-interactive view: clicks fall
/// through to the title bar (dragging, double-click to zoom).
final class TitleTextView: NSView {
    private var title = ""
    private var suffix = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setTitle(_ t: String, suffix s: String) {
        guard t != title || s != suffix else { return }
        title = t
        suffix = s
        setAccessibilityValue(t + s)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private var attributed: NSAttributedString {
        let a = NSMutableAttributedString(string: title, attributes: [
            .font: WordTheme.font(13, .medium), .foregroundColor: WordTheme.bandText,
        ])
        if !suffix.isEmpty {
            a.append(NSAttributedString(string: suffix, attributes: [
                .font: WordTheme.font(13), .foregroundColor: WordTheme.bandSecondaryText,
            ]))
        }
        return a
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: min(420, ceil(attributed.size().width) + 8), height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingMiddle
        let a = NSMutableAttributedString(attributedString: attributed)
        a.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: a.length))
        let h = a.size().height
        a.draw(in: NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h))
    }
}

// MARK: - Search box

/// A text field drawn on the band: white text, white caret.
final class BandTextField: ChromeTextField {
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let editor = currentEditor() as? NSTextView {
            editor.insertionPointColor = WordTheme.resolved(WordTheme.bandText)
        }
        return ok
    }

    // The window's field editor is shared with the ribbon's (white) boxes: restore the caret.
    override func textDidEndEditing(_ notification: Notification) {
        (notification.object as? NSTextView)?.insertionPointColor = .textColor
        super.textDidEndEditing(notification)
    }
}

/// Word's search box in the title bar: Enter finds the next match in the document (⇧Enter the
/// previous one), Esc returns to the document. ⌘F focuses it (`focusSearchField:`).
final class TitleSearchBox: NSView, NSTextFieldDelegate {
    private weak var controller: DocumentWindowController?
    let field = BandTextField()
    private static let width: CGFloat = 230

    init(controller: DocumentWindowController) {
        self.controller = controller
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 24))
        translatesAutoresizingMaskIntoConstraints = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = WordTheme.font(12.5)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        field.setAccessibilityLabel(L("Search in Document"))
        field.toolTip = L("Search in Document") + " (⌘F)"
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 26),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        themeChanged()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: Self.width, height: 24) }
    override var mouseDownCanMoveWindow: Bool { false }

    func themeChanged() {
        field.textColor = WordTheme.bandText
        field.placeholderAttributedString = NSAttributedString(string: L("Search"), attributes: [
            .font: WordTheme.font(12.5), .foregroundColor: WordTheme.searchPlaceholder,
        ])
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        WordTheme.searchFill.setFill()
        path.fill()
        let focused = field.currentEditor() != nil
        (focused ? WordTheme.bandText.withAlphaComponent(0.6) : WordTheme.searchBorder).setStroke()
        path.lineWidth = 1
        path.stroke()
        // Magnifying glass at the leading edge.
        let r = mirrored(NSRect(x: 7, y: (bounds.height - 14) / 2, width: 14, height: 14))
        let ink = WordTheme.resolved(WordTheme.searchPlaceholder)
        let circle = NSBezierPath(ovalIn: NSRect(x: r.minX + 1, y: r.minY + 1, width: 8.5, height: 8.5))
        circle.lineWidth = 1.4
        ink.setStroke()
        circle.stroke()
        let handle = NSBezierPath()
        handle.move(to: NSPoint(x: r.minX + 8.6, y: r.minY + 8.6))
        handle.line(to: NSPoint(x: r.minX + 12.6, y: r.minY + 12.6))
        handle.lineWidth = 1.6
        handle.lineCapStyle = .round
        handle.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
    }

    func focus() {
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    func controlTextDidBeginEditing(_ obj: Notification) { needsDisplay = true }
    func controlTextDidEndEditing(_ obj: Notification) { needsDisplay = true }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let backwards = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
            controller?.findInDocument(field.stringValue, backwards: backwards)
            return true
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            controller?.findInDocument(field.stringValue, backwards: false)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if field.stringValue.isEmpty {
                controller?.focusEditor()
            } else {
                field.stringValue = ""
            }
            return true
        default:
            return false
        }
    }
}
