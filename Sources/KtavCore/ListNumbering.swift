import Foundation

/// Computes list markers ("1.", "a)", "א.", "•", "1.2.") the way Word numbers paragraphs.
///
/// Counters are kept per counter group (Word's abstract numbering), so separate lists that share
/// a definition continue each other, and `startOverrides` restart a list where it first appears.
/// A level restarts after any paragraph of a higher (smaller) level, unless `restartAfterLevel`
/// says otherwise.
public enum ListNumbering {

    /// One paragraph's list membership.
    public struct Item: Equatable, Sendable {
        public var list: DocList
        public var level: Int
        public init(list: DocList, level: Int) { self.list = list; self.level = level }
    }

    /// Markers for consecutive paragraphs of a document (`nil` items are not in a list and get `nil`).
    /// Non-list paragraphs do not interrupt numbering, as in Word.
    public static func markers(for items: [Item?]) -> [String?] {
        var state = State()
        return items.map { item in item.map { state.next($0) } }
    }

    /// Incremental numbering state, for callers that walk paragraphs themselves.
    public struct State: Sendable {
        /// counter group → level → current value (nil = level not used since its last restart).
        private var counters: [Int: [Int?]] = [:]
        private var startedLists: Set<Int> = []

        public init() {}

        public mutating func next(_ item: Item) -> String {
            let list = item.list
            let level = max(0, min(8, item.level))
            let group = list.counterGroup ?? -list.id
            var values = counters[group] ?? Array(repeating: nil, count: 9)

            if !startedLists.contains(list.id) {
                startedLists.insert(list.id)
                // In level order: an override clears the deeper levels, so a dictionary's own
                // (arbitrary) order could drop the deeper levels' overrides.
                for (lvl, start) in list.startOverrides.sorted(by: { $0.key < $1.key }) where (0...8).contains(lvl) {
                    // The next increment lands on `start`.
                    values[lvl] = start - 1
                    for deeper in (lvl + 1)..<9 { values[deeper] = nil }
                }
            }

            let def = list.level(level)
            if let v = values[level] { values[level] = v + 1 } else { values[level] = def.start }
            // Deeper levels restart, unless they asked to restart only after an even higher level.
            if level + 1 < 9 {
                for deeper in (level + 1)..<9 {
                    let d = list.level(deeper)
                    if let r = d.restartAfterLevel {
                        // Word: restart after level `r` (1-based); 0 = never restart.
                        if r == 0 { continue }
                        if level + 1 <= r { values[deeper] = nil }
                    } else {
                        values[deeper] = nil
                    }
                }
            }
            counters[group] = values
            return ListNumbering.marker(list: list, level: level, values: values)
        }
    }

    /// The marker text for `level`, with `%1`…`%9` replaced by the levels' current numbers.
    public static func marker(list: DocList, level: Int, values: [Int?]) -> String {
        let def = list.level(level)
        switch def.format {
        case .bullet: return def.text.isEmpty ? "•" : def.text
        default: break
        }
        var out = ""
        let chars = Array(def.text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "%", i + 1 < chars.count, let d = chars[i + 1].wholeNumberValue, (1...9).contains(d) {
                let lvl = d - 1
                let lvlDef = list.level(lvl)
                let value = (lvl < values.count ? values[lvl] : nil) ?? lvlDef.start
                let fmt: DocNumberFormat = (def.isLegal && lvl != level) ? .decimal : lvlDef.format
                out += format(value, fmt)
                i += 2
                continue
            }
            out.append(c)
            i += 1
        }
        return out
    }

