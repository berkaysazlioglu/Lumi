import LumiKit
import XCTest

/// Karar 142: hangi modun klasörü terminale gider.
final class ClaudeModsTests: XCTestCase {
    private let lumi = ClaudeMod(id: "lumi", name: "lumi", path: "/m/lumi", isBundled: true)
    private let mine = ClaudeMod(id: "mine", name: "mine", path: "/m/mine")
    private let other = ClaudeMod(id: "other", name: "other", path: "/m/other")

    func testWithoutConfigEntryLumiModIsOnAndUserModIsOff() {
        XCTAssertTrue(ClaudeMods.isEnabled(lumi, in: .defaults))
        XCTAssertFalse(ClaudeMods.isEnabled(mine, in: .defaults))
    }

    /// Karar 204: `image-preview` kurulu kalır ama kayıtsızken kapalıdır; kayıt
    /// (kullanıcının anahtarı) her iki yönde de kazanır.
    func testImagePreviewIsOffUntilTheUserTurnsItOn() {
        let preview = ClaudeMod(id: "image-preview", name: "image-preview", path: "/m/image-preview", isBundled: true)
        XCTAssertFalse(ClaudeMods.isEnabled(preview, in: .defaults))
        XCTAssertEqual(ClaudeMods.enabledPaths([preview, lumi], config: .defaults), ["/m/lumi"])

        var config = AppConfig.defaults
        config.claudeMods = ["image-preview": true]
        XCTAssertTrue(ClaudeMods.isEnabled(preview, in: config))
        XCTAssertEqual(ClaudeMods.enabledPaths([preview, lumi], config: config), ["/m/image-preview", "/m/lumi"])
    }

    func testEnabledPathsFollowConfigAndKeepOrder() {
        var config = AppConfig.defaults
        config.claudeMods = ["lumi": false, "mine": true]

        XCTAssertEqual(ClaudeMods.enabledPaths([lumi, mine, other], config: config), ["/m/mine"])
    }
}
