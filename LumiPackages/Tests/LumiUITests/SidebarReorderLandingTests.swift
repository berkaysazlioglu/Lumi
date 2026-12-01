import CoreGraphics
import XCTest
@testable import LumiUI

/// Karar 163 eki: bırakılan satır "iner" — sıra değişimi o an kayma
/// animasyonu almaz (satır eski yerinden kayarak gelmez), satır kısa süre
/// vurgulanır; reddedilen bırakma inmez.
@MainActor
final class SidebarReorderLandingTests: XCTestCase {
    private let order = ["a", "b", "c"]

    private func makeController(landing: Duration = .seconds(60)) -> SidebarReorderController {
        let controller = SidebarReorderController(scope: "landing-test", landingDuration: landing)
        controller.frames = [
            "a": CGRect(x: 0, y: 0, width: 200, height: 20),
            "b": CGRect(x: 0, y: 24, width: 200, height: 20),
            "c": CGRect(x: 0, y: 48, width: 200, height: 20),
        ]
        controller.viewportHeight = 200
        return controller
    }

    func testListAnimatesReordersWhenNothingIsLanding() {
        let controller = makeController()

        XCTAssertNil(controller.landed)
        XCTAssertNotNil(controller.reorderAnimation, "telefon / Move menüsü sırası kayarak iner")
    }

    func testDropLandsTheMovedRowWithoutSlideAnimation() throws {
        let controller = makeController()
        _ = controller.begin("c")

        let move = try XCTUnwrap(controller.finish(at: CGPoint(x: 10, y: 2), order: order))

        XCTAssertEqual(move.id, "c")
        XCTAssertEqual(controller.landed, "c", "bırakılan satır vurgulanır")
        XCTAssertNil(controller.reorderAnimation, "satır eski yerinden kaymaz, bırakıldığı yerde belirir")
    }

    func testRejectedDropDoesNotLand() {
        let controller = makeController()
        _ = controller.begin("a")

        XCTAssertNil(controller.finish(at: CGPoint(x: 10, y: 5), order: order), "kendi yuvası — sıra değişmez")

        XCTAssertNil(controller.landed)
        XCTAssertNotNil(controller.reorderAnimation)
    }

    func testLandingEndsAfterItsDuration() async throws {
        let controller = makeController(landing: .milliseconds(20))
        _ = controller.begin("c")
        _ = controller.finish(at: CGPoint(x: 10, y: 2), order: order)
        XCTAssertEqual(controller.landed, "c")

        let deadline = Date().addingTimeInterval(2)
        while controller.landed != nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertNil(controller.landed, "vurgu söner")
        XCTAssertNotNil(controller.reorderAnimation, "sonraki sıra değişimleri yine kayar")
    }

    func testASecondDropRestartsTheLanding() throws {
        let controller = makeController()
        _ = controller.begin("c")
        _ = controller.finish(at: CGPoint(x: 10, y: 2), order: order)
        _ = controller.begin("a")

        _ = try XCTUnwrap(controller.finish(at: CGPoint(x: 10, y: 66), order: order))

        XCTAssertEqual(controller.landed, "a", "en son bırakılan satır vurgulanır")
    }
}
