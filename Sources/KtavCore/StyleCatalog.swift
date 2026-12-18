import Foundation

/// Which font family a style uses (resolved by the UI layer against user preferences).
public enum FontRole: String, Codable, Sendable { case body, heading, monospace }

/// A named paragraph style, Word-style ("Normal", "Heading 1" …).
public struct ParagraphStyleDefinition: Equatable, Sendable, Identifiable {
    public var id: String              // stable id, also used as the DOCX style id
    public var name: String            // English display name; localised by the UI
    public var fontRole: FontRole
    public var sizeDelta: Double       // relative to the user's default body size
    public var bold: Bool
    public var italic: Bool
    public var colorHex: String?       // nil = automatic (black)
    public var spaceBefore: Double     // points
    public var spaceAfter: Double      // points
    public var lineHeightMultiple: Double
    public var headingLevel: Int       // 0 = body text, 1…6 = outline level
    public var indent: Double          // extra start/end indent (quotes)

    public func fontSize(base: Double) -> Double { max(6, base + sizeDelta) }
}

public enum StyleCatalog {
    public static let normal = ParagraphStyleDefinition(
        id: "Normal", name: "Normal", fontRole: .body, sizeDelta: 0, bold: false, italic: false,
        colorHex: nil, spaceBefore: 0, spaceAfter: 6, lineHeightMultiple: 1.15, headingLevel: 0, indent: 0)

    public static let all: [ParagraphStyleDefinition] = [
        normal,
        .init(id: "Title", name: "Title", fontRole: .heading, sizeDelta: 14, bold: false, italic: false,
              colorHex: nil, spaceBefore: 0, spaceAfter: 6, lineHeightMultiple: 1.0, headingLevel: 0, indent: 0),
        .init(id: "Subtitle", name: "Subtitle", fontRole: .heading, sizeDelta: 3, bold: false, italic: false,
              colorHex: "595959", spaceBefore: 0, spaceAfter: 10, lineHeightMultiple: 1.15, headingLevel: 0, indent: 0),
        .init(id: "Heading1", name: "Heading 1", fontRole: .heading, sizeDelta: 6, bold: true, italic: false,
              colorHex: "1F3864", spaceBefore: 18, spaceAfter: 6, lineHeightMultiple: 1.1, headingLevel: 1, indent: 0),
        .init(id: "Heading2", name: "Heading 2", fontRole: .heading, sizeDelta: 3, bold: true, italic: false,
              colorHex: "2F5496", spaceBefore: 12, spaceAfter: 4, lineHeightMultiple: 1.1, headingLevel: 2, indent: 0),
        .init(id: "Heading3", name: "Heading 3", fontRole: .heading, sizeDelta: 1, bold: true, italic: false,
              colorHex: "2F5496", spaceBefore: 10, spaceAfter: 4, lineHeightMultiple: 1.1, headingLevel: 3, indent: 0),
        .init(id: "Quote", name: "Quote", fontRole: .body, sizeDelta: 0, bold: false, italic: true,
              colorHex: "404040", spaceBefore: 6, spaceAfter: 6, lineHeightMultiple: 1.15, headingLevel: 0, indent: 36),
        .init(id: "Code", name: "Code", fontRole: .monospace, sizeDelta: -1, bold: false, italic: false,
              colorHex: nil, spaceBefore: 0, spaceAfter: 0, lineHeightMultiple: 1.0, headingLevel: 0, indent: 0),
    ]

    public static func style(id: String) -> ParagraphStyleDefinition? { all.first { $0.id == id } }
    public static func style(headingLevel: Int) -> ParagraphStyleDefinition? {
        guard headingLevel > 0 else { return nil }
        return all.first { $0.headingLevel == headingLevel }
    }
}
