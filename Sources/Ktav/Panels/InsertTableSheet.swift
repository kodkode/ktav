import AppKit

/// Insert ▸ Table: choose rows and columns.
final class InsertTableSheet: SheetController, NSTextFieldDelegate {
    private let completion: (Int, Int) -> Void
    private let rowsField = NSTextField(string: "3")
    private let columnsField = NSTextField(string: "3")
    private let rowsStepper = NSStepper()
    private let columnsStepper = NSStepper()

    init(completion: @escaping (Int, Int) -> Void) {
        self.completion = completion
        super.init()
        for (field, stepper) in [(rowsField, rowsStepper), (columnsField, columnsStepper)] {
            stepper.minValue = 1
            stepper.maxValue = 63
            stepper.integerValue = 3
            stepper.valueWraps = false
            stepper.target = self
            stepper.action = #selector(stepped(_:))
            field.widthAnchor.constraint(equalToConstant: 50).isActive = true
            field.alignment = .right
            let nf = NumberFormatter()
            nf.minimum = 1
            nf.maximum = 63
            nf.allowsFloats = false
            field.formatter = nf
            field.delegate = self
        }
        let title = NSTextField(labelWithString: L("Insert Table"))
        title.font = .boldSystemFont(ofSize: 14)
        let grid = Self.grid([
            [Self.label(L("Rows:")), pair(rowsField, rowsStepper)],
            [Self.label(L("Columns:")), pair(columnsField, columnsStepper)],
        ])
        let hint = Self.label(L("Table ▸ Table Properties… changes borders, colours and cell sizes."))
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let content = NSStackView(views: [title, grid, hint])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        makePanel(content: content, okTitle: L("Insert"))
    }

    private func pair(_ a: NSView, _ b: NSView) -> NSView {
        let s = NSStackView(views: [a, b])
        s.orientation = .horizontal
        s.spacing = 4
        return s
    }

    @objc private func stepped(_ sender: NSStepper) {
        if sender === rowsStepper { rowsField.integerValue = sender.integerValue }
        else { columnsField.integerValue = sender.integerValue }
    }

    /// A typed number is where the stepper continues from.
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let text = field.currentEditor()?.string,
              let value = Int(text.trimmingCharacters(in: .whitespaces)) else { return }
        let stepper = field === rowsField ? rowsStepper : columnsStepper
        stepper.integerValue = max(Int(stepper.minValue), min(Int(stepper.maxValue), value))
    }

    override func commit() -> Bool {
        let r = rowsField.integerValue, c = columnsField.integerValue
        guard (1...63).contains(r), (1...63).contains(c) else { return false }
        // Run after the sheet closes so the editor regains focus first.
        DispatchQueue.main.async { self.completion(r, c) }
        return true
    }
}
