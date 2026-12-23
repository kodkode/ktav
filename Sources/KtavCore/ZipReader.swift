import Foundation
#if canImport(Compression)
import Compression
#endif

/// Bounded, defensive ZIP archive reader for document packages (.docx, .odt). Nothing is ever
/// extracted to disk.
///
/// Supports the "stored" and "deflate" methods (Apple's raw-DEFLATE codec, with `Inflate` as
/// the fallback and on Linux). Malformed archives make the initializer fail instead of
/// crashing; ZIP64 archives are not supported (they never occur for documents).
///
/// The initializer checks the archive's structure without decompressing anything: size and
/// entry limits, one disk, no encryption, no symbolic links, no duplicate, absolute or "../"
/// names, local headers that agree with the directory, no overlapping entries. `contents(of:)`
/// then checks each entry's size and CRC-32 as it is read.
///
/// Deliberately tolerated, because files by real producers have them: part names with
/// backslashes (compared as "/"), unused bytes between entries (alignment padding) and after the
/// end record, names that aren't UTF-8, and an entry with an unknown compression method or with
/// two different sizes (only that entry is unreadable).
///
/// Immutable once made, apart from the (locked) record of damaged entries: one reader can be
/// shared by threads (`DocxInspector` and `DocxReader` read the same archive side by side when a
/// document opens).
public struct ZipReader: Sendable {
    /// Word's own limit for a document is 512 MB.
    public static let maximumArchiveSize = 512 << 20
    /// The largest entry that is decompressed. No part of a document comes near it; an entry
    /// that states or produces more (a "zip bomb") is refused instead of filling the memory.
    public static let maximumEntrySize = 512 << 20
    /// All entries together, decompressed.
    public static let maximumExpandedSize = 2 << 30
    public static let maximumEntryCount = 16_384

    public struct Entry: Sendable {
        public let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let crc: UInt32
        let payloadStart: Int
        /// The headers agree on the entry's sizes and its method is supported.
        let isReadable: Bool
    }

    /// Entries whose contents turned out to be damaged.
    private final class DamageRecord: @unchecked Sendable {
        private let lock = NSLock()
        private var names: Set<String> = []
        func insert(_ name: String) { lock.lock(); names.insert(name); lock.unlock() }
        var all: Set<String> { lock.lock(); defer { lock.unlock() }; return names }
    }

    private let bytes: [UInt8]
    private let damage = DamageRecord()
    public private(set) var entries: [String: Entry] = [:]
    /// The archive holds a local entry its directory doesn't list (left by a tool that edited the
    /// file in place, or hidden on purpose). Ktav never reads it; another parser might.
    public private(set) var hasUnlistedEntries = false

    public var names: [String] { Array(entries.keys) }

    /// Entries that were asked for (`contents(of:)`) and couldn't be read. A document opened from
    /// this archive misses them, so saving over the file would lose them for good.
    public var damagedEntries: Set<String> { damage.all }

