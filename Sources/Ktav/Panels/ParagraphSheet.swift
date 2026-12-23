import AppKit
import KtavCore

/// The values of the Paragraph dialog. Lengths are in points; `lineAt` is in points for
/// At least / Exactly and in lines for Multiple.
struct ParagraphSettings: Equatable {
    enum Alignment: Int { case left, center, right, justified }
    enum Special: Int { case none, firstLine, hanging }
    enum LineRule: Int { case single, onePointFive, double, atLeast, exactly, multiple }

    var alignment: Alignment = .left
    var rightToLeft = false
    /// Indentation "Before text" (the start side), applied to all lines but a hanging first line.
    var startIndent: CGFloat = 0
    /// Indentation "After text" (the end side).
    var endIndent: CGFloat = 0
    var special: Special = .none
    var specialBy: CGFloat = 0
    var spaceBefore: CGFloat = 0
    var spaceAfter: CGFloat = 0
    var lineRule: LineRule = .single
    var lineAt: CGFloat = 1
    /// Don't add space between paragraphs of the same style.
    var contextualSpacing = false

    init() {}

    /// The settings of a paragraph. `rightToLeft` is the paragraph's resolved direction.
    init(style ps: NSParagraphStyle, rightToLeft: Bool, contextualSpacing: Bool, containerWidth: CGFloat) {
        self.rightToLeft = rightToLeft
        switch ps.alignment {
        case .center: alignment = .center
        case .justified: alignment = .justified
        case .left: alignment = .left
        case .right: alignment = .right
        default: alignment = rightToLeft ? .right : .left
        }
        startIndent = ps.headIndent
        if ps.tailIndent < 0 {
            endIndent = -ps.tailIndent
        } else if ps.tailIndent > 0 {
            endIndent = max(0, containerWidth - ps.tailIndent)
        }
        let firstLine = ps.firstLineHeadIndent - ps.headIndent
        if firstLine > 0.01 {
            special = .firstLine
            specialBy = firstLine
        } else if firstLine < -0.01 {
            special = .hanging
            specialBy = -firstLine
        }
        spaceBefore = ps.paragraphSpacingBefore
        spaceAfter = ps.paragraphSpacing
        if ps.minimumLineHeight > 0, ps.maximumLineHeight == ps.minimumLineHeight {
            lineRule = .exactly
            lineAt = ps.minimumLineHeight
        } else if ps.minimumLineHeight > 0 {
            lineRule = .atLeast
            lineAt = ps.minimumLineHeight
        } else {
            let m = ps.lineHeightMultiple > 0 ? ps.lineHeightMultiple : 1
            lineAt = m
            if abs(m - 1) < 0.005 { lineRule = .single }
            else if abs(m - 1.5) < 0.005 { lineRule = .onePointFive }
            else if abs(m - 2) < 0.005 { lineRule = .double }
            else { lineRule = .multiple }
        }
        self.contextualSpacing = contextualSpacing
    }
}

/// Home ▸ Paragraph ▸ Paragraph Settings: alignment, direction, indentation and spacing, like
/// Word's Paragraph dialog.
final class ParagraphSheet: SheetController {
    private let original: ParagraphSettings
    private let units: MeasurementUnit
    private let completion: (ParagraphSettings, ParagraphSettings) -> Void

    private var alignment: NSPopUpButton!
    private var direction: NSPopUpButton!
    private var before: NSTextField!
    private var after: NSTextField!
    private var special: NSPopUpButton!
    private var by: NSTextField!
    private var spaceBefore: NSTextField!
    private var spaceAfter: NSTextField!
    private var lineRule: NSPopUpButton!
    private var at: NSTextField!
    private var atUnit: NSTextField!
    private var contextual: NSButton!
    /// Field text as first shown: unchanged fields keep their exact value (no unit round trip).
    private var initialText: [ObjectIdentifier: String] = [:]

    /// - Parameter completion: called with the original and the new settings when OK is pressed.
    init(settings: ParagraphSettings, units: MeasurementUnit,
         completion: @escaping (ParagraphSettings, ParagraphSettings) -> Void) {
        original = settings
        self.units = units
        self.completion = completion
        super.init()

        let unit = L(units == .inches ? "inches" : (units == .centimeters ? "cm" : "pt"))
        alignment = Self.popup([L("Left"), L("Centered"), L("Right"), L("Justified")], selected: settings.alignment.rawValue)
        direction = Self.popup([L("Right to Left"), L("Left to Right")], selected: settings.rightToLeft ? 0 : 1)
        before = Self.numberField(units.fromPoints(Double(settings.startIndent)))
        after = Self.numberField(units.fromPoints(Double(settings.endIndent)))
        special = Self.popup([L("(none)"), L("First line"), L("Hanging")], selected: settings.special.rawValue)
        special.target = self
        special.action = #selector(specialChanged(_:))
        by = Self.numberField(settings.special == .none ? 0 : units.fromPoints(Double(settings.specialBy)))
        spaceBefore = Self.numberField(Double(settings.spaceBefore))
        spaceAfter = Self.numberField(Double(settings.spaceAfter))
        lineRule = Self.popup([L("Single"), L("1.5 lines"), L("Double"), L("At least"), L("Exactly"), L("Multiple")],
                              selected: settings.lineRule.rawValue)
        lineRule.target = self
        lineRule.action = #selector(lineRuleChanged(_:))
        at = Self.numberField(Double(settings.lineAt))
        atUnit = Self.label(settings.lineRule == .atLeast || settings.lineRule == .exactly ? L("pt") : L("lines"))
        contextual = NSButton(checkboxWithTitle: L("Don't add space between paragraphs of the same style"),
                              target: nil, action: nil)
        contextual.state = settings.contextualSpacing ? .on : .off
        for field in [before, after, by, spaceBefore, spaceAfter, at] {
            if let field { initialText[ObjectIdentifier(field)] = field.stringValue }
        }
        updateEnabledFields()

        let title = NSTextField(labelWithString: L("Paragraph"))
        title.font = .boldSystemFont(ofSize: 14)

        let general = Self.grid([
            [Self.label(L("Alignment:")), alignment],
            [Self.label(L("Direction:")), direction],
        ])
        let indentation = Self.grid([
            [Self.label(L("Before text:")), row(before, unit)],
            [Self.label(L("After text:")), row(after, unit)],
            [Self.label(L("Special:")), row(special, Self.label(L("By:")), by, Self.label(unit))],
        ])
        let spacing = Self.grid([
            [Self.label(L("Before:")), row(spaceBefore, L("pt"))],
            [Self.label(L("After:")), row(spaceAfter, L("pt"))],
            [Self.label(L("Line spacing:")), row(lineRule, Self.label(L("At:")), at, atUnit)],
        ])
        let content = NSStackView(views: [title,
                                          section(L("General")), general,
                                          section(L("Indentation")), indentation,
                                          section(L("Spacing")), spacing, contextual])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.setCustomSpacing(16, after: title)
        content.setCustomSpacing(16, after: general)
        content.setCustomSpacing(16, after: indentation)
        content.setCustomSpacing(12, after: spacing)
        makePanel(content: content)
    }

