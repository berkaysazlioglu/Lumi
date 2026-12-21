import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Karar 206: `terminalFontLigatures` additive anahtarı — yoksa kapalı.
final class TerminalFontLigaturesConfigCodecTests: XCTestCase {
    func testMissingKeyDefaultsToOff() {
        XCTAssertFalse(ConfigCodec.decodeConfig(from: [:]).terminalFontLigatures)
        XCTAssertFalse(AppConfig.defaults.terminalFontLigatures)
    }

    func testValueRoundTrips() {
        XCTAssertTrue(ConfigCodec.decodeConfig(from: ["terminalFontLigatures": true]).terminalFontLigatures)
        var config = AppConfig.defaults
        config.terminalFontLigatures = true
        XCTAssertEqual(ConfigCodec.configOverlay(config)["terminalFontLigatures"] as? Bool, true)
    }

    func testNonBoolValueIsIgnored() {
        XCTAssertFalse(ConfigCodec.decodeConfig(from: ["terminalFontLigatures": "yes"]).terminalFontLigatures)
    }
}
