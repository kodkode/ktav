import Foundation

/// Resolved direction of a piece of text.
public enum TextDirection: String, Codable, Sendable, Equatable {
    case leftToRight
    case rightToLeft
    case neutral
}

/// Helpers built around the Unicode Bidirectional Algorithm (UAX #9).
///
/// AppKit performs the actual visual reordering; these helpers answer the questions an editor
/// needs on top of that: "what direction should this paragraph have?", "is this Hebrew?",
/// "how do I split mixed text into right-to-left and left-to-right runs for DOCX?".
public enum BidiDetector {

    /// Right-to-left Unicode blocks: Hebrew, Arabic, Syriac, Thaana, NKo, Samaritan, Mandaic,
    /// Arabic presentation forms and the Hebrew presentation forms (FB1D–FB4F).
    public static func isRTLScalar(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
            return true
        default:
            return false
        }
    }

    /// Hebrew block (including niqqud, cantillation and presentation forms).
    public static func isHebrew(_ s: Unicode.Scalar) -> Bool {
        (0x0590...0x05FF).contains(s.value) || (0xFB1D...0xFB4F).contains(s.value)
    }

    static func isLetter(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return true
        default:
            return false
        }
    }

    static func isMark(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    /// Simplified bidi classes.
    enum Kind: Equatable {
        case rtl, ltr          // strong R/AL, strong L
        case number            // European / Arabic digits (weak)
        case mark              // combining marks (NSM): take the class of the preceding character
        case neutral           // spaces, punctuation, symbols
        case isolateOpen       // LRI, RLI, FSI
        case isolateClose      // PDI
        case ignored           // LRE, RLE, PDF, LRO, RLO (removed by UBA rule X9)
    }

    static func kind(of s: Unicode.Scalar) -> Kind {
        switch s.value {
        case 0x200F, 0x061C: return .rtl                 // RLM, ALM
        case 0x200E: return .ltr                         // LRM
        case 0x2066, 0x2067, 0x2068: return .isolateOpen
        case 0x2069: return .isolateClose
        case 0x202A...0x202E: return .ignored
        default: break
        }
        if isMark(s) { return .mark }
        // In the Hebrew blocks every character that is not a combining mark has bidi class R:
        // letters and also maqaf ־, paseq ׀, sof pasuq ׃, geresh ׳ and gershayim ״.
        if isHebrew(s) { return s.value == 0xFB29 ? .neutral : .rtl }   // FB29 is the alternative plus sign (ES)
        if s.properties.generalCategory == .decimalNumber { return .number }
        if isLetter(s) { return isRTLScalar(s) ? .rtl : .ltr }
        return .neutral
    }

    /// The strong direction of a single character (weak and neutral characters → `.neutral`).
    public static func strongDirection(of s: Unicode.Scalar) -> TextDirection {
        switch kind(of: s) {
        case .rtl: return .rightToLeft
        case .ltr: return .leftToRight
        default: return .neutral
        }
    }

    /// Paragraph direction according to UBA rules P2/P3: the first strong character wins,
    /// skipping text inside isolates (LRI/RLI/FSI … PDI) and ignoring embedding controls.
    public static func firstStrongDirection<S: StringProtocol>(_ text: S) -> TextDirection {
        var isolateDepth = 0
        for scalar in text.unicodeScalars {
            switch kind(of: scalar) {
            case .isolateOpen: isolateDepth += 1
            case .isolateClose: if isolateDepth > 0 { isolateDepth -= 1 }
            case .rtl where isolateDepth == 0: return .rightToLeft
            case .ltr where isolateDepth == 0: return .leftToRight
            default: break
            }
        }
        return .neutral
    }

    /// Fraction (0…1) of strong characters that are right-to-left. Returns 0 for text without
    /// strong characters.
    public static func rtlRatio<S: StringProtocol>(_ text: S) -> Double {
        var rtl = 0, total = 0
        for scalar in text.unicodeScalars {
            switch strongDirection(of: scalar) {
            case .rightToLeft: rtl += 1; total += 1
            case .leftToRight: total += 1
            case .neutral: break
            }
        }
        return total == 0 ? 0 : Double(rtl) / Double(total)
    }

    public static func containsHebrew<S: StringProtocol>(_ text: S) -> Bool {
        text.unicodeScalars.contains(where: isHebrew)
    }

    public static func containsRTL<S: StringProtocol>(_ text: S) -> Bool {
        text.unicodeScalars.contains { strongDirection(of: $0) == .rightToLeft }
    }

    /// True if the text contains both strong RTL and strong LTR characters.
    public static func isMixed<S: StringProtocol>(_ text: S) -> Bool {
        var sawRTL = false, sawLTR = false
        for scalar in text.unicodeScalars {
            switch strongDirection(of: scalar) {
            case .rightToLeft: sawRTL = true
            case .leftToRight: sawLTR = true
            case .neutral: break
            }
            if sawRTL && sawLTR { return true }
        }
        return false
    }

    /// A run of text that is either right-to-left or left-to-right.
    public struct ScriptRun: Equatable, Sendable {
        public var text: String
        public var isRTL: Bool
        public init(text: String, isRTL: Bool) { self.text = text; self.isRTL = isRTL }
    }

    /// Splits text into right-to-left and left-to-right runs the way Word stores mixed
    /// Hebrew/English text (each RTL run gets `<w:rtl/>`).
    ///
    /// Strong characters keep their direction. A sequence of neutral/weak characters (spaces,
    /// punctuation, digits) takes the direction of the strong characters on both sides when those
    /// agree, and the paragraph direction otherwise (UBA rules N1/N2). Combining marks such as
    /// niqqud always stay with the character before them (rule W1).
    public static func scriptRuns(_ text: String, paragraphIsRTL: Bool = false) -> [ScriptRun] {
        let scalars = Array(text.unicodeScalars)
        guard !scalars.isEmpty else { return [] }

        // 1. Strong direction of each scalar (nil = weak/neutral), marks copying their base.
        var strong: [Bool?] = []
        strong.reserveCapacity(scalars.count)
        for s in scalars {
            switch kind(of: s) {
            case .rtl: strong.append(true)
            case .ltr: strong.append(false)
            case .mark: strong.append(strong.last ?? nil)
            default: strong.append(nil)
            }
        }

        // 2. Resolve weak/neutral sequences.
        var resolved = [Bool](repeating: paragraphIsRTL, count: scalars.count)
        var previousStrong = paragraphIsRTL
        var i = 0
        while i < scalars.count {
            if let d = strong[i] {
                resolved[i] = d
                previousStrong = d
                i += 1
                continue
            }
            var j = i
            while j < scalars.count && strong[j] == nil { j += 1 }
            let nextStrong = j < scalars.count ? strong[j]! : paragraphIsRTL
            let value = previousStrong == nextStrong ? previousStrong : paragraphIsRTL
            for k in i..<j { resolved[k] = value }
            i = j
        }
        // Combining marks never start a new run: they follow their base character.
        for k in 1..<max(1, scalars.count) where kind(of: scalars[k]) == .mark {
            resolved[k] = resolved[k - 1]
        }

        // 3. Group.
        var runs: [ScriptRun] = []
        var current = String.UnicodeScalarView()
        var currentRTL = resolved[0]
        for (k, s) in scalars.enumerated() {
            if resolved[k] != currentRTL {
                runs.append(ScriptRun(text: String(current), isRTL: currentRTL))
                current = String.UnicodeScalarView()
                currentRTL = resolved[k]
            }
            current.append(s)
        }
        runs.append(ScriptRun(text: String(current), isRTL: currentRTL))
        return runs
    }
}
