import Foundation

/// Hebrew numerals (gematria), used for "א. ב. ג." lists and Hebrew dates.
public enum HebrewNumerals {
    static let ones = ["", "א", "ב", "ג", "ד", "ה", "ו", "ז", "ח", "ט"]
    static let tens = ["", "י", "כ", "ל", "מ", "נ", "ס", "ע", "פ", "צ"]
    static let hundreds = ["", "ק", "ר", "ש", "ת"]

    /// Letters only, e.g. 1 → "א", 15 → "טו", 16 → "טז", 115 → "קטו", 500 → "תק".
    /// Values ≤ 0 return "". Thousands are written with a geresh: 5787 → "ה׳תשפז".
    public static func letters(_ number: Int) -> String {
        guard number > 0 else { return "" }
        var n = number
        var result = ""
        if n >= 1000 {
            result += letters(n / 1000) + "׳"
            n %= 1000
            if n == 0 { return result }
        }
        var h = n / 100
        while h > 4 { result += "ת"; h -= 4 }
        result += hundreds[h]
        n %= 100
        if n == 15 { return result + "טו" }
        if n == 16 { return result + "טז" }
        result += tens[n / 10] + ones[n % 10]
        return result
    }

    /// Letters with geresh (single letter) or gershayim (before the last letter):
    /// 1 → "א׳", 15 → "ט״ו", 5787 → "ה׳תשפ״ז".
    public static func formatted(_ number: Int) -> String {
        var s = letters(number)
        guard !s.isEmpty else { return s }
        // Only punctuate the part after a thousands geresh.
        var prefix = ""
        if let idx = s.lastIndex(of: "׳") {
            prefix = String(s[...idx]); s = String(s[s.index(after: idx)...])
            if s.isEmpty { return prefix }
        }
        if s.count == 1 { return prefix + s + "׳" }
        var chars = Array(s)
        chars.insert("״", at: chars.count - 1)
        return prefix + String(chars)
    }
}
