@testable import LumiUI
import XCTest

/// Remote route'unun `ProgressView` yerine kullandığı gösterge: dönüş duvar
/// saatinden türer ve her zaman bir tam turun içinde kalır.
@MainActor
final class LumiSpinnerTests: XCTestCase {
    func testOneTurnPerPeriod() {
        let period = LumiSpinner.period
        XCTAssertEqual(LumiSpinner.angle(at: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(LumiSpinner.angle(at: period / 4), 90, accuracy: 1e-9)
        XCTAssertEqual(LumiSpinner.angle(at: period / 2), 180, accuracy: 1e-9)
        XCTAssertEqual(LumiSpinner.angle(at: period), 0, accuracy: 1e-9, "tur sarar")
    }

    func testAngleStaysWithinOneTurn() {
        for step in -50...50 {
            let angle = LumiSpinner.angle(at: LumiSpinner.period * Double(step) / 7)
            XCTAssertGreaterThanOrEqual(angle, 0)
            XCTAssertLessThan(angle, 360)
        }
    }

    /// Yay tam halka değildir (dönüş görünsün) ve arka halka yaydan sönüktür.
    func testArcIsPartialAndTrackIsDimmer() {
        XCTAssertGreaterThan(LumiSpinner.arcFraction, 0)
        XCTAssertLessThan(LumiSpinner.arcFraction, 1)
        XCTAssertLessThan(LumiSpinner.trackOpacity, 1)
    }
}
