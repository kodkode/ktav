import Foundation

/// Minimal, defensive ZIP archive reader (enough to look inside .docx files).
///
/// Supports the "stored" and "deflate" methods; deflate needs Foundation's raw-DEFLATE codec,
/// which exists on Apple platforms. Malformed archives make the initializer fail instead of
/// crashing; ZIP64 archives are not supported (they never occur for documents).
public struct ZipReader {
    public struct Entry: Sendable {
        public let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private let bytes: [UInt8]
    public private(set) var entries: [String: Entry] = [:]

    public var names: [String] { Array(entries.keys) }

    public init?(data: Data) {
        bytes = [UInt8](data)
        let n = bytes.count
        guard n >= 22 else { return nil }

        // Find the end-of-central-directory record (it may be followed by a comment ≤ 64 KB).
        var eocd = -1
        var i = n - 22
        let lowest = max(0, n - 22 - 65_535)
        while i >= lowest {
            if u32(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let count = Int(u16(eocd + 10))
        let cdOffset = Int(u32(eocd + 16))
        guard cdOffset < n else { return nil }

        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= n, u32(p) == 0x0201_4B50 else { return nil }
            let method = u16(p + 10)
            let compressed = Int(u32(p + 20))
            let uncompressed = Int(u32(p + 24))
            let nameLength = Int(u16(p + 28))
            let extraLength = Int(u16(p + 30))
            let commentLength = Int(u16(p + 32))
            let localOffset = Int(u32(p + 42))
            guard p + 46 + nameLength <= n else { return nil }
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            entries[name] = Entry(name: name, method: method, compressedSize: compressed,
                                  uncompressedSize: uncompressed, localHeaderOffset: localOffset)
            p += 46 + nameLength + extraLength + commentLength
        }
    }

    public func contains(_ name: String) -> Bool { entries[name] != nil }

    /// The uncompressed contents of an entry, or nil if it is missing, damaged or uses an
    /// unsupported compression method.
    public func contents(of name: String) -> Data? {
        guard let e = entries[name] else { return nil }
        let p = e.localHeaderOffset
        guard p + 30 <= bytes.count, u32(p) == 0x0403_4B50 else { return nil }
        let start = p + 30 + Int(u16(p + 26)) + Int(u16(p + 28))
        let end = start + e.compressedSize
        guard start <= end, end <= bytes.count else { return nil }
        let payload = Data(bytes[start..<end])
        switch e.method {
        case 0:
            return payload
        case 8:
            return Self.inflate(payload, expectedSize: e.uncompressedSize)
        default:
            return nil
        }
    }

    static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        #if canImport(Darwin)
        if #available(macOS 10.15, iOS 13.0, *) {
            // Foundation's .zlib algorithm is raw DEFLATE (RFC 1951), which is what ZIP uses.
            guard let out = try? (data as NSData).decompressed(using: .zlib) as Data else { return nil }
            return out
        }
        return nil
        #else
        return nil
        #endif
    }

    private func u16(_ i: Int) -> UInt16 {
        guard i >= 0, i + 1 < bytes.count else { return 0 }
        return UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
    }

    private func u32(_ i: Int) -> UInt32 {
        guard i >= 0, i + 3 < bytes.count else { return 0 }
        return UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
    }
}
