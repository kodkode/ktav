import Foundation

/// Where the page number goes.
public enum PageNumberPosition: String, Codable, CaseIterable, Sendable {
    case none
    case headerLeft, headerCenter, headerRight
    case footerLeft, footerCenter, footerRight

    public var isHeader: Bool { self == .headerLeft || self == .headerCenter || self == .headerRight }
    public var isFooter: Bool { self == .footerLeft || self == .footerCenter || self == .footerRight }
}

public enum HeaderFooterSlot: Int, Sendable { case left = 0, center = 1, right = 2 }

/// Header/footer configuration of a document.
///
/// `{page}` and `{pages}` inside texts and `pageNumberFormat` are replaced with the page number
/// and page count.
public struct HeaderFooterSettings: Codable, Equatable, Sendable {
    public var headerText: String = ""
    public var headerAlignment: HeaderFooterSlot.RawValue = HeaderFooterSlot.center.rawValue
    public var footerText: String = ""
    public var footerAlignment: HeaderFooterSlot.RawValue = HeaderFooterSlot.center.rawValue
    public var pageNumberPosition: PageNumberPosition = .none
    public var pageNumberFormat: String = "{page}"
    public var differentFirstPage: Bool = false
    public var startNumber: Int = 1

    public init() {}

    /// These settings with every number in range: for values that come from a file.
    public var validatedForDocument: Self {
        var safe = self
        safe.startNumber = min(1_000_000, max(0, startNumber))
        safe.headerAlignment = max(0, min(2, headerAlignment))
        safe.footerAlignment = max(0, min(2, footerAlignment))
        return safe
    }

    public var isEmpty: Bool {
        headerText.isEmpty && footerText.isEmpty && pageNumberPosition == .none
    }

    /// True when nothing differs from a new document's settings.
    public var isDefault: Bool { self == HeaderFooterSettings() }

    public static let formats: [String] = ["{page}", "- {page} -", "{page} / {pages}",
                                           "Page {page} of {pages}", "עמוד {page} מתוך {pages}"]

    public func expand(_ template: String, page: Int, pages: Int) -> String {
        template.replacingOccurrences(of: "{page}", with: String(page))
            .replacingOccurrences(of: "{pages}", with: String(pages))
    }

    /// The three header/footer slots for a page (0-based index); empty strings mean nothing.
    public func slots(header: Bool, pageIndex: Int, pageCount: Int) -> [String] {
        var slots = ["", "", ""]
        if differentFirstPage && pageIndex == 0 { return slots }
        let (number, overflow) = validatedForDocument.startNumber.addingReportingOverflow(max(0, pageIndex))
        let pageNumber = overflow ? Int.max : number
        let total = pageCount   // the number of pages, like Word's NUMPAGES field
        let text = header ? headerText : footerText
        let align = header ? headerAlignment : footerAlignment
        if !text.isEmpty { slots[max(0, min(2, align))] = expand(text, page: pageNumber, pages: total) }
        let pos = pageNumberPosition
        if (header && pos.isHeader) || (!header && pos.isFooter) {
            let idx: Int
            switch pos {
            case .headerLeft, .footerLeft: idx = 0
            case .headerRight, .footerRight: idx = 2
            default: idx = 1
            }
            let number = expand(pageNumberFormat, page: pageNumber, pages: total)
            slots[idx] = slots[idx].isEmpty ? number : slots[idx] + "  " + number
        }
        return slots
    }

    /// Splits a template into literal text and field parts (for DOCX PAGE / NUMPAGES fields).
    public enum Piece: Equatable, Sendable { case text(String), pageField, pageCountField }

    public static func pieces(_ template: String) -> [Piece] {
        var result: [Piece] = []
        var rest = Substring(template)
        while !rest.isEmpty {
            let p = rest.range(of: "{page}"), c = rest.range(of: "{pages}")
            let next: (Range<Substring.Index>, Piece)?
            switch (p, c) {
            // "{page}" can never match inside "{pages}" (the brace differs), so the earlier wins.
            case let (p?, c?): next = p.lowerBound < c.lowerBound ? (p, .pageField) : (c, .pageCountField)
            case let (p?, nil): next = (p, .pageField)
            case let (nil, c?): next = (c, .pageCountField)
            default: next = nil
            }
            guard let (range, piece) = next else { result.append(.text(String(rest))); break }
            if range.lowerBound > rest.startIndex { result.append(.text(String(rest[..<range.lowerBound]))) }
            result.append(piece)
            rest = rest[range.upperBound...]
        }
        return result
    }
}