    public init?(data: Data) {
        guard data.count >= 22, data.count <= Self.maximumArchiveSize else { return nil }
        bytes = [UInt8](data)
        guard let eocd = endRecord() else { return nil }
        // One disk, and the same number of entries on it as in all.
        let count = Int(u16(eocd + 10))
        let cdOffset = Int(u32(eocd + 16)), cdEnd = cdOffset + Int(u32(eocd + 12))
        guard u16(eocd + 4) == 0, u16(eocd + 6) == 0, count == Int(u16(eocd + 8)),
              count <= Self.maximumEntryCount, cdEnd <= eocd else { return nil }

        var p = cdOffset
        var totalExpanded = 0
        var ranges: [Range<Int>] = []
        var seen = Set<String>()
        for _ in 0..<count {
            guard p + 46 <= cdEnd, u32(p) == 0x0201_4B50 else { return nil }
            let flags = u16(p + 8), method = u16(p + 10), crc = u32(p + 16)
            let compressed = Int(u32(p + 20))
            var uncompressed = Int(u32(p + 24))
            let nameLength = Int(u16(p + 28)), extraLength = Int(u16(p + 30)), commentLength = Int(u16(p + 32))
            let local = Int(u32(p + 42))
            let next = p + 46 + nameLength + extraLength + commentLength
            guard next <= cdEnd, nameLength > 0, flags & Self.unsupportedFlags == 0, u16(p + 34) == 0,
                  (u32(p + 38) >> 16) & 0xF000 != 0xA000 else { return nil }   // no symbolic links
            let nameBytes = bytes[(p + 46)..<(p + 46 + nameLength)]
            // Names that aren't UTF-8 (old archivers) stay distinct as Latin-1.
            guard let name = String(bytes: nameBytes, encoding: .utf8) ?? String(bytes: nameBytes, encoding: .isoLatin1),
                  Self.isSafeName(name), seen.insert(name.replacingOccurrences(of: "\\", with: "/")).inserted,
                  entries[name] == nil else { return nil }

            // Cross-check the local header: another importer may rely on either one.
            guard local + 30 <= cdOffset, u32(local) == 0x0403_4B50,
                  u16(local + 6) & Self.unsupportedFlags == 0, u16(local + 8) == method,
                  Int(u16(local + 26)) == nameLength else { return nil }
            let start = local + 30 + nameLength + Int(u16(local + 28))
            guard start <= cdOffset, compressed <= cdOffset - start,
                  bytes[(local + 30)..<(local + 30 + nameLength)].elementsEqual(nameBytes) else { return nil }
            let end = start + compressed
            var rangeEnd = end
            let stated = localSizes(local, extra: (local + 30 + nameLength)..<start)
            var agrees = u32(local + 14) == crc && stated.compressed == compressed && stated.uncompressed == uncompressed
            if u16(local + 6) & 8 != 0 {
                // Streamed: the sizes follow the data, the local header has zeros (or the real ones).
                if let length = descriptorLength(at: end, limit: cdOffset, crc: crc, compressed: compressed, uncompressed: uncompressed) {
                    rangeEnd += length
                    agrees = (u32(local + 14) == 0 || u32(local + 14) == crc)
                        && (stated.compressed == 0 || stated.compressed == compressed)
                        && (stated.uncompressed == 0 || stated.uncompressed == uncompressed)
                } else if !agrees {
                    return nil
                }
            } else if uncompressed == 0, stated.uncompressed > 0, stated.compressed == compressed, u32(local + 14) == crc {
                // A directory that states no size: the local header's counts.
                uncompressed = stated.uncompressed
                agrees = true
            }
            if agrees {
                // The size is certain: hold it to the limits.
                guard uncompressed <= Self.maximumEntrySize,
                      uncompressed <= Self.maximumExpandedSize - totalExpanded else { return nil }
                totalExpanded += uncompressed
            }
            ranges.append(local..<rangeEnd)
            let readable = agrees && (method == 8 || (method == 0 && compressed == uncompressed))
            entries[name] = Entry(name: name, method: method, compressedSize: compressed, uncompressedSize: uncompressed,
                                  crc: crc, payloadStart: start, isReadable: readable)
            p = next
        }

        // No two entries share bytes.
        var boundary = 0
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) + [cdOffset..<cdOffset] {
            guard range.lowerBound >= boundary else { return nil }
            if containsLocalHeader(in: boundary..<range.lowerBound) { hasUnlistedEntries = true }
            boundary = range.upperBound
        }
    }

    public func contains(_ name: String) -> Bool { entries[name] != nil }

    /// The uncompressed contents of an entry, or nil if it is missing, damaged (its size or
    /// CRC-32 is wrong) or uses an unsupported compression method.
    public func contents(of name: String) -> Data? {
        guard let e = entries[name] else { return nil }
        guard let result = read(e) else {
            damage.insert(name)
            return nil
        }
        return result
    }

    private func read(_ e: Entry) -> Data? {
        guard e.isReadable else { return nil }
        if e.compressedSize == 0, e.uncompressedSize == 0 { return e.crc == 0 ? Data() : nil }
        let payload = Data(bytes[e.payloadStart..<(e.payloadStart + e.compressedSize)])
        let result = e.method == 0 ? payload : Self.inflate(payload, expectedSize: e.uncompressedSize)
        guard let result, result.count == e.uncompressedSize, CRC32.checksum(result) == e.crc else { return nil }
        return result
    }

    /// Reads every entry: for an archive about to be handed to another parser or to replace a
    /// file. (Opening a document with Ktav's own reader checks each part as it is read, without
    /// this.) An archive with entries its directory doesn't list fails too.
    public func validateAllEntries() -> Bool {
        guard !hasUnlistedEntries else { return false }
        for e in entries.values where read(e) == nil { return false }
        return true
    }

    // MARK: Structure

    /// Encryption (bits 0 and 6), patched data (5) and masked headers (13).
    private static let unsupportedFlags: UInt16 = 1 | 1 << 5 | 1 << 6 | 1 << 13

    /// Relative, without ".." or "." components. Backslashes count as separators.
    private static func isSafeName(_ name: String) -> Bool {
        let n = name.replacingOccurrences(of: "\\", with: "/")
        guard !n.hasPrefix("/"), !n.contains("\0") else { return false }
        let components = n.split(separator: "/")
        if let drive = components.first?.utf8, drive.count >= 2, drive[drive.index(after: drive.startIndex)] == 0x3A,
           (drive.first! | 0x20) >= 0x61, (drive.first! | 0x20) <= 0x7A { return false }   // "C:"
        return !components.contains { $0 == ".." || $0 == "." }
    }

    /// The end-of-central-directory record: the one whose comment ends with the archive, else the
    /// last complete one (bytes added after the archive).
    private func endRecord() -> Int? {
        let n = bytes.count
        var fallback: Int?
        var i = n - 22
        let lowest = max(0, n - 22 - 65_535)
        while i >= lowest {
            if bytes[i] == 0x50, u32(i) == 0x0605_4B50 {
                let end = i + 22 + Int(u16(i + 20))
                if end == n { return i }
                if end < n, fallback == nil { fallback = i }
            }
            i -= 1
        }
        return fallback
    }

    /// The sizes a local header states; from its ZIP64 field when the header refers to it (some
    /// streaming writers always use one).
    private func localSizes(_ local: Int, extra: Range<Int>) -> (compressed: Int, uncompressed: Int) {
        let compressed = u32(local + 18), uncompressed = u32(local + 22)
        guard compressed == .max || uncompressed == .max else { return (Int(compressed), Int(uncompressed)) }
        var i = extra.lowerBound
        while i + 4 <= extra.upperBound {
            let size = Int(u16(i + 2))
            if u16(i) == 0x0001, size >= 16, i + 4 + size <= extra.upperBound {
                return (compressed == .max ? Int(clamping: u64(i + 12)) : Int(compressed),
                        uncompressed == .max ? Int(clamping: u64(i + 4)) : Int(uncompressed))
            }
            i += 4 + size
        }
        return (Int(compressed), Int(uncompressed))
    }

    /// The length of the data descriptor at `offset` (with or without its signature, with 32- or
    /// 64-bit sizes); nil when there is none that matches.
    private func descriptorLength(at offset: Int, limit: Int, crc: UInt32, compressed: Int, uncompressed: Int) -> Int? {
        func matches(_ o: Int, wide: Bool) -> Bool {
            guard o + (wide ? 20 : 12) <= limit, u32(o) == crc else { return false }
            return wide ? u64(o + 4) == UInt64(compressed) && u64(o + 12) == UInt64(uncompressed)
                : Int(u32(o + 4)) == compressed && Int(u32(o + 8)) == uncompressed
        }
        if offset + 4 <= limit, u32(offset) == 0x0807_4B50 {
            if matches(offset + 4, wide: false) { return 16 }
            if matches(offset + 4, wide: true) { return 24 }
        }
        if matches(offset, wide: false) { return 12 }
        if matches(offset, wide: true) { return 20 }
        return nil
    }

    private func containsLocalHeader(in range: Range<Int>) -> Bool {
        guard range.count >= 30 else { return false }
        for i in range.lowerBound...(range.upperBound - 30) where bytes[i] == 0x50 {
            if u32(i) == 0x0403_4B50 { return true }
        }
        return false
    }

    // MARK: Decompression

    /// `expectedSize` is the size the headers state. The output is never larger, and an entry
    /// that turns out smaller is damaged as well.
    static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize >= 0, expectedSize <= maximumEntrySize, !data.isEmpty else { return nil }
        #if canImport(Compression)
        var tooLarge = false
        let out = appleInflate(data, limit: expectedSize, tooLarge: &tooLarge)
        if tooLarge { return nil }
        #else
        let out: Data? = nil
        #endif
        // Linux (unit tests), or Apple's codec refused the data: our own decoder.
        guard let out = out ?? Inflate.decompress(data, expectedSize: max(1, expectedSize)),
              out.count == expectedSize else { return nil }
        return out
    }

    #if canImport(Compression)
    /// Apple's codec (COMPRESSION_ZLIB is raw DEFLATE, RFC 1951, which is what ZIP uses), run as
    /// a stream so that it stops once the output would pass `limit` (`tooLarge`). nil otherwise:
    /// the codec refused the data.
    private static func appleInflate(_ data: Data, limit: Int, tooLarge: inout Bool) -> Data? {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(stream) }
        let chunk = 1 << 16
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let source = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            var out = Data()
            out.reserveCapacity(min(limit, raw.count * 4))
            stream.pointee.src_ptr = source
            stream.pointee.src_size = raw.count
            while true {
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunk
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - stream.pointee.dst_size
                guard status != COMPRESSION_STATUS_ERROR else { return nil }
                guard out.count + produced <= limit else { tooLarge = true; return nil }
                out.append(buffer, count: produced)
                if status == COMPRESSION_STATUS_END { return out }
                if produced == 0 { return nil }   // the stream stops short of its end
            }
        }
    }
    #endif

    private func u16(_ i: Int) -> UInt16 {
        guard i >= 0, i + 1 < bytes.count else { return 0 }
        return UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
    }

    private func u32(_ i: Int) -> UInt32 {
        guard i >= 0, i + 3 < bytes.count else { return 0 }
        return UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
    }

    private func u64(_ i: Int) -> UInt64 { UInt64(u32(i)) | UInt64(u32(i + 4)) << 32 }
}
