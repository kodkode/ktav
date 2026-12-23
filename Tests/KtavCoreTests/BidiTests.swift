import XCTest
@testable import KtavCore

final class BidiTests: XCTestCase {
    func testFirstStrong() {
        XCTAssertEqual(BidiDetector.firstStrongDirection("שלום world"), .rightToLeft)
        XCTAssertEqual(BidiDetector.firstStrongDirection("Hello עולם"), .leftToRight)
        XCTAssertEqual(BidiDetector.firstStrongDirection("123, (שלום)"), .rightToLeft)
        XCTAssertEqual(BidiDetector.firstStrongDirection("  42 !"), .neutral)
        XCTAssertEqual(BidiDetector.firstStrongDirection("\u{200F}abc"), .rightToLeft)
        // Niqqud is a combining mark, not a strong character
        XCTAssertEqual(BidiDetector.firstStrongDirection("\u{05B8}abc"), .leftToRight)
    }

    func testMixedAndRatio() {
        XCTAssertTrue(BidiDetector.isMixed("אני אוהב Swift"))
        XCTAssertFalse(BidiDetector.isMixed("רק עברית 123"))
        XCTAssertEqual(BidiDetector.rtlRatio("אב cd"), 0.5, accuracy: 0.001)
        XCTAssertTrue(BidiDetector.containsHebrew("abc ש"))
        XCTAssertFalse(BidiDetector.containsHebrew("مرحبا"))
        XCTAssertTrue(BidiDetector.containsRTL("مرحبا"))
    }

    func testScriptRunsInRTLParagraph() {
        let runs = BidiDetector.scriptRuns("שלום Hello עולם 2026", paragraphIsRTL: true)
        XCTAssertEqual(runs.map(\.isRTL), [true, false, true])
        XCTAssertEqual(runs.map(\.text), ["שלום ", "Hello", " עולם 2026"])
        // Neutrals between English and Hebrew follow the paragraph (UBA N2): "(abc)" keeps its brackets RTL.
        XCTAssertEqual(BidiDetector.scriptRuns("שלום (abc) עולם", paragraphIsRTL: true).map(\.text),
                       ["שלום (", "abc", ") עולם"])
        // Final full stop after English at the end of a Hebrew paragraph stays RTL.
        XCTAssertEqual(BidiDetector.scriptRuns("אני משתמש ב-Word.", paragraphIsRTL: true).map(\.text),
                       ["אני משתמש ב-", "Word", "."])
    }

    func testScriptRunsInLTRParagraph() {
        let runs = BidiDetector.scriptRuns("Hello שלום עולם, ok", paragraphIsRTL: false)
        XCTAssertEqual(runs.map(\.text), ["Hello ", "שלום עולם", ", ok"])
        XCTAssertEqual(BidiDetector.scriptRuns("Swift 5.10 is", paragraphIsRTL: true).map(\.text), ["Swift 5.10 is"])
        XCTAssertEqual(BidiDetector.scriptRuns("  ").map(\.isRTL), [false])
        XCTAssertEqual(BidiDetector.scriptRuns("  ", paragraphIsRTL: true).map(\.isRTL), [true])
        XCTAssertTrue(BidiDetector.scriptRuns("").isEmpty)
    }

    func testNiqqudStaysWithItsLetter() {
        // A pointed final letter before English text in an LTR paragraph: the mark must not be split off.
        let runs = BidiDetector.scriptRuns("שָׁלוֹם abc", paragraphIsRTL: false)
        XCTAssertEqual(runs.first?.text, "שָׁלוֹם")
        XCTAssertTrue(runs.first!.isRTL)
    }

    func testIsolatesAndHebrewPunctuation() {
        XCTAssertEqual(BidiDetector.firstStrongDirection("\u{2067}שלום\u{2069} hello"), .leftToRight)
        XCTAssertEqual(BidiDetector.firstStrongDirection("\u{202B}abc"), .leftToRight)   // RLE is ignored (X9)
        XCTAssertEqual(BidiDetector.firstStrongDirection("״abc"), .rightToLeft)            // gershayim is class R
        XCTAssertEqual(BidiDetector.firstStrongDirection("־abc"), .rightToLeft)            // maqaf is class R
        XCTAssertEqual(BidiDetector.firstStrongDirection("123 ٤٥ !"), .neutral)
    }
}

