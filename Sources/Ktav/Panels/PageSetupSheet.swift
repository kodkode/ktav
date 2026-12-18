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

    override func commit() -> Bool {
        let u = units
        let margins = PageMargins(top: u.toPoints(top.doubleValue), bottom: u.toPoints(bottom.doubleValue),
                                  left: u.toPoints(left.doubleValue), right: u.toPoints(right.doubleValue))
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
        guard g.width - g.margins.left - g.margins.right >= 72, g.height - g.margins.top - g.margins.bottom >= 72 else { return false }
        if g != original { apply(g) }
        return true
    }
}
