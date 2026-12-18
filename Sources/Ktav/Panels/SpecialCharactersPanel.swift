import AppKit
import KtavCore

/// Floating palette for niqqud, Hebrew punctuation and invisible direction marks.
final class SpecialCharactersPanel: NSObject {
    static let shared = SpecialCharactersPanel()

    private var characters: [SpecialCharacter] = []
    private lazy var panel: NSPanel = buildPanel()

    func show() {
        panel.orderFront(nil)
    }

    private func buildPanel() -> NSPanel {
        let sections: [(String, [SpecialCharacter], Int)] = [
            (L("Niqqud (vowel points)"), HebrewCharacters.niqqud, 8),
            (L("Hebrew punctuation & symbols"), HebrewCharacters.punctuation, 8),
            (L("Direction marks (invisible)"), HebrewCharacters.directionMarks, 2),
        ]
        let outer = NSStackView()
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 10
        outer.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)

        for (title, chars, perRow) in sections {
            let label = NSTextField(labelWithString: title)
            label.font = .boldSystemFont(ofSize: 12)
            outer.addArrangedSubview(label)
            var rows: [[NSView]] = []
            var current: [NSView] = []
            for ch in chars {
                current.append(makeButton(ch, wide: perRow == 2))
                if current.count == perRow { rows.append(current); current = [] }
            }
            if !current.isEmpty {
                while current.count < perRow { current.append(NSView()) }
                rows.append(current)
            }
            let grid = NSGridView(views: rows)
            grid.rowSpacing = 4
            grid.columnSpacing = 4
            outer.addArrangedSubview(grid)
        }
        let hint = NSTextField(wrappingLabelWithString: L("Click a character to insert it. Niqqud marks attach to the letter before the cursor. Use RLM/LRM to fix punctuation in mixed Hebrew/English sentences."))
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = 360
        outer.addArrangedSubview(hint)

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 420),
                        styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
        p.title = L("Special Characters & Niqqud")
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = true
        p.contentView = outer
        p.center()
        return p
    }

    private func makeButton(_ ch: SpecialCharacter, wide: Bool) -> NSButton {
        let title = wide ? L(ch.name) : ch.display
        let b = NSButton(title: title, target: self, action: #selector(insert(_:)))
        b.bezelStyle = .texturedRounded
        if !wide {
            b.font = NSFont(name: "Arial Hebrew", size: 18) ?? .systemFont(ofSize: 18)
            b.widthAnchor.constraint(equalToConstant: 38).isActive = true
        }
        let code = ch.value.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
        b.toolTip = L(ch.name) + "  " + code
        b.tag = characters.count
        characters.append(ch)
        return b
    }

    @objc private func insert(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < characters.count else { return }
        let value = characters[sender.tag].value
        // Wherever the user is typing: the document, a field in a sheet, or the find bar.
        if let field = NSApp.keyWindow?.firstResponder as? NSTextView, field.isEditable {
            field.insertText(value, replacementRange: field.selectedRange())
            return
        }
        let window = NSApp.mainWindow
        var target = window?.firstResponder as? EditorTextView
        if target == nil, let wc = window?.windowController as? DocumentWindowController {
            target = wc.engine.activeTextView
            if let t = target { window?.makeFirstResponder(t) }
        }
        guard let tv = target else { NSSound.beep(); return }
        tv.insertText(value, replacementRange: tv.selectedRange())
    }
}
