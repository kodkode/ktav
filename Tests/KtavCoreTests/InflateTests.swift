import XCTest
@testable import KtavCore

final class InflateTests: XCTestCase {
    private func hex(_ s: String) -> Data {
        var d = Data(); var i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
        return d
    }

    func testDynamicHuffmanStream() {
        // Python: zlib.compressobj(9, DEFLATED, -15) of mixed Hebrew/English text.
        let comp = hex("bbbef2fa9ceb53afcf55b8be0848cd01321e354c51f048cdc9c9d75108cf2f4a5154b83eaa6454c9a8925125a34aa8a7c4d1c9d9c5d5cdddc3d3cbdbc7d7cf3f2030283824342c3c22326a54665466546654665466546654665466546654665466b0c80000")
        let out = Inflate.decompress(comp, expectedSize: 4400)
        XCTAssertEqual(out?.count, 4400)
        let expected = String(repeating: "שלום עולם — Hello, Word! ", count: 40) + String((0..<3000).map { Character(UnicodeScalar(65 + $0 % 26)!) })
        XCTAssertEqual(out.map { String(decoding: $0, as: UTF8.self) }, expected)
    }

    func testStoredAndFixedBlocksAndGarbage() {
        // stored block: BFINAL=1, BTYPE=00, LEN=5, NLEN=~5, "hello"
        let stored = Data([0x01, 0x05, 0x00, 0xFA, 0xFF] + Array("hello".utf8))
        XCTAssertEqual(Inflate.decompress(stored, expectedSize: 5), Data("hello".utf8))
        // fixed Huffman: zlib.compressobj(level=1, wbits=-15) of "a" gives 4b 04 00
        XCTAssertEqual(Inflate.decompress(Data([0x4B, 0x04, 0x00]), expectedSize: 1), Data("a".utf8))
        XCTAssertNil(Inflate.decompress(Data([0xFF, 0xFF, 0xFF, 0xFF]), expectedSize: 10))
        XCTAssertNil(Inflate.decompress(Data(), expectedSize: 10))
    }
}
