import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Karar 197: `terminalScrollSpeed` additive anahtarı — değer her zaman
/// `AppConfig.terminalScrollSpeedSteps`'ten biridir.
final class TerminalScrollSpeedConfigCodecTests: XCTestCase {
    private func decoded(_ raw: Any) -> Double {
        ConfigCodec.decodeConfig(from: ["terminalScrollSpeed": raw]).terminalScrollSpeed
    }

    func testMissingKeyDefaultsToOne() {
        XCTAssertEqual(ConfigCodec.decodeConfig(from: [:]).terminalScrollSpeed, 1)
    }

    func testKnownStepRoundTrips() {
        XCTAssertEqual(decoded(0.25), 0.25)
        XCTAssertEqual(decoded(3), 3)
    }

    func testOffStepValueSnapsToNearestStep() {
        XCTAssertEqual(decoded(1.4), 1.5)
        XCTAssertEqual(decoded(10), 3)
        XCTAssertEqual(decoded(0.01), 0.25)
    }

    func testInvalidValueFallsBackToDefault() {
        XCTAssertEqual(decoded(0), 1)
        XCTAssertEqual(decoded(-2), 1)
        XCTAssertEqual(decoded("fast"), 1)
        XCTAssertEqual(decoded(true), 1, "bool sayı sayılmaz")
    }

    func testOverlayWritesKey() {
        var config = AppConfig.defaults
        config.terminalScrollSpeed = 0.5
        XCTAssertEqual(ConfigCodec.configOverlay(config)["terminalScrollSpeed"] as? Double, 0.5)
    }
}
