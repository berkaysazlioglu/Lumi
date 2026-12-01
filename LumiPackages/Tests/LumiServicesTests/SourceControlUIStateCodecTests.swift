import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Source Control bölümü + Changes daraltmasının iki additive `ui-state`
/// anahtarı. Round-trip `ConfigCodecIntegrityTests`'tedir; burada anahtarın
/// hiç yokken yazılmadığı ve bozuk girdinin okumayı düşürmediği kilitlenir.
final class SourceControlUIStateCodecTests: XCTestCase {
    func testDefaultsWriteNoSourceControlKeys() {
        let overlay = ConfigCodec.uiStateOverlay(.defaults)
        XCTAssertNil(overlay["sourceControlSection"])
        XCTAssertNil(overlay["sourceControlChangesCollapsed"])
    }

    func testDefaultValuesAreWrittenOnceTheKeyExists() {
        var state = UIState.defaults
        state.sourceControlSection = "changes"
        state.sourceControlChangesCollapsed = false

        let overlay = ConfigCodec.uiStateOverlay(state)

        XCTAssertEqual(overlay["sourceControlSection"] as? String, "changes")
        XCTAssertEqual(overlay["sourceControlChangesCollapsed"] as? Bool, false)
    }

    func testMissingAndMalformedValuesDecodeToNil() {
        XCTAssertNil(UIStateCodec.decode([:]).sourceControlSection)
        let decoded = UIStateCodec.decode([
            "sourceControlSection": 3,
            "sourceControlChangesCollapsed": "yes",
        ])
        XCTAssertNil(decoded.sourceControlSection)
        XCTAssertNil(decoded.sourceControlChangesCollapsed)
    }
}