    private func section(_ title: String) -> NSTextField {
        let l = NSTextField(labelWithString: title)
        l.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return l
    }

    private func row(_ field: NSView, _ unit: String) -> NSView {
        row(field, Self.label(unit))
    }

    private func row(_ views: NSView...) -> NSView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 6
        return s
    }

    private var selectedLineRule: ParagraphSettings.LineRule {
        ParagraphSettings.LineRule(rawValue: lineRule.indexOfSelectedItem) ?? .single
    }

    private func updateEnabledFields() {
        by.isEnabled = special.indexOfSelectedItem > 0
        let rule = selectedLineRule
        at.isEnabled = rule == .atLeast || rule == .exactly || rule == .multiple
        atUnit.stringValue = rule == .atLeast || rule == .exactly ? L("pt") : L("lines")
    }

    @objc private func specialChanged(_ sender: Any?) {
        if special.indexOfSelectedItem > 0, by.doubleValue <= 0 {
            by.doubleValue = units.fromPoints(36)   // Word's default: 0.5 inch
        }
        updateEnabledFields()
    }

    @objc private func lineRuleChanged(_ sender: Any?) {
        switch selectedLineRule {
        case .single: at.doubleValue = 1
        case .onePointFive: at.doubleValue = 1.5
        case .double: at.doubleValue = 2
        case .atLeast, .exactly: if at.doubleValue < 6 { at.doubleValue = 12 }
        case .multiple: if at.doubleValue >= 6 || at.doubleValue <= 0 { at.doubleValue = 3 }
        }
        updateEnabledFields()
    }

    /// The field's value in points (lines for Multiple): the original value when not edited.
    private func value(_ field: NSTextField, original: CGFloat, scale: (Double) -> Double) -> CGFloat {
        if initialText[ObjectIdentifier(field)] == field.stringValue { return original }
        return CGFloat(scale(field.doubleValue))
    }

    override func commit() -> Bool {
        var s = original
        s.alignment = ParagraphSettings.Alignment(rawValue: alignment.indexOfSelectedItem) ?? original.alignment
        s.rightToLeft = direction.indexOfSelectedItem == 0
        let toPoints: (Double) -> Double = { [units] in units.toPoints($0) }
        s.startIndent = value(before, original: original.startIndent, scale: toPoints)
        s.endIndent = value(after, original: original.endIndent, scale: toPoints)
        s.special = ParagraphSettings.Special(rawValue: special.indexOfSelectedItem) ?? .none
        s.specialBy = s.special == .none ? 0 : value(by, original: original.specialBy, scale: toPoints)
        // A hanging indent needs room to hang in: the text starts at least that far in, as in Word.
        if s.special == .hanging, s.startIndent < s.specialBy { s.startIndent = s.specialBy }
        s.spaceBefore = value(spaceBefore, original: original.spaceBefore, scale: { $0 })
        s.spaceAfter = value(spaceAfter, original: original.spaceAfter, scale: { $0 })
        s.lineRule = selectedLineRule
        switch s.lineRule {
        case .single: s.lineAt = 1
        case .onePointFive: s.lineAt = 1.5
        case .double: s.lineAt = 2
        case .atLeast, .exactly, .multiple: s.lineAt = value(at, original: original.lineAt, scale: { $0 })
        }
        s.contextualSpacing = contextual.state == .on

        // Keep values sane (points).
        let maxIndent: CGFloat = 1584   // 22 inches, Word's limit
        guard (0...maxIndent).contains(s.startIndent), (0...maxIndent).contains(s.endIndent),
              (0...maxIndent).contains(s.specialBy), (0...1584).contains(s.spaceBefore), (0...1584).contains(s.spaceAfter)
        else { return false }
        switch s.lineRule {
        case .atLeast, .exactly: guard (0.7...1584).contains(s.lineAt) else { return false }
        case .multiple: guard (0.06...132).contains(s.lineAt) else { return false }
        default: break
        }
        let old = original
        DispatchQueue.main.async { [completion] in completion(old, s) }
        return true
    }
}
