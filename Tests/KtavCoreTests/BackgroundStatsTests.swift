import XCTest
import KtavCore

final class BackgroundStatsTests: XCTestCase {
    func testLongMixedDocument() async throws {
        let text = String(repeating: "\tטו.\tHello שָׁלוֹם בית־ספר 📝\r\n", count: 5000)
        let result = await DocumentStats.computeInBackground(text)
        let stats = try XCTUnwrap(result)
        XCTAssertEqual(stats.words, 15000)
        XCTAssertEqual(stats.hebrewWords, 10000)
        XCTAssertEqual(stats.latinWords, 5000)
        XCTAssertEqual(stats.paragraphs, 5000)
        XCTAssertEqual(stats, DocumentStats.compute(text))
    }

    func testCancelledCountDoesNotReturnPartialTotals() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await DocumentStats.computeInBackground("Hello שלום")
        }
        let result = await task.value
        XCTAssertNil(result)
    }
}
