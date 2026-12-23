import Foundation

/// A small, safe raw-DEFLATE (RFC 1951) decoder, modeled on zlib's reference "puff" decoder.
///
/// Used by `ZipReader` where Apple's Compression codec isn't available (Linux, for the unit
/// tests) and as a fallback if it fails. Malformed input returns nil; it never traps.
enum Inflate {

    struct Failure: Error {}

    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)   // number of codes of each length
        var symbols: [Int]

        init?(lengths: ArraySlice<Int>) {
            symbols = [Int](repeating: 0, count: lengths.count)
            for l in lengths { counts[l] += 1 }
            if counts[0] == lengths.count { return }   // no codes: allowed (decode will fail if used)
            var left = 1
            for len in 1...15 {
                left <<= 1
                left -= counts[len]
                if left < 0 { return nil }             // over-subscribed
            }
            var offs = [Int](repeating: 0, count: 16)
            for len in 1..<15 { offs[len + 1] = offs[len] + counts[len] }
            for (i, l) in lengths.enumerated() where l != 0 {
                symbols[offs[l]] = i
                offs[l] += 1
            }
        }
    }

    private struct State {
        let input: [UInt8]
        var pos = 0
        var bitBuf = 0
        var bitCount = 0
        var out: [UInt8] = []

        init(_ input: [UInt8], expected: Int) {
            self.input = input
            out.reserveCapacity(max(0, min(expected, 512 << 20)))
        }

        mutating func bits(_ need: Int) throws -> Int {
            var val = bitBuf
            while bitCount < need {
                guard pos < input.count else { throw Failure() }
                val |= Int(input[pos]) << bitCount
                pos += 1
                bitCount += 8
            }
            bitBuf = val >> need
            bitCount -= need
            return val & ((1 << need) - 1)
        }

        mutating func decode(_ h: Huffman) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1...15 {
                code |= try bits(1)
                let count = h.counts[len]
                if code - count < first { return h.symbols[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw Failure()
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    private static let fixed: (Huffman, Huffman) = {
        var lengths = [Int](repeating: 8, count: 288)
        for i in 144..<256 { lengths[i] = 9 }
        for i in 256..<280 { lengths[i] = 7 }
        let lit = Huffman(lengths: lengths[...])!
        let dist = Huffman(lengths: [Int](repeating: 5, count: 30)[...])!
        return (lit, dist)
    }()

    /// Decompresses raw DEFLATE data. `expectedSize` (from the ZIP directory) caps the output;
    /// without one (0) `ZipReader.maximumEntrySize` does.
    static func decompress(_ data: Data, expectedSize: Int) -> Data? {
        let limit = expectedSize > 0 ? expectedSize : ZipReader.maximumEntrySize
        var s = State([UInt8](data), expected: expectedSize)
        do {
            var last = 0
            repeat {
                last = try s.bits(1)
                let type = try s.bits(2)
                switch type {
                case 0: try stored(&s)
                case 1: try codes(&s, fixed.0, fixed.1, limit: limit)
                case 2:
                    let (lit, dist) = try dynamicTables(&s)
                    try codes(&s, lit, dist, limit: limit)
                default: return nil
                }
                if s.out.count > limit { return nil }
            } while last == 0
        } catch {
            return nil
        }
        return Data(s.out)
    }

    private static func stored(_ s: inout State) throws {
        s.bitBuf = 0
        s.bitCount = 0
        guard s.pos + 4 <= s.input.count else { throw Failure() }
        let len = Int(s.input[s.pos]) | Int(s.input[s.pos + 1]) << 8
        let nlen = Int(s.input[s.pos + 2]) | Int(s.input[s.pos + 3]) << 8
        guard len == (~nlen & 0xFFFF) else { throw Failure() }
        s.pos += 4
        guard s.pos + len <= s.input.count else { throw Failure() }
        s.out.append(contentsOf: s.input[s.pos..<(s.pos + len)])
        s.pos += len
    }

    private static func codes(_ s: inout State, _ lit: Huffman, _ dist: Huffman, limit: Int) throws {
        while true {
            var symbol = try s.decode(lit)
            if symbol < 256 {
                s.out.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                symbol -= 257
                guard symbol < 29 else { throw Failure() }
                let len = lengthBase[symbol] + (try s.bits(lengthExtra[symbol]))
                let dsym = try s.decode(dist)
                guard dsym < 30 else { throw Failure() }
                let d = distBase[dsym] + (try s.bits(distExtra[dsym]))
                guard d <= s.out.count else { throw Failure() }
                let start = s.out.count - d
                for i in 0..<len { s.out.append(s.out[start + i]) }
            }
            if s.out.count > limit { throw Failure() }
        }
    }

    private static func dynamicTables(_ s: inout State) throws -> (Huffman, Huffman) {
        let nlen = try s.bits(5) + 257
        let ndist = try s.bits(5) + 1
        let ncode = try s.bits(4) + 4
        guard nlen <= 286, ndist <= 30 else { throw Failure() }
        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var lengths = [Int](repeating: 0, count: 320)
        for i in 0..<ncode { lengths[order[i]] = try s.bits(3) }
        guard let lencode = Huffman(lengths: lengths[0..<19]) else { throw Failure() }
        var index = 0
        while index < nlen + ndist {
            var symbol = try s.decode(lencode)
            if symbol < 16 {
                lengths[index] = symbol
                index += 1
            } else {
                var len = 0
                if symbol == 16 {
                    guard index > 0 else { throw Failure() }
                    len = lengths[index - 1]
                    symbol = 3 + (try s.bits(2))
                } else if symbol == 17 {
                    symbol = 3 + (try s.bits(3))
                } else {
                    symbol = 11 + (try s.bits(7))
                }
                guard index + symbol <= nlen + ndist else { throw Failure() }
                for _ in 0..<symbol { lengths[index] = len; index += 1 }
            }
        }
        guard lengths[256] != 0,
              let lit = Huffman(lengths: lengths[0..<nlen]),
              let dist = Huffman(lengths: lengths[nlen..<(nlen + ndist)]) else { throw Failure() }
        return (lit, dist)
    }
}
