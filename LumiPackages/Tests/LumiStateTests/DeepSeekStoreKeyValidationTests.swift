import Foundation
import LumiKit
@testable import LumiState
import LumiTestSupport
import XCTest

/// Settings ▸ Agent ▸ DeepSeek: kurulum butonu pasifken UI sebebini
/// söyleyebilsin diye taslak anahtarın reddedildiği store'dan okunur.
@MainActor
final class DeepSeekStoreKeyValidationTests: XCTestCase {
    private func makeStore() -> DeepSeekStore {
        DeepSeekStore(service: FakeDeepSeekEnvironmentService(apiKey: nil), toasts: ToastStore(autoDismissAfter: 60))
    }

    func testEmptyDraftIsNotRejected() {
        let store = makeStore()
        store.apiKeyDraft = "   "
        XCTAssertFalse(store.isDraftKeyRejected, "boş alan hata değil, yalnız kurulamaz")
        XCTAssertFalse(store.canInstall)
    }

    func testDraftWithShellCharactersIsRejected() {
        let store = makeStore()
        for key in ["sk-a b", "sk-\"x\"", "sk-$HOME", "sk-a\\b", "sk-`id`"] {
            store.apiKeyDraft = key
            XCTAssertTrue(store.isDraftKeyRejected, "\(key) reddedilmeliydi")
            XCTAssertFalse(store.canInstall)
        }
    }

    func testValidDraftIsAccepted() {
        let store = makeStore()
        store.apiKeyDraft = "  sk-valid123  "
        XCTAssertFalse(store.isDraftKeyRejected)
        XCTAssertTrue(store.canInstall)
    }
}
