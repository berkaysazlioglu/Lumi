import LumiState
import XCTest
@testable import LumiUI

/// Karar 188: yığın sağ üst köşeye bağlıdır — en yeni toast köşeye en yakın,
/// yani en üstte durur (sağ altta en alttaydı).
@MainActor
final class ToastOverlayTests: XCTestCase {
    func testNewestToastIsDrawnFirstSoItSitsAtTheTopCorner() {
        let store = ToastStore(autoDismissAfter: 60)
        store.show(.info, title: "First")
        store.show(.error, title: "Second")
        store.show(.success, title: "Third")

        XCTAssertEqual(ToastOverlay.stackOrder(store.toasts).map(\.title), ["Third", "Second", "First"])
    }

    func testEmptyStackStaysEmpty() {
        XCTAssertTrue(ToastOverlay.stackOrder([]).isEmpty)
    }
}
