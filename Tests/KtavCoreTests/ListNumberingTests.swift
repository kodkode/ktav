import XCTest
@testable import KtavCore

final class ListNumberingTests: XCTestCase {

    func testNestedDecimalRestartsDeeperLevels() {
        let list = ListLibrary.numbered(id: 1, style: .decimalDot)
        let items: [ListNumbering.Item?] = [
            .init(list: list, level: 0), .init(list: list, level: 1), .init(list: list, level: 1),
            nil,                                   // a plain paragraph doesn't interrupt the list
            .init(list: list, level: 0), .init(list: list, level: 1), .init(list: list, level: 2),
        ]
        XCTAssertEqual(ListNumbering.markers(for: items), ["1.", "a.", "b.", nil, "2.", "a.", "i."])
    }

    func testHebrewAndLegal() {
        let hebrew = ListLibrary.numbered(id: 2, style: .hebrewDot)
        let he = (0..<16).map { _ in ListNumbering.Item(list: hebrew, level: 0) as ListNumbering.Item? }
        let m = ListNumbering.markers(for: he)
        XCTAssertEqual(m.first!, "א.")
        XCTAssertEqual(m[9], "י.")
        XCTAssertEqual(m[14], "טו.")
        XCTAssertEqual(m[15], "טז.")

        let legal = ListLibrary.numbered(id: 3, style: .legal)
        let items: [ListNumbering.Item?] = [.init(list: legal, level: 0), .init(list: legal, level: 1),
                                            .init(list: legal, level: 2), .init(list: legal, level: 1)]
        XCTAssertEqual(ListNumbering.markers(for: items), ["1.", "1.1.", "1.1.1.", "1.2."])
    }

    func testBulletsAndFormats() {
        let b = ListLibrary.bulleted(id: 4, bullet: "➢")
        XCTAssertEqual(ListNumbering.markers(for: [.init(list: b, level: 0), .init(list: b, level: 1)]), ["➢", "◦"])
        XCTAssertEqual(ListNumbering.format(4, .upperRoman), "IV")
        XCTAssertEqual(ListNumbering.format(1994, .upperRoman), "MCMXCIV")
        XCTAssertEqual(ListNumbering.format(27, .lowerLetter), "aa")
        XCTAssertEqual(ListNumbering.format(23, .hebrew2), "אא")
        XCTAssertEqual(ListNumbering.format(7, .decimalZero), "07")
        XCTAssertEqual(ListNumbering.format(12, .ordinal), "12th")
        XCTAssertEqual(ListNumbering.format(22, .ordinal), "22nd")
    }

    func testCounterGroupsAndStartOverride() {
        var a = ListLibrary.numbered(id: 5); a.counterGroup = 100
        var b = ListLibrary.numbered(id: 6); b.counterGroup = 100      // continues list 5
        var c = ListLibrary.numbered(id: 7); c.counterGroup = 100; c.startOverrides = [0: 1]   // restarts
        let items: [ListNumbering.Item?] = [.init(list: a, level: 0), .init(list: a, level: 0),
                                            .init(list: b, level: 0), .init(list: c, level: 0), .init(list: c, level: 0)]
        XCTAssertEqual(ListNumbering.markers(for: items), ["1.", "2.", "3.", "1.", "2."])
    }

    func testBuiltInStyles() {
        let styles = WordStyles.builtIn(bodyFont: "Arial", bodySize: 11)
        XCTAssertEqual(styles.normal?.id, "Normal")
        XCTAssertEqual(styles.heading(1)?.run.fontSize, 16)
        XCTAssertEqual(styles.style(id: "Heading2")?.displayName, "Heading 2")
        let gallery = WordStyles.gallery(styles).map(\.id)
        XCTAssertEqual(Array(gallery.prefix(4)), ["Normal", "NoSpacing", "Heading1", "Heading2"])
        XCTAssertFalse(gallery.contains("Hyperlink"))
    }
}
