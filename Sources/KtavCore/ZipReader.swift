import Foundation
#if canImport(Compression)
import Compression
#endif

/// Bounded ZIP reader for document packages. Only single-disk, non-encrypted, non-ZIP64
/// archives using stored or raw DEFLATE entries are accepted. No entries are extracted to disk.
public struct ZipReader {
    public static let maximumArchiveSize = 256 * 1024 * 1024
    public static let maximumEntrySize = 128 * 1024 * 1024
    public static let maximumExpandedSize = 512 * 1024 * 1024
    public static let maximumEntryCount = 16_384

    public struct Entry: Sendable {
        public let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let crc: UInt32
        let payloadStart: Int
    }

    private let bytes: [UInt8]
    public private(set) var entries: [String: Entry] = [:]
    public var names: [String] { Array(entries.keys) }

    public init?(data: Data) {
        guard data.count >= 22, data.count <= Self.maximumArchiveSize else { return nil }
        bytes = [UInt8](data)
        let n = bytes.count

        // The EOCD must end exactly at the end of the archive, including its comment.
        var eocd = -1
        var i = n - 22
        let lowest = max(0, n - 22 - 65_535)
        while i >= lowest {
            if u32(i) == 0x0605_4B50, i + 22 + Int(u16(i + 20)) == n { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0, u16(eocd + 4) == 0, u16(eocd + 6) == 0 else { return nil }
        let count = Int(u16(eocd + 10))
        let cdOffset = Int(u32(eocd + 16)), cdSize = Int(u32(eocd + 12))
        guard count == Int(u16(eocd + 8)), count <= Self.maximumEntryCount,
              cdOffset <= eocd, cdSize == eocd - cdOffset else { return nil }

        var p = cdOffset
        var totalExpanded = 0
        var ranges: [Range<Int>] = []
        for _ in 0..<count {
            guard p + 46 <= eocd, u32(p) == 0x0201_4B50 else { return nil }
            let flags = u16(p + 8), method = u16(p + 10), crc = u32(p + 16)
            // Allow compression-level flags, data descriptors and UTF-8; reject encryption,
            // patched data, masked headers and other unsupported ZIP features.
            guard flags & ~UInt16(0x080E) == 0, method == 0 || method == 8, u16(p + 34) == 0 else { return nil }
            let compressed = Int(u32(p + 20)), uncompressed = Int(u32(p + 24))
            let nameLength = Int(u16(p + 28)), extraLength = Int(u16(p + 30)), commentLength = Int(u16(p + 32))
            let local = Int(u32(p + 42))
            let next = p + 46 + nameLength + extraLength + commentLength
            guard next <= eocd, nameLength > 0, uncompressed <= Self.maximumEntrySize,
                  uncompressed <= Self.maximumExpandedSize - totalExpanded,
                  method != 0 || compressed == uncompressed,
                  (u32(p + 38) >> 16) & 0xF000 != 0xA000 else { return nil } // no symbolic links
            let nameBytes = bytes[(p + 46)..<(p + 46 + nameLength)]
            guard let name = String(bytes: nameBytes, encoding: .utf8),
                  !name.hasPrefix("/"), !name.contains("\\"), !name.contains("\0"),
                  !name.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
                  entries[name] == nil else { return nil }

            // Cross-check the local header; an independent importer may rely on either header.
            guard local + 30 <= cdOffset, u32(local) == 0x0403_4B50,
                  u16(local + 6) == flags, u16(local + 8) == method,
                  Int(u16(local + 26)) == nameLength else { return nil }
            let start = local + 30 + nameLength + Int(u16(local + 28))
            guard start <= cdOffset, compressed <= cdOffset - start,
                  bytes[(local + 30)..<(local + 30 + nameLength)].elementsEqual(nameBytes) else { return nil }
            var end = start + compressed
            if flags & 8 == 0 {
                guard u32(local + 14) == crc, Int(u32(local + 18)) == compressed,
                      Int(u32(local + 22)) == uncompressed else { return nil }
            } else {
                // Streaming ZIPs keep sizes in a trailing data descriptor (with optional signature).
                guard (u32(local + 14) == 0 || u32(local + 14) == crc),
                      (u32(local + 18) == 0 || Int(u32(local + 18)) == compressed),
                      (u32(local + 22) == 0 || Int(u32(local + 22)) == uncompressed) else { return nil }
                func matchesDescriptor(_ offset: Int) -> Bool {
                    offset + 12 <= cdOffset && u32(offset) == crc &&
                    Int(u32(offset + 4)) == compressed && Int(u32(offset + 8)) == uncompressed
                }
                if u32(end) == 0x0807_4B50, matchesDescriptor(end + 4) { end += 16 }
                else if matchesDescriptor(end) { end += 12 }
                else { return nil }
            }
            ranges.append(local..<end)
            totalExpanded += uncompressed
            entries[name] = Entry(name: name, method: method, compressedSize: compressed,
                                  uncompressedSize: uncompressed, crc: crc, payloadStart: start)
            p = next
        }
        guard p == eocd else { return nil }
        // Neither duplicate/overlapping headers nor hidden local entries may precede the directory.
        var boundary = 0
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard range.lowerBound == boundary else { return nil }
            boundary = range.upperBound
        }
        guard boundary == cdOffset else { return nil }
    }

    public func contains(_ name: String) -> Bool { entries[name] != nil }

    /// Read one entry, rejecting size discrepancies, decoder errors and CRC mismatches.
    public func contents(of name: String) -> Data? {
        guard let e = entries[name] else { return nil }
        let payload = Data(bytes[e.payloadStart..<(e.payloadStart + e.compressedSize)])
        let result = e.method == 0 ? payload : Self.inflate(payload, expectedSize: e.uncompressedSize)
        guard let result, result.count == e.uncompressedSize, CRC32.checksum(result) == e.crc else { return nil }
        return result
    }

    /// Validate every payload before handing the archive to another parser. Declared size limits
    /// alone do not protect against a stream that expands beyond its declared length.
    public func validateAllEntries() -> Bool {
        for name in entries.keys where contents(of: name) == nil { return false }
        return true
    }

    static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize >= 0, expectedSize <= maximumEntrySize, !data.isEmpty else { return nil }
        #if canImport(Compression)
        // A fixed destination of declared size + one sentinel byte detects understated size
        // without allowing the decoder to allocate an unbounded output buffer.
        var output = Data(count: expectedSize + 1)
        let capacity = output.count
        let success = data.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Bool in
            output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Bool in
                guard let src = input.bindMemory(to: UInt8.self).baseAddress,
                      let dst = destination.bindMemory(to: UInt8.self).baseAddress else { return false }
                var stream = compression_stream(dst_ptr: dst, dst_size: capacity, src_ptr: src, src_size: data.count, state: nil)
                guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return false }
                defer { compression_stream_destroy(&stream) }
                stream.src_ptr = src; stream.src_size = data.count
                stream.dst_ptr = dst; stream.dst_size = capacity
                while true {
                    let beforeInput = stream.src_size, beforeOutput = stream.dst_size
                    let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    if status == COMPRESSION_STATUS_END { return stream.src_size == 0 && stream.dst_size == 1 }
                    guard status == COMPRESSION_STATUS_OK, stream.dst_size > 0,
                          stream.src_size != beforeInput || stream.dst_size != beforeOutput else { return false }
                }
            }
        }
        guard success else { return nil }
        output.removeLast()
        return output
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
