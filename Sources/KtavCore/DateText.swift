import Foundation

/// Date strings for Insert ▸ Date.
public enum DateText {
    /// Long Gregorian date in the given locale, e.g. "31 October 2026" / "31 באוקטובר 2026".
    public static func gregorian(_ date: Date, localeIdentifier: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: localeIdentifier)
        f.calendar = Calendar(identifier: .gregorian)
        f.dateStyle = .long
        f.timeStyle = .none
        return f.string(from: date)
    }

    /// Hebrew-calendar date written with Hebrew numerals, e.g. "ט׳ בחשון ה׳תשפ״ז".
    public static func hebrewCalendar(_ date: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .hebrew)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        guard let day = c.day, let month = c.month, let year = c.year else { return "" }
        let leap = isHebrewLeapYear(year)
        return "\(HebrewNumerals.formatted(day)) ב\(hebrewMonthName(month, leapYear: leap)) \(HebrewNumerals.formatted(year))"
    }

    public static func isHebrewLeapYear(_ year: Int) -> Bool {
        ((7 * year + 1) % 19) < 7
    }

    /// Foundation's Hebrew calendar numbers months 1…13 with Tishrei = 1 and Adar I = 6 (in leap
    /// years) / Adar = 7 (always). Month 6 never appears in a common year.
    public static func hebrewMonthName(_ month: Int, leapYear: Bool) -> String {
        switch month {
        case 1: return "תשרי"
        case 2: return "חשון"
        case 3: return "כסלו"
        case 4: return "טבת"
        case 5: return "שבט"
        case 6: return "אדר א׳"
        case 7: return leapYear ? "אדר ב׳" : "אדר"
        case 8: return "ניסן"
        case 9: return "אייר"
        case 10: return "סיון"
        case 11: return "תמוז"
        case 12: return "אב"
        case 13: return "אלול"
        default: return ""
        }
    }
}
