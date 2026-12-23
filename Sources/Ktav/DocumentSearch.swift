import AppKit
import KtavCore

/// Search and replace over the body text (the navigation sidebar's Find section, and the quotes of
/// review comments).
enum DocumentSearch {

    /// Non-overlapping matches in document order. `whole` treats the Hebrew geresh, gershayim and
    /// maqaf as word characters, so "שלום" is not found in "שלום־בית" and "צה" not in "צה״ל".
    /// A note's number is never part of a word. `skippingNotes` leaves out matches that touch one:
    /// they can't be replaced.
    static func matches(_ query: String, in text: NSAttributedString, matchCase: Bool, whole: Bool, skippingNotes: Bool = false) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let ns = text.string as NSString
        let options: NSString.CompareOptions = matchCase ? [] : [.caseInsensitive]
        var ranges: [NSRange] = []
        var start = 0
        func word(at i: Int) -> Bool {
            guard i >= 0, i < ns.length, text.attribute(.ktavNote, at: i, effectiveRange: nil) == nil else { return false }
            let cluster = ns.substring(with: ns.rangeOfComposedCharacterSequence(at: i))
            return cluster.contains { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "׳" || $0 == "״" || $0 == "־" }
        }
        while start < ns.length {
            let r = ns.range(of: query, options: options, range: NSRange(location: start, length: ns.length - start))
            guard r.location != NSNotFound, r.length > 0 else { break }
            start = NSMaxRange(r)
            if whole && (word(at: r.location - 1) || word(at: start)) { continue }
            // Never a part of a character (a letter without its niqqud, half an emoji).
            guard ns.rangeOfComposedCharacterSequences(for: r) == r else { continue }
            if skippingNotes, containsNote(text, in: r) { continue }
            ranges.append(r)
        }
        return ranges
    }

    private static func containsNote(_ text: NSAttributedString, in range: NSRange) -> Bool {
        var found = false
        text.enumerateAttribute(.ktavNote, in: range) { note, _, stop in
            if note != nil { found = true; stop.pointee = true }
        }
        return found
    }

    /// Replaces every range (sorted, not overlapping) as one undoable edit; each replacement takes
    /// the formatting of the text it replaces. Refuses, changing nothing, when a range holds
    /// something that isn't plain text: a note's mark, a computed page number, a picture, or a
    /// paragraph or page break.
    @discardableResult
    static func replace(_ ranges: [NSRange], with replacement: String, in editor: EditorTextView) -> Bool {
        guard let storage = editor.textStorage, editor.isEditable, !ranges.isEmpty else { return false }
        var end = 0
        for r in ranges {
            guard r.location >= end, r.length > 0, NSMaxRange(r) <= storage.length else { return false }
            end = NSMaxRange(r)
            let value = storage.mutableString.substring(with: r)
            guard value.rangeOfCharacter(from: .newlines) == nil, !value.contains("\u{FFFC}"),
                  !value.contains("\u{C}") else { return false }
            for key in [NSAttributedString.Key.ktavNote, .ktavField] {
                var protected = false
                storage.enumerateAttribute(key, in: r) { found, _, stop in
                    if found != nil { protected = true; stop.pointee = true }
                }
                if protected { return false }
            }
        }
        editor.breakUndoCoalescing()
        guard editor.shouldChangeText(inRanges: ranges.map { NSValue(range: $0) },
                                      replacementStrings: Array(repeating: replacement, count: ranges.count)) else { return false }
        storage.beginEditing()
        for r in ranges.reversed() {
            let attrs = storage.attributes(at: r.location, effectiveRange: nil)
            storage.replaceCharacters(in: r, with: NSAttributedString(string: replacement, attributes: attrs))
        }
        storage.endEditing()
        editor.didChangeText()
        editor.setSelectedRange(NSRange(location: ranges[0].location, length: replacement.utf16.count))
        editor.undoManager?.setActionName(L("Replace"))
        editor.breakUndoCoalescing()
        return true
    }
}
