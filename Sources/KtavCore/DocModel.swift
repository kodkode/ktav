import Foundation

/// A format-neutral description of a document, produced from the editor's attributed string and
/// consumed by `DocxWriter`. Keeping this free of AppKit lets the DOCX writer be unit-tested on
/// any platform.
public struct DocModel: Equatable, Sendable {
    public var blocks: [DocBlock] = []
    public var page = PageGeometry(paper: .a4)
    public var headerFooter = HeaderFooterSettings()
    public var defaultFontFamily = "Arial"
    public var defaultFontSize: Double = 12
    public var title: String?
    public var author: String?
    /// Lay out the section right-to-left (Word's section "bidi" flag). Set when most text is RTL.
    public var rtlSection = false

    public init() {}
}

public enum DocBlock: Equatable, Sendable {
    case paragraph(DocParagraph)
    case table(DocTable)
}

/// Alignment in logical terms (start = right in RTL paragraphs).
public enum DocAlignment: String, Equatable, Sendable {
    case natural, start, end, center, justify
}

public struct DocParagraph: Equatable, Sendable {
    public var runs: [DocRun] = []
    public var isRTL = false
    public var alignment: DocAlignment = .natural
    public var spaceBefore: Double = 0          // points
    public var spaceAfter: Double = 0
    public var lineHeightMultiple: Double = 1.0
    public var startIndent: Double = 0          // points, logical (right side in RTL)
    public var endIndent: Double = 0
    public var firstLineIndent: Double = 0      // relative to startIndent; negative = hanging
    public var styleId: String?                 // "Heading1" …
    public var listItem: DocListItem?            // semantic numbering; marker is not part of runs
    public var tabStops: [DocTabStop] = []      // positions from the start margin

    public init(runs: [DocRun] = [], isRTL: Bool = false) {
        self.runs = runs; self.isRTL = isRTL
    }

    public var plainText: String {
        runs.map { if case .text(let t) = $0.content { return t } else { return "" } }.joined()
    }
}

/// A Word list item. Ktav displays literal markers in the editor, but exports
/// actual numbering definitions and paragraph references rather than storing marker text.
public struct DocListItem: Equatable, Sendable {
    public let kind: ListKind
    public let index: Int
    public let bullet: String
    public let level: Int

    public init(kind: ListKind, index: Int = 1, bullet: String = "•", level: Int = 0) {
        self.level = min(8, max(0, level))
        self.kind = kind
        self.index = max(1, min(1_000_000, index))
        self.bullet = ["•", "◦", "▪", "–", "-"].contains(bullet) ? bullet : "•"
    }

    public var marker: String { kind == .bullet ? bullet : kind.marker(forItem: index) }
    public var prefix: String { "\t" + marker + "\t" }
}

/// A tab stop. Positions are in points from the paragraph's start margin; alignment is logical.
public struct DocTabStop: Equatable, Sendable {
    public enum Kind: String, Sendable { case start, center, end, decimal }
    public var position: Double
    public var kind: Kind
    public init(position: Double, kind: Kind = .start) { self.position = position; self.kind = kind }
}

public struct DocImage: Equatable, Sendable {
    public var data: Data
    public var fileExtension: String   // "png", "jpeg", "gif"
    public var widthPoints: Double
    public var heightPoints: Double
    public init(data: Data, fileExtension: String, widthPoints: Double, heightPoints: Double) {
        self.data = data; self.fileExtension = fileExtension
        self.widthPoints = widthPoints; self.heightPoints = heightPoints
    }
}

public struct DocNote: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case footnote, endnote }
    public let kind: Kind
    public let text: String
    public init(kind: Kind, text: String) { self.kind = kind; self.text = text }
}

public struct DocRun: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// Text; may contain "\t" (tab), "\u{2028}" (line break) and "\u{000C}" (page break).
        case text(String)
        case image(DocImage)
    }

    public var content: Content
    public var fontFamily: String?
    public var fontSize: Double?
    public var bold = false
    public var italic = false
    public var underline = false
    public var strikethrough = false
    public var colorHex: String?
    public var highlightHex: String?
    public var verticalAlign = 0           // 1 superscript, -1 subscript
    public var link: String?
    public var note: DocNote?

    public init(_ text: String) { content = .text(text) }
    public init(image: DocImage) { content = .image(image) }

    /// Same formatting (ignoring content)?
    public func sameFormatting(as o: DocRun) -> Bool {
        note == nil && o.note == nil && fontFamily == o.fontFamily && fontSize == o.fontSize && bold == o.bold && italic == o.italic &&
        underline == o.underline && strikethrough == o.strikethrough && colorHex == o.colorHex &&
        highlightHex == o.highlightHex && verticalAlign == o.verticalAlign && link == o.link
    }
}

public struct DocTableCell: Equatable, Sendable {
    public var row: Int
    public var column: Int
    public var rowSpan = 1
    public var columnSpan = 1
    public var paragraphs: [DocParagraph] = []
    public var backgroundHex: String?
    public init(row: Int, column: Int, rowSpan: Int = 1, columnSpan: Int = 1, paragraphs: [DocParagraph] = []) {
        self.row = row; self.column = column; self.rowSpan = rowSpan; self.columnSpan = columnSpan
        self.paragraphs = paragraphs
    }
}

public struct DocTable: Equatable, Sendable {
    public var numberOfColumns: Int
    public var cells: [DocTableCell]
    public var isRTL = false            // column order right-to-left (Word "bidiVisual")
    public var bordered = true
    /// Relative widths, one positive weight per grid column. Empty means equal widths.
    public var columnWeights: [Double] = []
    public init(numberOfColumns: Int, cells: [DocTableCell], isRTL: Bool = false) {
        self.numberOfColumns = numberOfColumns; self.cells = cells; self.isRTL = isRTL
    }
    public var numberOfRows: Int { cells.map { $0.row + $0.rowSpan }.max() ?? 0 }
}