    /// Formats one number.
    public static func format(_ n: Int, _ f: DocNumberFormat) -> String {
        switch f {
        case .decimal: return String(n)
        case .decimalZero: return n < 10 && n >= 0 ? "0\(n)" : String(n)
        case .upperRoman: return roman(n)
        case .lowerRoman: return roman(n).lowercased()
        case .upperLetter: return letters(n, alphabet: Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
        case .lowerLetter: return letters(n, alphabet: Array("abcdefghijklmnopqrstuvwxyz"))
        case .ordinal: return ordinal(n)
        case .hebrew1: return HebrewNumerals.letters(n)
        case .hebrew2: return letters(n, alphabet: Array("אבגדהוזחטיכלמנסעפצקרשת"))
        case .arabicAlpha: return letters(n, alphabet: Array("أبتثجحخدذرزسشصضطظعغفقكلمنهوي"))
        case .bullet, .none: return ""
        }
    }

    /// Word's letter numbering: A…Z, then AA…ZZ, AAA… (the letter repeats).
    static func letters(_ n: Int, alphabet: [Character]) -> String {
        guard n > 0, !alphabet.isEmpty else { return String(max(0, n)) }
        let count = alphabet.count
        let letter = alphabet[(n - 1) % count]
        let repeats = (n - 1) / count + 1
        return String(repeating: String(letter), count: min(repeats, 50))
    }

    static func roman(_ n: Int) -> String {
        guard n > 0, n < 4000 else { return String(n) }
        let table: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                                      (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var v = n
        var s = ""
        for (value, sym) in table {
            while v >= value { s += sym; v -= value }
        }
        return s
    }

    static func ordinal(_ n: Int) -> String {
        let tens = (n / 10) % 10
        let suffix: String
        if tens == 1 { suffix = "th" } else {
            switch n % 10 { case 1: suffix = "st"; case 2: suffix = "nd"; case 3: suffix = "rd"; default: suffix = "th" }
        }
        return "\(n)\(suffix)"
    }
}

// MARK: - Ready-made list definitions (the Bullets / Numbering libraries on the ribbon)

public enum ListLibrary {
    /// Word's default indents: level n has text at 36·(n+1) pt and an 18 pt hanging marker.
    static func indent(_ level: Int) -> Double { 36 * Double(level + 1) }

    /// A bulleted list whose first level uses `bullet`; deeper levels cycle ◦ ▪ like Word.
    public static func bulleted(id: Int, bullet: String = "•") -> DocList {
        let cycle = [bullet, "◦", "▪"]
        let levels = (0..<9).map { i -> DocListLevel in
            var l = DocListLevel(format: .bullet, text: cycle[i % 3], start: 1, indent: indent(i), hanging: 18)
            l.markerFont = nil
            return l
        }
        return DocList(id: id, levels: levels)
    }

    /// Numbering styles offered on the ribbon. The key is used as the menu item's represented object.
    public enum NumberingStyle: String, CaseIterable, Sendable {
        case decimalDot = "1."          // 1. a. i.
        case decimalParen = "1)"        // 1) a) i)
        case upperRoman = "I."
        case upperLetter = "A."
        case lowerLetterParen = "a)"
        case lowerLetterDot = "a."
        case lowerRoman = "i."
        case hebrewDot = "א."           // א. ב. ג. (gematria)
        case hebrewParen = "א)"
        case legal = "1.1."              // 1. 1.1. 1.1.1.
    }

    public static func numbered(id: Int, style: NumberingStyle = .decimalDot) -> DocList {
        func lvl(_ f: DocNumberFormat, _ t: String, _ i: Int) -> DocListLevel {
            DocListLevel(format: f, text: t, start: 1, indent: indent(i), hanging: 18)
        }
        var levels: [DocListLevel] = []
        for i in 0..<9 {
            let n = "%\(i + 1)"
            switch style {
            case .legal:
                let text = (1...(i + 1)).map { "%\($0)" }.joined(separator: ".") + "."
                var l = lvl(.decimal, text, i)
                l.indent = 36 + Double(i) * 18
                l.hanging = 18 + Double(i) * 7
                levels.append(l)
                continue
            case .hebrewDot, .hebrewParen:
                let suffix = style == .hebrewDot ? "." : ")"
                let cycle: [DocNumberFormat] = [.hebrew1, .decimal, .hebrew2]
                levels.append(lvl(cycle[i % 3], n + suffix, i))
                continue
            default:
                break
            }
            let first: DocNumberFormat
            let suffix: String
            switch style {
            case .decimalDot: first = .decimal; suffix = "."
            case .decimalParen: first = .decimal; suffix = ")"
            case .upperRoman: first = .upperRoman; suffix = "."
            case .upperLetter: first = .upperLetter; suffix = "."
            case .lowerLetterParen: first = .lowerLetter; suffix = ")"
            case .lowerLetterDot: first = .lowerLetter; suffix = "."
            case .lowerRoman: first = .lowerRoman; suffix = "."
            default: first = .decimal; suffix = "."
            }
            // Word's cycle for deeper levels: number, letter, roman.
            let cycle: [DocNumberFormat] = [first, .lowerLetter, .lowerRoman]
            var l = lvl(i == 0 ? first : cycle[i % 3], n + suffix, i)
            if l.format == .lowerRoman || l.format == .upperRoman { l.alignment = .end }
            levels.append(l)
        }
        return DocList(id: id, levels: levels)
    }

    /// Bullet characters offered on the ribbon (Word's Bullet Library).
    public static let bullets: [String] = ["•", "◦", "▪", "❖", "➢", "✓", "–", "◆"]
}
