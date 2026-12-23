import Foundation

/// Lists are stored the way Apple's TextKit stores them in plain text: each item starts with
/// "\t<marker>\t". This keeps them visible in every format we save (DOCX, RTF, ODT, TXT).
public enum ListKind: String, Codable, CaseIterable, Sendable {
    case bullet        // •
    case decimal       // 1.
    case hebrew        // א.

    public func marker(forItem index: Int) -> String {
        switch self {
        case .bullet: return "•"
        case .decimal: return "\(index)."
        case .hebrew: return HebrewNumerals.letters(index) + "."
        }
    }
}

public struct ParsedListItem: Equatable, Sendable {
    public var kind: ListKind
    public var index: Int
    /// Length (in UTF-16 code units, to match NSString ranges) of "\t<marker>\t".
    public var prefixUTF16Length: Int
}

public enum ListMarker {
    public static func prefix(_ kind: ListKind, index: Int) -> String {
        "\t" + kind.marker(forItem: index) + "\t"
    }

    /// Recognises a list item at the start of a paragraph.
    public static func parse(_ paragraph: String) -> ParsedListItem? {
        guard paragraph.hasPrefix("\t") else { return nil }
        let rest = paragraph.dropFirst()
        guard let tabIdx = rest.firstIndex(of: "\t") else { return nil }
        let marker = String(rest[rest.startIndex..<tabIdx])
        guard !marker.isEmpty, marker.count <= 16 else { return nil }
        let prefixLen = 2 + marker.utf16.count

        if marker == "•" || marker == "◦" || marker == "▪" || marker == "–" || marker == "-" {
            return ParsedListItem(kind: .bullet, index: 1, prefixUTF16Length: prefixLen)
        }
        guard marker.hasSuffix(".") else { return nil }
        let body = String(marker.dropLast())
        if let n = Int(body), n > 0 {
            return ParsedListItem(kind: .decimal, index: n, prefixUTF16Length: prefixLen)
        }
        // Only canonical Hebrew numerals count ("יא", "טו"); an ordinary word such as "הערה." is
        // not a list marker.
        if let n = canonicalHebrewNumber(body), HebrewNumerals.letters(n) == body {
            return ParsedListItem(kind: .hebrew, index: n, prefixUTF16Length: prefixLen)
        }
        return nil
    }

    /// The number Hebrew letters stand for, with a geresh after the thousands (as
    /// `HebrewNumerals.letters` writes them): "ה׳תשפז" = 5787.
    private static func canonicalHebrewNumber(_ s: String) -> Int? {
        let groups = s.split(separator: "׳", omittingEmptySubsequences: false)
        guard groups.count <= 3, !s.isEmpty else { return nil }
        var total = 0
        for (i, group) in groups.enumerated() {
            let value: Int
            if group.isEmpty && i > 0 { value = 0 }
            else if let n = hebrewValue(String(group)), n < 1000 { value = n }
            else { return nil }
            total = total * 1000 + value
            if total > 1_000_000 { return nil }
        }
        return total > 0 ? total : nil
    }

    static let letterValues: [Character: Int] = [
        "א": 1, "ב": 2, "ג": 3, "ד": 4, "ה": 5, "ו": 6, "ז": 7, "ח": 8, "ט": 9,
        "י": 10, "כ": 20, "ך": 20, "ל": 30, "מ": 40, "ם": 40, "נ": 50, "ן": 50, "ס": 60, "ע": 70,
        "פ": 80, "ף": 80, "צ": 90, "ץ": 90, "ק": 100, "ר": 200, "ש": 300, "ת": 400,
    ]

    /// Gematria value of a run of Hebrew letters (no punctuation).
    public static func hebrewValue(_ s: String) -> Int? {
        var total = 0
        for c in s {
            guard let v = letterValues[c] else { return nil }
            total += v
        }
        return total > 0 ? total : nil
    }
}