final class StatsTests: XCTestCase {
    func testHebrewWordCount() {
        let s = DocumentStats.compute("צה״ל הוא בית־ספר.\nHello world!\n\n")
        XCTAssertEqual(s.words, 5)   // צה״ל · הוא · בית־ספר · Hello · world
        XCTAssertEqual(s.paragraphs, 2)
        XCTAssertEqual(s.hebrewWords, 3)
        XCTAssertEqual(s.latinWords, 2)
    }

    func testListMarkersAreNotCounted() {
        let s = DocumentStats.compute("\tא.\tשלום עולם\n\t12.\tHello\n\t•\tx")
        XCTAssertEqual(s.words, 4)
        XCTAssertEqual(s.hebrewWords, 2)
        XCTAssertEqual(s.characters, 9 + 5 + 1)
        XCTAssertEqual(s.paragraphs, 3)
    }

    func testPageBreaksSeparateParagraphs() {
        let s = DocumentStats.compute("abc\u{000C}\ndef")
        XCTAssertEqual(s.paragraphs, 2)
        XCTAssertEqual(s.words, 2)
    }

    func testCharacters() {
        let s = DocumentStats.compute("אב גד\nx")
        XCTAssertEqual(s.characters, 6)
        XCTAssertEqual(s.charactersNoSpaces, 5)
        XCTAssertEqual(DocumentStats.compute("").words, 0)
        XCTAssertEqual(DocumentStats.compute(" - ").words, 0)
        XCTAssertEqual(DocumentStats.compute("a\u{FFFC}b").words, 2)
    }
}

final class NumeralsAndListsTests: XCTestCase {
    func testLetters() {
        XCTAssertEqual(HebrewNumerals.letters(1), "א")
        XCTAssertEqual(HebrewNumerals.letters(10), "י")
        XCTAssertEqual(HebrewNumerals.letters(11), "יא")
        XCTAssertEqual(HebrewNumerals.letters(15), "טו")
        XCTAssertEqual(HebrewNumerals.letters(16), "טז")
        XCTAssertEqual(HebrewNumerals.letters(115), "קטו")
        XCTAssertEqual(HebrewNumerals.letters(500), "תק")
        XCTAssertEqual(HebrewNumerals.letters(787), "תשפז")
        XCTAssertEqual(HebrewNumerals.letters(0), "")
    }

    func testFormatted() {
        XCTAssertEqual(HebrewNumerals.formatted(1), "א׳")
        XCTAssertEqual(HebrewNumerals.formatted(15), "ט״ו")
        XCTAssertEqual(HebrewNumerals.formatted(30), "ל׳")
        XCTAssertEqual(HebrewNumerals.formatted(5787), "ה׳תשפ״ז")
    }

    func testListMarkers() {
        XCTAssertEqual(ListMarker.prefix(.hebrew, index: 2), "\tב.\t")
        XCTAssertEqual(ListMarker.parse("\t•\tשלום"), ParsedListItem(kind: .bullet, index: 1, prefixUTF16Length: 3))
        XCTAssertEqual(ListMarker.parse("\t12.\tTwelve")?.index, 12)
        XCTAssertEqual(ListMarker.parse("\tיא.\tאחד עשר")?.kind, .hebrew)
        XCTAssertEqual(ListMarker.parse("\tיא.\tאחד עשר")?.index, 11)
        XCTAssertNil(ListMarker.parse("plain"))
        XCTAssertNil(ListMarker.parse("\tהערה.\tטקסט"))   // a Hebrew word, not a numeral
        XCTAssertNil(ListMarker.parse("\tיה.\tטקסט"))     // 15 is written טו, never יה
        XCTAssertNil(ListMarker.parse("\tword\ttext"))
        for n in 1...120 {
            let p = ListMarker.parse(ListMarker.prefix(.hebrew, index: n) + "x")
            XCTAssertEqual(p?.index, n, "Hebrew list round trip for \(n)")
        }
    }
}

