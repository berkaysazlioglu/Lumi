import CoreGraphics
import LumiKit
import LumiState
import XCTest
@testable import LumiUI

/// Sol panel sürükleme oturumu (karar 151, 162): gösterge yalnız sırayı
/// değiştiren yuvada çizilir, bırakma oturumu kapatır, listeler birbirinin
/// yükünü kabul etmez.
@MainActor
final class SidebarReorderControllerTests: XCTestCase {
    private let order = ["a", "b", "c"]

    private func makeController() -> SidebarReorderController {
        let controller = SidebarReorderController(scope: "test")
        controller.frames = [
            "a": CGRect(x: 0, y: 0, width: 200, height: 20),
            "b": CGRect(x: 0, y: 24, width: 200, height: 20),
            "c": CGRect(x: 0, y: 48, width: 200, height: 20),
        ]
        controller.viewportHeight = 200
        return controller
    }

    func testIndicatorOnlyWhereTheDropChangesTheOrder() {
        let controller = makeController()
        _ = controller.begin("a")

        controller.track(CGPoint(x: 10, y: 5), order: order)
        XCTAssertNil(controller.indicatorY, "kendi üstü — sıra değişmez")
        controller.track(CGPoint(x: 10, y: 15), order: order)
        XCTAssertNil(controller.indicatorY, "kendi altı — sıra değişmez")
        controller.track(CGPoint(x: 10, y: 40), order: order)
        XCTAssertEqual(controller.indicatorY, 46, "b ile c arası")
        controller.hideIndicator()
        XCTAssertNil(controller.indicatorY)
    }

    func testIndicatorStaysInsideTheContainer() {
        let controller = makeController()
        controller.viewportHeight = 30
        _ = controller.begin("a")

        controller.track(CGPoint(x: 10, y: 40), order: order)

        XCTAssertEqual(controller.indicatorY, 30, "kap dışındaki sınır (46) kenara kırpılır")
    }

    func testFinishReturnsMoveAndEndsSession() throws {
        let controller = makeController()
        _ = controller.begin("c")

        let move = try XCTUnwrap(controller.finish(at: CGPoint(x: 10, y: 2), order: order))

        XCTAssertEqual(move.id, "c")
        XCTAssertEqual(move.target, "a")
        XCTAssertNil(controller.dragging)
        XCTAssertNil(controller.indicatorY)
        XCTAssertNil(controller.finish(at: CGPoint(x: 10, y: 2), order: order), "oturum yokken bırakma yok")
    }

    func testNoOpDropIsRejected() {
        let controller = makeController()
        _ = controller.begin("b")

        XCTAssertNil(controller.finish(at: CGPoint(x: 10, y: 30), order: order))
        XCTAssertNil(controller.dragging)
    }

    func testEachListHasItsOwnDragType() {
        let projects = SidebarReorderController(scope: "projects")
        let navigation = SidebarReorderController(scope: "navigation")

        XCTAssertNotEqual(projects.dragType, navigation.dragType)
        XCTAssertFalse(projects.dragType.conforms(to: .text), "metin hedeflerine (terminal, başka uygulama) bırakılamaz")
        XCTAssertEqual(projects.dragType, SidebarReorderController(scope: "projects").dragType, "tür kararlıdır")
    }

    func testBeginPublishesOnlyTheListType() {
        let controller = makeController()

        let provider = controller.begin("b")

        XCTAssertEqual(provider.registeredTypeIdentifiers, [controller.dragType.identifier])
        XCTAssertEqual(controller.dragging, "b")
    }

    func testEdgeScrollingIsThrottled() {
        let controller = makeController()
        controller.viewportHeight = 60  // "c" (48–68) alt kenardan taşıyor
        _ = controller.begin("a")

        let first = controller.scrollStep(at: CGPoint(x: 10, y: 58), order: order)
        let second = controller.scrollStep(at: CGPoint(x: 10, y: 58), order: order)

        XCTAssertEqual(first, .init(id: "c", edge: .bottom))
        XCTAssertNil(second, "adımlar arasında bekleme payı var")
    }
}

/// Karar 151: sol üst bölümün bırakması kabuk üzerinden `LayoutStore`'a iner.
@MainActor
final class SidebarNavigationMoveTests: XCTestCase {
    func testMoveUsesItemKeysAndIgnoresUnknownKeys() async throws {
        let fixture = await ShellContextFixture.make()
        defer { fixture.stop() }
        let shell = fixture.context
        let before = shell.layout.sidebarNavigationItems(views: [])

        shell.moveSidebarNavigationItem("bogus", onto: SidebarNavigationItem.allTerminals.key)
        XCTAssertEqual(shell.layout.sidebarNavigationItems(views: []), before)

        let last = try XCTUnwrap(before.last)
        shell.moveSidebarNavigationItem(last.key, onto: SidebarNavigationItem.allTerminals.key)
        XCTAssertEqual(shell.layout.sidebarNavigationItems(views: []).first, last)
    }
}
