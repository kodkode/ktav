import AppKit
import KtavCore

/// Layout ▸ Header & Footer: header/footer text, page numbers, first-page option.
final class HeaderFooterSheet: SheetController {
    private let apply: (HeaderFooterSettings) -> Void
    private var settings: HeaderFooterSettings
    private let headerField = NSTextField(string: "")
    private let footerField = NSTextField(string: "")
    private var headerAlign: NSPopUpButton!
    private var footerAlign: NSPopUpButton!
    private var position: NSPopUpButton!
    private let format = NSComboBox()
    private var firstPage: NSButton!
    private var startAt: NSTextField!

    static let positions: [PageNumberPosition] = [.none, .footerCenter, .footerLeft, .footerRight, .headerCenter, .headerLeft, .headerRight]

    init(settings: HeaderFooterSettings, apply: @escaping (HeaderFooterSettings) -> Void) {
        self.settings = settings
        self.apply = apply
        super.init()

        let aligns = [L("Left"), L("Center"), L("Right")]
        headerField.stringValue = settings.headerText
        footerField.stringValue = settings.footerText
        for f in [headerField, footerField] {
            f.placeholderString = L("Text (optional)")
            f.widthAnchor.constraint(equalToConstant: 260).isActive = true
            f.baseWritingDirection = .natural
        }
        headerAlign = Self.popup(aligns, selected: settings.headerAlignment)
        footerAlign = Self.popup(aligns, selected: settings.footerAlignment)

        let positionTitles = [L("No page numbers"), L("Bottom, center"), L("Bottom, left"), L("Bottom, right"),
                              L("Top, center"), L("Top, left"), L("Top, right")]
        position = Self.popup(positionTitles, selected: Self.positions.firstIndex(of: settings.pageNumberPosition) ?? 0)

        format.addItems(withObjectValues: HeaderFooterSettings.formats)
        format.stringValue = settings.pageNumberFormat
        format.completes = false
        format.widthAnchor.constraint(equalToConstant: 200).isActive = true

        firstPage = NSButton(checkboxWithTitle: L("Different first page (no header or footer on page 1)"), target: nil, action: nil)
        firstPage.state = settings.differentFirstPage ? .on : .off
        startAt = Self.numberField(Double(settings.startNumber), width: 60)
        (startAt.formatter as? NumberFormatter)?.maximum = 32_767

        let hint = Self.label(L("Tip: write {page} for the page number and {pages} for the page count."))
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        // Rich headers (several lines, pictures, tables, mixed fonts) are edited on the page itself.
        let richHint = Self.label(L("To format a header or footer, double-click the top or bottom of a page."))
        richHint.textColor = .secondaryLabelColor
        richHint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let title = NSTextField(labelWithString: L("Header & Footer"))
        title.font = .boldSystemFont(ofSize: 14)
        let grid = Self.grid([
            [Self.label(L("Header:")), pair(headerField, headerAlign)],
            [Self.label(L("Footer:")), pair(footerField, footerAlign)],
            [Self.label(L("Page numbers:")), position],
            [Self.label(L("Number format:")), format],
            [Self.label(L("Start at:")), startAt],
            [NSView(), firstPage],
        ])
        let content = NSStackView(views: [title, grid, hint, richHint])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        makePanel(content: content)
    }

    private func pair(_ a: NSView, _ b: NSView) -> NSView {
        let s = NSStackView(views: [a, b])
        s.orientation = .horizontal
        s.spacing = 6
        return s
    }

    override func commit() -> Bool {
        var s = settings
        s.headerText = headerField.stringValue
        s.footerText = footerField.stringValue
        s.headerAlignment = max(0, headerAlign.indexOfSelectedItem)
        s.footerAlignment = max(0, footerAlign.indexOfSelectedItem)
        s.pageNumberPosition = Self.positions[max(0, position.indexOfSelectedItem)]
        let fmt = format.stringValue.trimmingCharacters(in: .whitespaces)
        s.pageNumberFormat = fmt.isEmpty ? "{page}" : fmt
        s.differentFirstPage = firstPage.state == .on
        // Int(Double) traps outside Int's range: clamp to Word's limit first.
        let start = startAt.doubleValue
        s.startNumber = start.isFinite ? Int(max(0, min(32_767, start.rounded()))) : 1
        apply(s)
        return true
    }
}
