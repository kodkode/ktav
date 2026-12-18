import Foundation

/// Characters offered in Insert ▸ Special Characters.
public struct SpecialCharacter: Equatable, Sendable {
    public var value: String
    public var name: String          // English name (localised by the UI)
    public var isCombining: Bool     // niqqud marks are shown on a dotted circle
    public var display: String { isCombining ? "◌" + value : value }
}

public enum HebrewCharacters {
    public static let niqqud: [SpecialCharacter] = [
        ("\u{05B0}", "Sheva"), ("\u{05B1}", "Hataf Segol"), ("\u{05B2}", "Hataf Patah"),
        ("\u{05B3}", "Hataf Qamats"), ("\u{05B4}", "Hiriq"), ("\u{05B5}", "Tsere"),
        ("\u{05B6}", "Segol"), ("\u{05B7}", "Patah"), ("\u{05B8}", "Qamats"),
        ("\u{05B9}", "Holam"), ("\u{05BB}", "Qubuts"), ("\u{05BC}", "Dagesh / Shuruk"),
        ("\u{05C1}", "Shin Dot"), ("\u{05C2}", "Sin Dot"), ("\u{05BF}", "Rafe"),
    ].map { SpecialCharacter(value: $0.0, name: $0.1, isCombining: true) }

    public static let punctuation: [SpecialCharacter] = [
        ("\u{05BE}", "Maqaf"), ("\u{05F3}", "Geresh"), ("\u{05F4}", "Gershayim"),
        ("\u{20AA}", "New Shekel Sign"), ("\u{05C3}", "Sof Pasuq"), ("\u{05C0}", "Paseq"),
        ("\u{2013}", "En Dash"), ("\u{2014}", "Em Dash"), ("\u{2026}", "Ellipsis"),
        ("\u{201E}", "Low Double Quote"), ("\u{201D}", "Right Double Quote"),
        ("\u{00AB}", "Left Guillemet"), ("\u{00BB}", "Right Guillemet"),
        ("\u{00A0}", "No-Break Space"), ("\u{00B0}", "Degree"), ("\u{20AC}", "Euro"),
        ("\u{00A7}", "Section"), ("\u{00A9}", "Copyright"), ("\u{2122}", "Trademark"),
        ("\u{00D7}", "Multiplication"), ("\u{00F7}", "Division"), ("\u{2022}", "Bullet"),
    ].map { SpecialCharacter(value: $0.0, name: $0.1, isCombining: false) }

    /// Invisible direction marks – essential for fixing punctuation in mixed Hebrew/English text.
    public static let directionMarks: [SpecialCharacter] = [
        SpecialCharacter(value: "\u{200F}", name: "Right-to-Left Mark (RLM)", isCombining: false),
        SpecialCharacter(value: "\u{200E}", name: "Left-to-Right Mark (LRM)", isCombining: false),
    ]
}
