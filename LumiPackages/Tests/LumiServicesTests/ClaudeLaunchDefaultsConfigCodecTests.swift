import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Karar 208: `claudeDefaultModel` / `claudeDefaultEffort` additive anahtarları —
/// yoksa ya da tanınmıyorsa seçilmedi (`nil`), seçilmemiş değer `null` yazılır.
final class ClaudeLaunchDefaultsConfigCodecTests: XCTestCase {
    func testMissingKeysMeanNotChosen() {
        let config = ConfigCodec.decodeConfig(from: [:])

        XCTAssertNil(config.claudeDefaultModel)
        XCTAssertNil(config.claudeDefaultEffort)
        XCTAssertEqual(AppConfig.defaults.claudeLaunchDefaults, .none)
    }

    func testValuesRoundTrip() {
        let decoded = ConfigCodec.decodeConfig(from: ["claudeDefaultModel": "fable", "claudeDefaultEffort": "xhigh"])
        XCTAssertEqual(decoded.claudeLaunchDefaults, ClaudeLaunchDefaults(model: .fable, effort: .xhigh))

        let overlay = ConfigCodec.configOverlay(decoded)
        XCTAssertEqual(overlay["claudeDefaultModel"] as? String, "fable")
        XCTAssertEqual(overlay["claudeDefaultEffort"] as? String, "xhigh")
    }

    /// Anahtarı silmek ham-dict merge'inde eski seçimi diskte bırakırdı (karar 9).
    func testNotChosenIsWrittenAsNull() {
        let overlay = ConfigCodec.configOverlay(.defaults)

        XCTAssertTrue(overlay["claudeDefaultModel"] is NSNull)
        XCTAssertTrue(overlay["claudeDefaultEffort"] is NSNull)
    }

    func testUnknownOrMistypedValuesAreIgnored() {
        let config = ConfigCodec.decodeConfig(from: ["claudeDefaultModel": "gpt", "claudeDefaultEffort": 3])

        XCTAssertNil(config.claudeDefaultModel)
        XCTAssertNil(config.claudeDefaultEffort)
    }
}
