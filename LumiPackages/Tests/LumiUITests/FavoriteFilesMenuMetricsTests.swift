import XCTest
@testable import LumiUI

/// Top bar `Files` listesinin kaydırmasız yüksekliği (karar 107).
@MainActor
final class FavoriteFilesMenuMetricsTests: XCTestCase {
    override func tearDown() {
        Theme.uiScale = 1
    }

    func testEmptyListHasNoHeight() {
        XCTAssertEqual(FavoriteFileRowMetrics.listHeight(rowCount: 0), 0)
    }

    func testSingleRowIsExactlyOneRowTall() {
        XCTAssertEqual(FavoriteFileRowMetrics.listHeight(rowCount: 1), FavoriteFileRowMetrics.height)
    }

    func testRowSpacingIsCountedSoTheLastRowIsNotClipped() {
        let rows = 5
        let expected = CGFloat(rows) * FavoriteFileRowMetrics.height
            + CGFloat(rows - 1) * FavoriteFileRowMetrics.spacing
        XCTAssertEqual(FavoriteFileRowMetrics.listHeight(rowCount: rows), expected)
        XCTAssertGreaterThan(
            FavoriteFileRowMetrics.listHeight(rowCount: rows),
            CGFloat(rows) * FavoriteFileRowMetrics.height,
            "eski hesap aradaki boşlukları atlıyordu"
        )
    }
}
