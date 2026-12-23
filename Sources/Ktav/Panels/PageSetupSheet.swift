import AppKit
import KtavCore

/// Layout ▸ Page Setup: paper size, orientation and margins.
final class PageSetupSheet: SheetController {
    private let original: PageGeometry
    private let units: MeasurementUnit
    private let apply: (PageGeometry) -> Void
    private var paper: NSPopUpButton!
    private var orientation: NSPopUpButton!
    private var top: NSTextField!, bottom: NSTextField!, left: NSTextField!, right: NSTextField!
    private var customSize: (width: Double, height: Double)?
    /// Margin text as first shown: an untouched field keeps the document's exact margin.
    private var initialText: [ObjectIdentifier: String] = [:]

    init(geometry: PageGeometry, units: MeasurementUnit, apply: @escaping (PageGeometry) -> Void) {
        original = geometry
        self.units = units
        self.apply = apply
        super.init()

        var paperTitles = PaperSize.allCases.map { $0.displayName }
        var selectedPaper = geometry.paper.flatMap { PaperSize.allCases.firstIndex(of: $0) } ?? -1
        if selectedPaper < 0 {
            customSize = (min(geometry.width, geometry.height), max(geometry.width, geometry.height))
            paperTitles.append(L("Custom (from document)"))
            selectedPaper = paperTitles.count - 1
        }
        paper = Self.popup(paperTitles, selected: selectedPaper)
        orientation = Self.popup([L("Portrait"), L("Landscape")], selected: geometry.orientation == .landscape ? 1 : 0)

        let u = units
        top = Self.numberField(u.fromPoints(geometry.margins.top))
        bottom = Self.numberField(u.fromPoints(geometry.margins.bottom))
        left = Self.numberField(u.fromPoints(geometry.margins.left))
        right = Self.numberField(u.fromPoints(geometry.margins.right))
        for field in [top, bottom, left, right] {
            if let field { initialText[ObjectIdentifier(field)] = field.stringValue }
        }
        let unit = L(u == .inches ? "inches" : (u == .centimeters ? "cm" : "pt"))

        let title = NSTextField(labelWithString: L("Page Setup"))
        title.font = .boldSystemFont(ofSize: 14)
        let grid = Self.grid([
            [Self.label(L("Paper size:")), paper],
            [Self.label(L("Orientation:")), orientation],
            [Self.label(L("Top margin:")), row(top, unit)],
            [Self.label(L("Bottom margin:")), row(bottom, unit)],
            [Self.label(L("Left margin:")), row(left, unit)],
            [Self.label(L("Right margin:")), row(right, unit)],
        ])
        let content = NSStackView(views: [title, grid])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        makePanel(content: content)
    }

    private func row(_ field: NSTextField, _ unit: String) -> NSView {
        let s = NSStackView(views: [field, Self.label(unit)])
        s.orientation = .horizontal
        s.spacing = 6
        return s
    }

    /// The least text area, each way, that a page keeps (~2.5 cm).
    static let minimumTextArea: Double = 72

    /// True when the margins are real margins (not negative) and leave the minimum text area.
    static func leavesTextArea(_ g: PageGeometry) -> Bool {
        let m = g.margins
        guard [m.top, m.bottom, m.left, m.right].allSatisfy({ $0.isFinite && $0 >= 0 }) else { return false }
        return g.width - m.left - m.right >= minimumTextArea && g.height - m.top - m.bottom >= minimumTextArea
    }

    /// `g` with the margins of a direction that leaves less than the minimum text area scaled down
    /// (both alike, to whole twips) until it has it: for commands that change the page without
    /// asking for margins (Layout ▸ Size, Orientation, Margins).
    static func fittingMargins(_ g: PageGeometry) -> PageGeometry {
        func fit(_ a: Double, _ b: Double, in length: Double) -> (Double, Double) {
            let a = a.isFinite ? max(0, a) : 0, b = b.isFinite ? max(0, b) : 0
            let room = max(0, length - minimumTextArea)
            guard a + b > room else { return (a, b) }
            let k = room / (a + b)
            return ((a * k * 20).rounded(.down) / 20, (b * k * 20).rounded(.down) / 20)
        }
        var out = g
        (out.margins.left, out.margins.right) = fit(g.margins.left, g.margins.right, in: g.width)
        (out.margins.top, out.margins.bottom) = fit(g.margins.top, g.margins.bottom, in: g.height)
        return out
    }

    /// A margin field's value in points: the document's own margin when the field wasn't touched,
    /// nil when its text — also text still being edited, which the field's own value would take
    /// as it is — isn't a number its formatter accepts (negative, not a number, empty).
    private func margin(in field: NSTextField, original: Double) -> Double? {
        let text = field.currentEditor()?.string ?? field.stringValue
        if text == initialText[ObjectIdentifier(field)] { return original }
        var object: AnyObject?
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, let formatter = field.formatter,
              formatter.getObjectValue(&object, for: text, errorDescription: nil),
              let value = (object as? NSNumber)?.doubleValue, value.isFinite else { return nil }
        return units.toPoints(value)
    }

    override func commit() -> Bool {
        guard let t = margin(in: top, original: original.margins.top),
              let b = margin(in: bottom, original: original.margins.bottom),
              let l = margin(in: left, original: original.margins.left),
              let r = margin(in: right, original: original.margins.right) else { return false }
        let margins = PageMargins(top: t, bottom: b, left: l, right: r)
        let o: PageOrientation = orientation.indexOfSelectedItem == 1 ? .landscape : .portrait
        var g: PageGeometry
        let idx = paper.indexOfSelectedItem
        if idx >= 0 && idx < PaperSize.allCases.count {
            g = PageGeometry(paper: PaperSize.allCases[idx], orientation: o, margins: margins)
        } else if let c = customSize {
            g = o == .portrait ? PageGeometry(width: c.width, height: c.height, margins: margins)
                               : PageGeometry(width: c.height, height: c.width, margins: margins)
        } else {
            g = original
            g.margins = margins
        }
        // Unchanged paper and orientation keep the document's exact size (e.g. Word's 595.3 × 841.9
        // for A4), and margins that didn't change keep their exact values, so pressing OK without
        // changes doesn't mark the document as edited.
        let originalPaperIndex = original.paper.flatMap { PaperSize.allCases.firstIndex(of: $0) } ?? (PaperSize.allCases.count)
        if idx == originalPaperIndex && o == original.orientation {
            g.width = original.width
            g.height = original.height
        }
        func keep(_ new: Double, _ old: Double) -> Double { abs(new - old) < 0.05 ? old : new }
        g.margins = PageMargins(top: keep(margins.top, original.margins.top),
                                bottom: keep(margins.bottom, original.margins.bottom),
                                left: keep(margins.left, original.margins.left),
                                right: keep(margins.right, original.margins.right))
        // Keep at least ~2.5 cm of text area in each direction.
        guard Self.leavesTextArea(g) else { return false }
        if g != original { apply(g) }
        return true
    }
}
