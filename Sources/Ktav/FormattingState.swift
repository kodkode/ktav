import AppKit
import KtavCore

/// Snapshot of the formatting at the insertion point (or the start of the selection), produced by
/// `EditorTextView.formattingState()` and shown by the ribbon, the ruler and the status bar.
struct FormattingState {
    // Character
    var fontFamily = ""
    var fontSize: CGFloat = 12          // the document size (superscript text reports its full size)
    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false
    var superscript = false
    var `subscript` = false
    var textColor: NSColor = .black
    var highlightColor: NSColor?        // nil = no highlight
    var characterStyleId: String?

    // Paragraph
    var alignment: NSTextAlignment = .natural
    var explicitDirection: NSWritingDirection = .natural
    var resolvedDirection: NSWritingDirection = .leftToRight
    var styleId: String?                // paragraph style id ("Normal", "Heading1" …)
    var listKind: ListKind?             // .bullet, .decimal (any numbering), .hebrew (Hebrew numbering)
    var listLevel = 0
    var lineHeightMultiple: CGFloat = 1 // 0 or 1 = single
    var spaceBefore: CGFloat = 0        // points
    var spaceAfter: CGFloat = 0
    var startIndent: CGFloat = 0        // points, logical (headIndent)
    var endIndent: CGFloat = 0          // points from the end margin
    var firstLineIndent: CGFloat = 0    // relative to startIndent; negative = hanging
    var tabStops: [NSTextTab] = []

    // Context
    var inTable = false
    var hasSelection = false
}
