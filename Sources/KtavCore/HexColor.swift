import Foundation

/// sRGB colour with 0…1 components; converts to and from "RRGGBB" hex.
public struct HexColor: Equatable, Sendable, Codable {
    public var red: Double, green: Double, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }

    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        red = Double((v >> 16) & 0xFF) / 255
        green = Double((v >> 8) & 0xFF) / 255
        blue = Double(v & 0xFF) / 255
    }

    public var hex: String {
        func c(_ x: Double) -> Int { Int((max(0, min(1, x)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", c(red), c(green), c(blue))
    }

    public var isNearBlack: Bool { red < 0.06 && green < 0.06 && blue < 0.06 }
    public var isNearWhite: Bool { red > 0.97 && green > 0.97 && blue > 0.97 }
}
