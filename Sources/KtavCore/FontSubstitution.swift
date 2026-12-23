import Foundation

/// Font resolution with Hebrew-aware fallbacks.
///
/// Used when Ktav itself asks for a family (default font, styles) that may not be installed,
/// e.g. a Windows font such as David chosen on another computer. Free look-alikes from Google
/// Fonts are tried first, then fonts that ship with macOS.
public enum FontSubstitution {

    /// Lower-cased requested family → ordered candidates.
    static let table: [String: [String]] = [
        "david": ["David", "David Libre", "Frank Ruhl Libre", "New Peninim MT", "Times New Roman"],
        "david clm": ["David CLM", "David Libre", "New Peninim MT", "Times New Roman"],
        "frankruehl": ["Frank Ruhl Libre", "FrankRuehl", "New Peninim MT", "Times New Roman"],
        "frank ruehl": ["Frank Ruhl Libre", "New Peninim MT", "Times New Roman"],
        "frank ruehl clm": ["Frank Ruhl Libre", "New Peninim MT", "Times New Roman"],
        "narkisim": ["Narkisim", "Assistant", "Raanana", "Arial Hebrew"],
        "miriam": ["Miriam", "Miriam Libre", "Arial Hebrew", "Arial"],
        "miriam fixed": ["Miriam Fixed", "Miriam Mono CLM", "Courier New"],
        "gisha": ["Gisha", "Heebo", "Assistant", "Arial Hebrew", "Arial"],
        "levenim mt": ["Levenim MT", "Rubik", "Arial Hebrew"],
        "aharoni": ["Aharoni", "Secular One", "Arial Hebrew"],
        "guttman yad": ["Guttman Yad", "Corsiva Hebrew"],
        "rod": ["Rod", "Courier New"],
        "simple clm": ["Simple CLM", "Arial Hebrew", "Arial"],
        "segoe ui": ["Segoe UI", "Helvetica Neue", "Arial"],
        "calibri": ["Calibri", "Carlito", "Helvetica Neue", "Arial"],
        "calibri light": ["Calibri Light", "Helvetica Neue", "Arial"],
        "cambria": ["Cambria", "Caladea", "Georgia", "Times New Roman"],
        "aptos": ["Aptos", "Helvetica Neue", "Arial"],
        "consolas": ["Consolas", "Menlo", "Courier New"],
    ]

    /// Ordered candidates for a requested family (the family itself first).
    public static func candidates(for family: String) -> [String] {
        let key = family.trimmingCharacters(in: .whitespaces).lowercased()
        var list = [family]
        if let mapped = table[key] { list += mapped }
        list += ["Arial", "Times New Roman", "Helvetica"]
        var seen = Set<String>()
        return list.filter { seen.insert($0.lowercased()).inserted }
    }

    /// The first candidate for which `isAvailable` returns true.
    public static func resolve(_ family: String, isAvailable: (String) -> Bool) -> String? {
        candidates(for: family).first(where: isAvailable)
    }
}
