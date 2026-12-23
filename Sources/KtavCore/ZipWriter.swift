import Foundation

/// Minimal ZIP archive writer (the container format of DOCX).
///
/// Entries are written with the "stored" method; on Apple platforms text entries are DEFLATE-
/// compressed using Foundation's built-in raw-deflate codec. No external dependencies.
public struct ZipWriter {
    private struct Entry {
        var name: [UInt8]
        var crc: UInt32
        var method: UInt16
        var compressedSize: UInt32
        var uncompressedSize: UInt32
        var offset: UInt32
    }

    private var output = Data()
    private var entries: [Entry] = []
    public var compress: Bool

    public init(compress: Bool = true) { self.compress = compress }

    // DOS date/time for 1 Jan 2020 00:00 – a fixed stamp keeps output deterministic.
    private let dosTime: UInt16 = 0
    private let dosDate: UInt16 = UInt16(((2020 - 1980) << 9) | (1 << 5) | 1)

    public mutating func add(_ name: String, data: Data) {
        let crc = CRC32.checksum(data)
        var payload = data
        var method: UInt16 = 0
        if compress, data.count > 64, let deflated = Self.deflate(data), deflated.count < data.count {
            payload = deflated
            method = 8
        }
        let nameBytes = Array(name.utf8)
        let entry = Entry(name: nameBytes, crc: crc, method: method,
                          compressedSize: UInt32(payload.count), uncompressedSize: UInt32(data.count),
                          offset: UInt32(output.count))
        // Local file header
        output.append(le32: 0x0403_4B50)
        output.append(le16: 20)                 // version needed
        output.append(le16: 0x0800)             // flags: UTF-8 names
        output.append(le16: method)
        output.append(le16: dosTime)
        output.append(le16: dosDate)
        output.append(le32: crc)
        output.append(le32: entry.compressedSize)
        output.append(le32: entry.uncompressedSize)
        output.append(le16: UInt16(nameBytes.count))
        output.append(le16: 0)                  // extra length
        output.append(contentsOf: nameBytes)
        output.append(payload)
        entries.append(entry)
    }

    public mutating func add(_ name: String, string: String) {
        add(name, data: Data(string.utf8))
    }

    public func finalize() -> Data {
        var out = output
        let cdStart = UInt32(out.count)
        for e in entries {
            out.append(le32: 0x0201_4B50)
            out.append(le16: 20)                // version made by
            out.append(le16: 20)                // version needed
            out.append(le16: 0x0800)
            out.append(le16: e.method)
            out.append(le16: dosTime)
            out.append(le16: dosDate)
            out.append(le32: e.crc)
            out.append(le32: e.compressedSize)
            out.append(le32: e.uncompressedSize)
            out.append(le16: UInt16(e.name.count))
            out.append(le16: 0)                 // extra
            out.append(le16: 0)                 // comment
            out.append(le16: 0)                 // disk number
            out.append(le16: 0)                 // internal attributes
            out.append(le32: 0)                 // external attributes
            out.append(le32: e.offset)
            out.append(contentsOf: e.name)
        }
        let cdSize = UInt32(out.count) - cdStart
        out.append(le32: 0x0605_4B50)
        out.append(le16: 0)
        out.append(le16: 0)
        out.append(le16: UInt16(entries.count))
        out.append(le16: UInt16(entries.count))
        out.append(le32: cdSize)
        out.append(le32: cdStart)
        out.append(le16: 0)
        return out
    }

    /// Raw DEFLATE (RFC 1951) — what ZIP method 8 expects.
    static func deflate(_ data: Data) -> Data? {
        #if canImport(Darwin)
        if #available(macOS 10.15, iOS 13.0, *) {
            return try? (data as NSData).compressed(using: .zlib) as Data
        }
        return nil
        #else
        return nil
        #endif
    }
}

public enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    public static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            for b in buf { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

extension Data {
    mutating func append(le16 v: UInt16) {
        append(UInt8(v & 0xFF)); append(UInt8(v >> 8))
    }
    mutating func append(le32 v: UInt32) {
        append(UInt8(v & 0xFF)); append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF)); append(UInt8(v >> 24))
    }
}
