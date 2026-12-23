import AppKit

/// The look of some text, saved in a slot (Format ▸ Styles ▸ Save / Apply Character Style) and
/// usable in every document. Only visual attributes: links, notes, fields, lists, pictures and
/// paragraph formatting belong to the text the look is applied to.
struct SavedCharacterStyle {

    /// Attributes stored as they are, with the class each value must have.
    private static let visualKeys: [(key: NSAttributedString.Key, cls: AnyClass)] = [
        (.font, NSFont.self), (.foregroundColor, NSColor.self), (.backgroundColor, NSColor.self),
        (.underlineStyle, NSNumber.self), (.underlineColor, NSColor.self),
        (.strikethroughStyle, NSNumber.self), (.strikethroughColor, NSColor.self),
        (.superscript, NSNumber.self), (.baselineOffset, NSNumber.self), (.kern, NSNumber.self),
        (.obliqueness, NSNumber.self), (.expansion, NSNumber.self),
        (.strokeWidth, NSNumber.self), (.strokeColor, NSColor.self), (.shadow, NSShadow.self),
    ]

    private static let extrasKey = "KtavRunExtras", aliasKey = "KtavFontAlias"

    private var attributes: [NSAttributedString.Key: Any] = [:]
    private var extras: KtavRunExtras?
    private var alias: KtavFontAlias?

    /// The look of text with these attributes.
    init(_ source: [NSAttributedString.Key: Any]) {
        for (key, cls): (NSAttributedString.Key, AnyClass) in Self.visualKeys {
            guard let value = source[key] as? NSObject, value.isKind(of: cls) else { continue }
            if let color = value as? NSColor, color.type == .pattern { continue }
            attributes[key] = value
        }
        if attributes[.font] == nil { attributes[.font] = TextDefaults.bodyFont() }
        extras = source[.ktavRunExtras] as? KtavRunExtras
        alias = source[.ktavFontAlias] as? KtavFontAlias
    }

    // MARK: Storage

    /// A securely coded property list of fonts, colours, numbers and strings. The plain attributes
    /// are stored as Ktav 1.0 did, so its saved styles can be used too.
    func archived() throws -> Data {
        var values: [String: Any] = [:]
        for (key, value) in attributes { values[key.rawValue] = value }
        if extras?.smallCaps == true, let font = attributes[.font] as? NSFont {
            // The small-caps feature doesn't survive archiving: the plain font, made small caps again when read.
            values[NSAttributedString.Key.font.rawValue] = NSFont(name: font.fontName, size: font.pointSize) ?? font
        }
        if let extras {
            var stored: [String: Any] = [
                "allCaps": extras.allCaps, "smallCaps": extras.smallCaps, "doubleStrikethrough": extras.doubleStrikethrough,
            ]
            stored["scriptNominalSize"] = extras.scriptNominalSize
            stored["shadingHex"] = extras.shadingHex
            values[Self.extrasKey] = stored
        }
        if let alias { values[Self.aliasKey] = ["original": alias.original, "substitute": alias.substitute] }
        return try NSKeyedArchiver.archivedData(withRootObject: values, requiringSecureCoding: true)
    }

    /// Nil when the data isn't a saved style.
    init?(archived data: Data) {
        let classes: [AnyClass] = [NSDictionary.self, NSString.self, NSNumber.self, NSFont.self, NSColor.self, NSShadow.self]
        guard let values = (try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: data)) as? [String: Any],
              values[NSAttributedString.Key.font.rawValue] is NSFont else { return nil }
        for (key, cls): (NSAttributedString.Key, AnyClass) in Self.visualKeys {
            if let value = values[key.rawValue] as? NSObject, value.isKind(of: cls) { attributes[key] = value }
        }
        if let stored = values[Self.extrasKey] as? [String: Any] {
            let e = KtavRunExtras(allCaps: stored["allCaps"] as? Bool ?? false, smallCaps: stored["smallCaps"] as? Bool ?? false,
                                  doubleStrikethrough: stored["doubleStrikethrough"] as? Bool ?? false,
                                  scriptNominalSize: stored["scriptNominalSize"] as? Double,
                                  shadingHex: stored["shadingHex"] as? String)
            extras = e.isEmpty ? nil : e
            if e.smallCaps, let font = attributes[.font] as? NSFont { attributes[.font] = AttributeMapping.smallCapsFont(font) }
        }
        if let stored = values[Self.aliasKey] as? [String: String], let original = stored["original"],
           let substitute = stored["substitute"] {
            alias = KtavFontAlias(original: original, substitute: substitute)
        }
    }

    // MARK: Applying

    /// Gives a run this look instead of its own. Pictures and note marks stay as they are.
    func apply(to attrs: inout [NSAttributedString.Key: Any]) {
        guard attrs[.attachment] == nil, attrs[.ktavNote] == nil else { return }
        for (key, _) in Self.visualKeys { attrs[key] = attributes[key] }
        attrs[.ktavFontAlias] = alias
        // Hidden text stays hidden. No separate complex-script font: Hebrew text would be saved
        // (and opened again) in that one instead of the font shown.
        let hidden = (attrs[.ktavRunExtras] as? KtavRunExtras)?.hidden ?? false
        attrs[.ktavRunExtras] = (extras ?? KtavRunExtras()).with(hidden: hidden, csFontFamily: .some(nil), csFontSize: .some(nil))
        // The look replaces that of a Word character style; a link keeps its own (Hyperlink).
        if attrs[.link] == nil { attrs[.ktavCharacterStyle] = nil }
    }
}

extension EditorTextView {

    /// Where the saved styles are kept (tests use their own).
    static var characterStyleDefaults: UserDefaults = .standard

    private static func characterStyleKey(_ slot: Int) -> String { "KtavCharacterStyle.\(slot)" }

    static func savedCharacterStyle(slot: Int) -> SavedCharacterStyle? {
        characterStyleDefaults.data(forKey: characterStyleKey(slot)).flatMap { SavedCharacterStyle(archived: $0) }
    }

    /// Saves the look of the selection's first text (or of the text to be typed) in the slot given
    /// by the sender's tag.
    @objc func saveCharacterStyle(_ sender: Any?) {
        var source = selectionCharacterAttributes
        let selection = clamped(selectedRange())
        if selection.length > 0, let storage = textStorage {
            storage.enumerateAttributes(in: selection, options: []) { attrs, _, stop in
                // Not that of a picture or a note mark (always superscript).
                guard attrs[.attachment] == nil, attrs[.ktavNote] == nil else { return }
                source = attrs
                stop.pointee = true
            }
        }
        do {
            let data = try SavedCharacterStyle(source).archived()
            Self.characterStyleDefaults.set(data, forKey: Self.characterStyleKey(Self.tag(of: sender)))
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Gives the selection (and the text typed next) the look saved in the slot given by the
    /// sender's tag. Named apart from `applyCharacterStyle(_: DocStyle)`, Word's character styles.
    @objc(applyCharacterStyle:) func applySavedCharacterStyle(_ sender: Any?) {
        guard isEditable, let style = Self.savedCharacterStyle(slot: Self.tag(of: sender)) else { return }
        breakUndoCoalescing()
        changeRuns(actionName: L("Apply Character Style")) { style.apply(to: &$0) }
    }
}