final class GeometryAndMiscTests: XCTestCase {
    func testPaper() {
        let a4 = PageGeometry(paper: .a4)
        XCTAssertEqual(a4.paper, .a4)
        XCTAssertEqual(a4.orientation, .portrait)
        let land = a4.with(orientation: .landscape)
        XCTAssertEqual(land.orientation, .landscape)
        XCTAssertEqual(land.paper, .a4)
        XCTAssertEqual(a4.contentWidth, 595.28 - 144, accuracy: 0.01)
        XCTAssertEqual(PaperSize.defaultFor(regionCode: "IL"), .a4)
        XCTAssertEqual(PaperSize.defaultFor(regionCode: "US"), .letter)
        XCTAssertEqual(MeasurementUnit.centimeters.toPoints(2.54), 72, accuracy: 0.001)
        XCTAssertEqual(PageGeometry.twips(72), 1440)
    }

    func testFontSubstitution() {
        let installed: Set<String> = ["New Peninim MT", "Arial", "Times New Roman"]
        XCTAssertEqual(FontSubstitution.resolve("David", isAvailable: installed.contains), "New Peninim MT")
        XCTAssertEqual(FontSubstitution.resolve("Arial", isAvailable: installed.contains), "Arial")
        XCTAssertEqual(FontSubstitution.resolve("Unknown Font", isAvailable: installed.contains), "Arial")
        XCTAssertEqual(FontSubstitution.candidates(for: "Miriam").first, "Miriam")
    }

    func testColor() {
        XCTAssertEqual(HexColor(hex: "#1F3864")?.hex, "1F3864")
        XCTAssertNil(HexColor(hex: "zz"))
        XCTAssertTrue(HexColor(red: 0, green: 0, blue: 0).isNearBlack)
    }

    func testHeaderFooter() {
        var hf = HeaderFooterSettings()
        hf.headerText = "דוח שנתי"
        hf.pageNumberPosition = .footerCenter
        hf.pageNumberFormat = "עמוד {page} מתוך {pages}"
        XCTAssertEqual(hf.slots(header: true, pageIndex: 0, pageCount: 3), ["", "דוח שנתי", ""])
        XCTAssertEqual(hf.slots(header: false, pageIndex: 1, pageCount: 3), ["", "עמוד 2 מתוך 3", ""])
        hf.differentFirstPage = true
        XCTAssertEqual(hf.slots(header: false, pageIndex: 0, pageCount: 3), ["", "", ""])
        XCTAssertEqual(HeaderFooterSettings.pieces("Page {page} of {pages}"),
                       [.text("Page "), .pageField, .text(" of "), .pageCountField])
        XCTAssertEqual(HeaderFooterSettings.pieces("{pages}{page}"), [.pageCountField, .pageField])
        XCTAssertEqual(HeaderFooterSettings.pieces("x"), [.text("x")])
    }

    func testDates() {
        // 31 Oct 2026 = 20 Heshvan 5787
        var comps = DateComponents(); comps.year = 2026; comps.month = 10; comps.day = 31; comps.hour = 12
        var greg = Calendar(identifier: .gregorian); greg.timeZone = TimeZone(identifier: "UTC")!
        let date = greg.date(from: comps)!
        let heb = DateText.hebrewCalendar(date, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(heb, "כ׳ בחשון ה׳תשפ״ז")
        XCTAssertFalse(DateText.gregorian(date, localeIdentifier: "en_US").isEmpty)
        XCTAssertTrue(DateText.isHebrewLeapYear(5784))
        XCTAssertFalse(DateText.isHebrewLeapYear(5785))
    }

    func testSettingsLanguage() {
        let d = UserDefaults(suiteName: "ktav-tests-\(UUID().uuidString)")!
        let s = KtavSettings(defaults: d)
        XCTAssertEqual(s.defaultFontFamily, "Arial")
        s.uiLanguage = .hebrew
        XCTAssertEqual(d.stringArray(forKey: "AppleLanguages"), ["he"])
        s.uiLanguage = .system
        XCTAssertNil(d.persistentDomain(forName: "x")?["AppleLanguages"])
    }

    func testHebrewUserDetection() {
        XCTAssertTrue(KtavSettings.isHebrewUser(region: "IL", systemLanguages: ["en-US"]))
        XCTAssertTrue(KtavSettings.isHebrewUser(region: "US", systemLanguages: ["en-US", "he-IL"]))
        XCTAssertFalse(KtavSettings.isHebrewUser(region: "US", systemLanguages: ["en-US", "fr-FR"]))
    }

    func testCRC() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
    }
}
