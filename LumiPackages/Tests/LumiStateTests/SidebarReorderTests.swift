import CoreGraphics
import LumiKit
import XCTest
@testable import LumiState

/// Sol panel sürükle-bırak sıralamasının saf hesabı (karar 151, 162).
final class SidebarReorderTests: XCTestCase {
    /// Üç satır: 0–20, 24–104 (açık proje grubu), 108–128; aralarında 4pt boşluk.
    private let order = ["a", "b", "c"]
    private let frames: [String: CGRect] = [
        "a": CGRect(x: 0, y: 0, width: 200, height: 20),
        "b": CGRect(x: 0, y: 24, width: 200, height: 80),
        "c": CGRect(x: 0, y: 108, width: 200, height: 20),
    ]

    // MARK: - Yuva

    func testSlotFollowsRowMidpoints() {
        XCTAssertEqual(SidebarReorder.slot(at: -5, order: order, frames: frames), 0)
        XCTAssertEqual(SidebarReorder.slot(at: 9, order: order, frames: frames), 0, "ilk satırın üst yarısı")
        XCTAssertEqual(SidebarReorder.slot(at: 11, order: order, frames: frames), 1, "ilk satırın alt yarısı")
        XCTAssertEqual(SidebarReorder.slot(at: 50, order: order, frames: frames), 1, "uzun grubun üst yarısı → üstü")
        XCTAssertEqual(SidebarReorder.slot(at: 90, order: order, frames: frames), 2, "uzun grubun alt yarısı → altı")
        XCTAssertEqual(SidebarReorder.slot(at: 500, order: order, frames: frames), 3, "listenin altı → sona")
    }

    func testSlotSkipsRowsWithoutFrames() {
        var partial = frames
        partial["a"] = nil  // lazy listede çizilmemiş (yukarıda kalmış) satır
        XCTAssertEqual(SidebarReorder.slot(at: 90, order: order, frames: partial), 2)
        XCTAssertEqual(SidebarReorder.slot(at: 500, order: order, frames: [:]), 0)
    }

    // MARK: - Hedef

    func testTargetIsNilForOwnPosition() {
        XCTAssertNil(SidebarReorder.target(moving: "b", toSlot: 1, in: order), "kendi üstü")
        XCTAssertNil(SidebarReorder.target(moving: "b", toSlot: 2, in: order), "kendi altı")
        XCTAssertNil(SidebarReorder.target(moving: "x", toSlot: 0, in: order), "bilinmeyen satır")
        XCTAssertNil(SidebarReorder.target(moving: "a", toSlot: 9, in: order), "aralık dışı yuva")
    }

    func testTargetMatchesDropOntoRuleForEverySlot() {
        let rows = ["a", "b", "c", "d", "e"]
        for (from, moving) in rows.enumerated() {
            for slot in 0...rows.count {
                let target = SidebarReorder.target(moving: moving, toSlot: slot, in: rows)
                var expected = rows
                expected.remove(at: from)
                expected.insert(moving, at: slot > from ? slot - 1 : slot)
                if expected == rows {
                    XCTAssertNil(target, "\(moving) → \(slot) sırayı değiştirmez")
                } else if let target {
                    XCTAssertEqual(ProjectOrder.moving(moving, onto: target, in: rows), expected,
                                   "\(moving) → yuva \(slot)")
                } else {
                    XCTFail("\(moving) → yuva \(slot) sırayı değiştirir, hedef bekleniyordu")
                }
            }
        }
    }

    // MARK: - Gösterge

    func testIndicatorSitsInGapsAndAtEdges() {
        XCTAssertEqual(SidebarReorder.indicatorY(slot: 0, order: order, frames: frames), 0)
        XCTAssertEqual(SidebarReorder.indicatorY(slot: 1, order: order, frames: frames), 22)
        XCTAssertEqual(SidebarReorder.indicatorY(slot: 2, order: order, frames: frames), 106)
        XCTAssertEqual(SidebarReorder.indicatorY(slot: 3, order: order, frames: frames), 128)
        XCTAssertNil(SidebarReorder.indicatorY(slot: 1, order: order, frames: [:]))
    }

    // MARK: - Kenar kaydırması

    func testScrollStepMovesToTheRowJustOutsideTheViewport() {
        // Görünür alan 0–100; "a" yukarıda kesik, "c" aşağıda taşıyor.
        let scrolled: [String: CGRect] = [
            "a": CGRect(x: 0, y: -30, width: 200, height: 40),
            "b": CGRect(x: 0, y: 14, width: 200, height: 40),
            "c": CGRect(x: 0, y: 58, width: 200, height: 60),
        ]
        func step(_ y: CGFloat) -> SidebarReorder.ScrollStep? {
            SidebarReorder.scrollStep(at: y, viewportHeight: 100, edgeInset: 10, order: order, frames: scrolled)
        }
        XCTAssertEqual(step(5), .init(id: "a", edge: .top))
        XCTAssertEqual(step(95), .init(id: "c", edge: .bottom))
        XCTAssertNil(step(50), "kenar payının dışında kaydırma yok")
    }

    func testScrollStepStopsWhenListIsAlreadyAtTheEdge() {
        let aligned: [String: CGRect] = [
            "a": CGRect(x: 0, y: 0, width: 200, height: 20),
            "b": CGRect(x: 0, y: 24, width: 200, height: 20),
            "c": CGRect(x: 0, y: 48, width: 200, height: 20),
        ]
        XCTAssertNil(SidebarReorder.scrollStep(at: 2, viewportHeight: 100, edgeInset: 10, order: order, frames: aligned))
        XCTAssertNil(SidebarReorder.scrollStep(at: 98, viewportHeight: 100, edgeInset: 10, order: order, frames: aligned))
        XCTAssertNil(SidebarReorder.scrollStep(at: 2, viewportHeight: 15, edgeInset: 10, order: order, frames: aligned),
                     "kenar payına yer olmayan alan kaydırılmaz")
    }
}
