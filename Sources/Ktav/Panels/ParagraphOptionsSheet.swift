import AppKit

final class ParagraphOptionsSheet: SheetController {
    private let fields: [NSTextField]
    private weak var editor: EditorTextView?

    init(editor: EditorTextView) {
        self.editor = editor
        let ps = editor.currentParagraphStyle
        fields = [ps.paragraphSpacingBefore, ps.paragraphSpacing, ps.lineHeightMultiple > 0 ? ps.lineHeightMultiple : 1,
                  max(0, ps.firstLineHeadIndent - ps.headIndent), max(0, ps.headIndent - ps.firstLineHeadIndent)]
            .map { SheetController.numberField(Double($0)) }
        super.init()
        let title = Self.label(L("Paragraph Options…"))
        title.font = .boldSystemFont(ofSize: 14)
        let labels = [L("Space before (pt)"), L("Space after (pt)"), L("Line spacing (×)"),
                      L("First line (pt)"), L("Hanging indent (pt)")]
        for (label, field) in zip(labels, fields) { field.setAccessibilityLabel(label) }
        let grid = Self.grid(zip(labels, fields).map { [Self.label($0.0), $0.1] })
        let note = Self.label(L("Use either a first-line or a hanging indent."))
        note.textColor = .secondaryLabelColor
        let content = NSStackView(views: [title, grid, note])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        makePanel(content: content)
    }

    override func commit() -> Bool {
        guard let editor, panel.makeFirstResponder(nil) else { return false }
        let v = fields.map { CGFloat($0.doubleValue) }
        guard v.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 720 }),
              (0.5...10).contains(v[2]), v[3] == 0 || v[4] == 0,
              max(v[3], v[4]) < (editor.textContainer?.size.width ?? 450) - 12 else { return false }
        DispatchQueue.main.async { [weak editor] in
            editor?.applyParagraphOptions(before: v[0], after: v[1], multiple: v[2], first: v[3], hanging: v[4])
        }
        return true
    }
}

extension EditorTextView {
    @objc func paragraphOptions(_ sender: Any?) {
        guard let window else { return }
        ParagraphOptionsSheet(editor: self).present(on: window)
    }

    func applyParagraphOptions(before: CGFloat, after: CGFloat, multiple: CGFloat, first: CGFloat, hanging: CGFloat) {
        breakUndoCoalescing()
        modifyParagraphStyle(actionName: L("Paragraph Options…")) { ps in
            ps.paragraphSpacingBefore = before
            ps.paragraphSpacing = after
            ps.lineHeightMultiple = multiple
            ps.minimumLineHeight = 0
            ps.maximumLineHeight = 0
            ps.lineSpacing = 0
            // List indents encode the numbering depth. Keep them intact when
            // applying spacing across a selection that includes list paragraphs.
            guard ps.textLists.isEmpty else { return }
            if ps.headIndent > ps.firstLineHeadIndent, ps.tabStops.count == 2,
               ps.tabStops.last?.location == ps.headIndent, ps.headIndent - ps.firstLineHeadIndent == 36 { return }
            let base = min(ps.firstLineHeadIndent, ps.headIndent)
            ps.headIndent = base + hanging
            ps.firstLineHeadIndent = base + first
        }
        breakUndoCoalescing()
    }
}
