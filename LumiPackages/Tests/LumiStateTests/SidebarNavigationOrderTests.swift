import XCTest
import LumiKit
@testable import LumiState

/// Karar 151: sol üst bölümün (All Terminals / view'lar / Remote) sırası.
final class SidebarNavigationOrderTests: XCTestCase {
    private let first = CustomViewID(rawValue: "a")
    private let second = CustomViewID(rawValue: "b")
    private let third = CustomViewID(rawValue: "c")

    func testKeysRoundTrip() {
        let items: [SidebarNavigationItem] = [.allTerminals, .customView(first), .section(.remote)]
        XCTAssertEqual(items.map(\.key), ["allTerminals", "view:a", "remote"])
        XCTAssertEqual(items.map(\.key).compactMap(SidebarNavigationItem.init(key:)), items)
        XCTAssertNil(SidebarNavigationItem(key: "view:"))
        XCTAssertNil(SidebarNavigationItem(key: "some dragged text"))
    }

    func testUnsortedSectionUsesDefaultLayout() {
        XCTAssertEqual(
            SidebarNavigationOrder.resolve(saved: [], views: [first, second]),
            [.allTerminals, .customView(first), .customView(second), .section(.remote)]
        )
    }

    /// Silinen view ve bozuk/tekrarlı anahtarlar düşer.
    func testStaleAndInvalidKeysAreDropped() {
        XCTAssertEqual(
            SidebarNavigationOrder.resolve(
                saved: ["remote", "view:gone", "junk", "remote", "allTerminals"],
                views: []
            ),
            [.section(.remote), .allTerminals]
        )
    }

    /// Karar 198: kaldırılan Tasks / Prompts satırlarının kayıtlı anahtarları
    /// okunmaz; kalan satırların göreli sırası korunur.
    func testRetiredTasksAndPromptsKeysAreDropped() {
        XCTAssertNil(SidebarNavigationItem(key: "tasks"))
        XCTAssertNil(SidebarNavigationItem(key: "prompts"))
        XCTAssertEqual(
            SidebarNavigationOrder.resolve(
                saved: ["tasks", "view:a", "remote", "prompts", "allTerminals"],
                views: [first]
            ),
            [.customView(first), .section(.remote), .allTerminals]
        )
    }

    /// Yeni doğan view varsayılan düzendeki öncülünün (son view) arkasına girer.
    func testNewViewLandsNextToItsPredecessor() {
        let saved = ["view:a", "remote", "view:b", "allTerminals"]
        XCTAssertEqual(
            SidebarNavigationOrder.resolve(saved: saved, views: [first, second, third]),
            [.customView(first), .section(.remote), .customView(second), .customView(third), .allTerminals]
        )
    }

    /// Kayıtta olmayan bölüm varsayılan düzendeki öncülünün — son view'ın —
    /// hemen arkasına girer.
    func testMissingSectionLandsAfterItsDefaultPredecessor() {
        XCTAssertEqual(
            SidebarNavigationOrder.resolve(saved: ["view:a", "allTerminals"], views: [first]),
            [.customView(first), .section(.remote), .allTerminals]
        )
    }

    /// Öncülü kayıtta olmayan satır başa girer.
    func testItemWithoutPlacedPredecessorGoesFirst() {
        XCTAssertEqual(
            SidebarNavigationOrder.resolve(saved: ["remote"], views: [first]),
            [.allTerminals, .customView(first), .section(.remote)]
        )
    }

    func testMovingDownLandsAfterTargetAndUpBeforeIt() {
        let items: [SidebarNavigationItem] = [.allTerminals, .customView(first), .customView(second), .section(.remote)]
        XCTAssertEqual(
            SidebarNavigationOrder.moving(.allTerminals, onto: .customView(second), in: items),
            [.customView(first), .customView(second), .allTerminals, .section(.remote)]
        )
        XCTAssertEqual(
            SidebarNavigationOrder.moving(.section(.remote), onto: .customView(first), in: items),
            [.allTerminals, .section(.remote), .customView(first), .customView(second)]
        )
    }

    func testNoOpMovesReturnNil() {
        let items: [SidebarNavigationItem] = [.allTerminals, .section(.remote)]
        XCTAssertNil(SidebarNavigationOrder.moving(.allTerminals, onto: .allTerminals, in: items))
        XCTAssertNil(SidebarNavigationOrder.moving(.customView(first), onto: .allTerminals, in: items))
    }
}
