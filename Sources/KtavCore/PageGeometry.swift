import Foundation

/// Measurement units shown in the UI.
public enum MeasurementUnit: String, CaseIterable, Codable, Sendable {
    case centimeters, inches, points

    public var pointsPerUnit: Double {
        switch self {
        case .centimeters: return 72.0 / 2.54
        case .inches: return 72.0
        case .points: return 1.0
        }
    }
    public func toPoints(_ v: Double) -> Double { v * pointsPerUnit }
    public func fromPoints(_ pt: Double) -> Double { pt / pointsPerUnit }
    public var symbol: String {
        switch self { case .centimeters: return "cm"; case .inches: return "in"; case .points: return "pt" }
    }
}

public enum PaperSize: String, CaseIterable, Codable, Sendable {
    case a4, letter, legal, a5, a3, executive

    /// Portrait size in points.
    public var portraitSize: (width: Double, height: Double) {
        switch self {
        case .a4: return (595.28, 841.89)
        case .letter: return (612, 792)
        case .legal: return (612, 1008)
        case .a5: return (419.53, 595.28)
        case .a3: return (841.89, 1190.55)
        case .executive: return (522, 756)
        }
    }

    public var displayName: String {
        switch self {
        case .a4: return "A4"
        case .letter: return "Letter"
        case .legal: return "Legal"
        case .a5: return "A5"
        case .a3: return "A3"
        case .executive: return "Executive"
        }
    }

    /// Finds a known paper size matching the given dimensions (either orientation, ±2pt).
    public static func matching(width: Double, height: Double) -> PaperSize? {
        let w = min(width, height), h = max(width, height)
        return allCases.first { abs($0.portraitSize.width - w) < 2 && abs($0.portraitSize.height - h) < 2 }
    }

    /// Letter for the US/Canada/Mexico/Philippines…, A4 elsewhere (including Israel).
    public static func defaultFor(regionCode: String?) -> PaperSize {
        let letterRegions: Set<String> = ["US", "CA", "MX", "PH", "CL", "CO", "VE", "GT", "PR"]
        if let r = regionCode?.uppercased(), letterRegions.contains(r) { return .letter }
        return .a4
    }
}

public enum PageOrientation: String, Codable, CaseIterable, Sendable { case portrait, landscape }

public struct PageMargins: Codable, Equatable, Sendable {
    public var top: Double, bottom: Double, left: Double, right: Double
    public init(top: Double, bottom: Double, left: Double, right: Double) {
        self.top = top; self.bottom = bottom; self.left = left; self.right = right
    }
    public static func uniform(_ v: Double) -> PageMargins { .init(top: v, bottom: v, left: v, right: v) }

    // Word presets (points)
    public static let normal = PageMargins.uniform(72)                                   // 2.54 cm
    public static let narrow = PageMargins.uniform(36)                                   // 1.27 cm
    public static let moderate = PageMargins(top: 72, bottom: 72, left: 54, right: 54)   // 1.91 cm sides
    public static let wide = PageMargins(top: 72, bottom: 72, left: 144, right: 144)     // 5.08 cm sides
}

/// Physical page description: size, orientation and margins, all in points.
public struct PageGeometry: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double
    public var margins: PageMargins

    public init(width: Double, height: Double, margins: PageMargins = .normal) {
        self.width = width; self.height = height; self.margins = margins
    }

    public init(paper: PaperSize, orientation: PageOrientation = .portrait, margins: PageMargins = .normal) {
        let s = paper.portraitSize
        if orientation == .portrait { self.init(width: s.width, height: s.height, margins: margins) }
        else { self.init(width: s.height, height: s.width, margins: margins) }
    }

    public var orientation: PageOrientation { width > height ? .landscape : .portrait }
    public var paper: PaperSize? { PaperSize.matching(width: width, height: height) }

    public var contentWidth: Double { max(72, width - margins.left - margins.right) }
    public var contentHeight: Double { max(72, height - margins.top - margins.bottom) }

    public func with(orientation o: PageOrientation) -> PageGeometry {
        guard o != orientation else { return self }
        var g = self
        g.width = height; g.height = width
        return g
    }

    public func with(paper p: PaperSize) -> PageGeometry {
        PageGeometry(paper: p, orientation: orientation, margins: margins)
    }

    /// Twentieths of a point, the unit used by DOCX for page size and margins.
    public static func twips(_ points: Double) -> Int { Int((points * 20).rounded()) }
}
