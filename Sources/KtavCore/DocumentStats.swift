import Foundation

/// Word-count style statistics. Hebrew-aware: geresh/gershayim/maqaf stay inside words, so
/// "צה״ל" and "בית־ספר" count as one word each (matching Microsoft Word). List markers such as
/// "\t1.\t" or "\tא.\t" are not counted, as Word doesn't count automatic numbering.
public struct DocumentStats: Equatable, Sendable {
    public var words = 0
    public var characters = 0             // excluding paragraph breaks and list markers
    public var charactersNoSpaces = 0
    public var paragraphs = 0              // non-empty paragraphs
    public var lines = 0                   // filled in by the UI layer (layout-dependent)
    public var hebrewWords = 0
    public var latinWords = 0

    public init() {}

    static let objectReplacement: Character = "\u{FFFC}"   // attachment (image) placeholder

    static func isParagraphBreak(_ c: Character) -> Bool {
        c == "\n" || c == "\r" || c == "\r\n" || c == "\u{2029}" || c == "\u{000C}"
    }

    public static func compute(_ text: String) -> DocumentStats {
        compute(text, cancelled: { false }) ?? DocumentStats()
    }

    /// The same count off the main actor. Cancelling the task stops it soon, even inside one long
    /// paragraph; the result is then nil, never a partial count.
    public static func computeInBackground(_ text: String) async -> DocumentStats? {
        compute(text, cancelled: { Task.isCancelled })
    }

    /// nil when `cancelled` (asked every few thousand characters) returned true.
    private static func compute(_ text: String, cancelled: () -> Bool) -> DocumentStats? {
        var stats = DocumentStats()
        var paragraph = ""
        var processed = 0
        for c in text {
            if processed & 4095 == 0, cancelled() { return nil }
            processed += 1
            if isParagraphBreak(c) {
                count(paragraph, into: &stats, cancelled: cancelled)
                paragraph = ""
            } else {
                paragraph.append(c)
            }
        }
        count(paragraph, into: &stats, cancelled: cancelled)
        return cancelled() ? nil : stats
    }

    /// Stops early when cancelled (the caller then drops the counts).
    private static func count(_ paragraph: String, into stats: inout DocumentStats, cancelled: () -> Bool) {
        guard !paragraph.isEmpty else { return }
        var body = Substring(paragraph)
        if let item = ListMarker.parse(paragraph) {
            let u = paragraph.utf16
            if let idx = u.index(u.startIndex, offsetBy: item.prefixUTF16Length, limitedBy: u.endIndex),
               let start = idx.samePosition(in: paragraph) {
                body = paragraph[start...]
            }
        }

        var inWord = false
        var wordHasHebrew = false
        var wordHasLatin = false
        var wordHasContent = false
        var paragraphHasContent = false

        func endWord() {
            if inWord && wordHasContent {
                stats.words += 1
                if wordHasHebrew { stats.hebrewWords += 1 } else if wordHasLatin { stats.latinWords += 1 }
            }
            inWord = false; wordHasHebrew = false; wordHasLatin = false; wordHasContent = false
        }

        var processed = 0
        for c in body {
            processed += 1
            if processed & 4095 == 0, cancelled() { return }
            if c == objectReplacement { endWord(); continue }
            stats.characters += 1
            if c.isWhitespace {
                endWord()
                continue
            }
            stats.charactersNoSpaces += 1
            paragraphHasContent = true
            inWord = true
            if c.isLetter || c.isNumber { wordHasContent = true }
            for s in c.unicodeScalars {
                if BidiDetector.isHebrew(s) { wordHasHebrew = true; wordHasContent = true }
                else if (0x41...0x5A).contains(s.value) || (0x61...0x7A).contains(s.value) || (0xC0...0x24F).contains(s.value) {
                    wordHasLatin = true
                }
            }
        }
        endWord()
        if paragraphHasContent { stats.paragraphs += 1 }
    }
}
