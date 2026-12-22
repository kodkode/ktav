import AppKit

extension EditorTextView {
    // Save only visual attributes. Links, notes and paragraph structure belong to the destination.
    private static let styleKeys: [NSAttributedString.Key] = [
        .font, .foregroundColor, .backgroundColor, .underlineStyle, .strikethroughStyle
    ]

    @objc func saveCharacterStyle(_ sender: NSMenuItem) {
        var values: [String: Any] = [:]
        for key in Self.styleKeys { values[key.rawValue] = attributeAtSelection(key) }
        values[NSAttributedString.Key.font.rawValue] = currentFont
        do {
            let data = try NSKeyedArchiver.archivedData(withRootObject: values, requiringSecureCoding: true)
            UserDefaults.standard.set(data, forKey: "KtavCharacterStyle.\(sender.tag)")
        } catch { NSApp.presentError(error) }
    }

    func savedStyle(_ slot: Int) -> [String: Any]? {
        guard let data = UserDefaults.standard.data(forKey: "KtavCharacterStyle.\(slot)") else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [NSDictionary.self, NSString.self, NSFont.self, NSColor.self, NSNumber.self],
            from: data) as? [String: Any]
    }

    @objc func applyCharacterStyle(_ sender: NSMenuItem) {
        guard isEditable, let storage = textStorage, let values = savedStyle(sender.tag) else { return }
        let ranges = (rangesForUserCharacterAttributeChange ?? []).filter { $0.rangeValue.length > 0 }
        if !ranges.isEmpty {
            guard shouldChangeText(inRanges: ranges, replacementStrings: nil) else { return }
            storage.beginEditing()
            for range in ranges {
                for key in Self.styleKeys {
                    if let value = values[key.rawValue] {
                        storage.addAttribute(key, value: value, range: range.rangeValue)
                    } else {
                        storage.removeAttribute(key, range: range.rangeValue)
                    }
                }
            }
            storage.endEditing()
            didChangeText()
            undoManager?.setActionName(L("Apply Character Style"))
        }
        var attributes = typingAttributes
        for key in Self.styleKeys { attributes[key] = values[key.rawValue] }
        typingAttributes = attributes
    }

    var selectedPicture: NSRange? {
        let range = selectedRange()
        guard range.length == 1, selectedRanges.count == 1, let storage = textStorage,
              NSMaxRange(range) <= storage.length,
              storage.mutableString.character(at: range.location) == 0xfffc,
              storage.attribute(.attachment, at: range.location, effectiveRange: nil) is NSTextAttachment,
              currentParagraphStyle.textBlocks.isEmpty, currentParagraphStyle.textLists.isEmpty else { return nil }
        return range
    }

    /// Place the selected inline picture on its own line without realigning adjacent prose.
    @objc func positionImage(_ sender: NSMenuItem) {
        let positions: [NSTextAlignment] = [.left, .center, .right]
        guard isEditable, let storage = textStorage, let range = selectedPicture,
              positions.indices.contains(sender.tag) else { return }
        let paragraph = storage.mutableString.paragraphRange(for: range)
        let end = NSMaxRange(range)
        let before = range.location > paragraph.location
        let after = end < NSMaxRange(paragraph) && ![10, 13, 0x2029].contains(storage.mutableString.character(at: end))
        let original = currentParagraphStyle
        let aligned = original.mutableCopy() as! NSMutableParagraphStyle
        aligned.alignment = positions[sender.tag]
        let output = NSMutableAttributedString()
        if before { output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: original])) }
        let offset = output.length
        output.append(storage.attributedSubstring(from: range))
        if after { output.append(NSAttributedString(string: "\n")) }
        output.addAttribute(.paragraphStyle, value: aligned, range: NSRange(location: offset, length: output.length - offset))
        insertText(output, replacementRange: range)
        if storage.length >= range.location + offset + 1 {
            setSelectedRange(NSRange(location: range.location + offset, length: 1))
        }
        undoManager?.setActionName(L("Position Image"))
    }
}
