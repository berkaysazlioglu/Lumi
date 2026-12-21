import Foundation
import Observation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Karar 207: terminal listesi terminal başına gözlenir — bir terminalin
/// değişimi yalnız onu okuyanları uyandırır; listeleri okuyanlar yalnız yapı
/// (doğum, ölüm, sıra, checkout) değişince uyanır.
@MainActor
final class TerminalListStoreCellTests: XCTestCase {
    private var service: FakeTerminalService!
    private var store: TerminalListStore!

    override func setUp() async throws {
        service = FakeTerminalService()
        store = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
    }

    private func makeTerminal(_ name: String, repo: String = "/repo/a") -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: name, repoPath: repo, createdAt: Date())
        store.apply(.spawned(meta))
        return meta
    }

    private final class Flag: @unchecked Sendable {
        var didFire = false
    }

    /// `read`'in gözlemlediği şey `change` sırasında değişti mi.
    private func fires(reading read: () -> Void, when change: () -> Void) -> Bool {
        let flag = Flag()
        withObservationTracking { read() } onChange: { flag.didFire = true }
        change()
        return flag.didFire
    }

    // MARK: - Bir terminalin değişimi

    func testStatusChangeNotifiesOnlyReadersOfThatTerminal() {
        let a = makeTerminal("a")
        let b = makeTerminal("b")
        let other = makeTerminal("c", repo: "/repo/b")
        let change = { self.store.apply(.statusChanged(a.id, .working)) }

        XCTAssertTrue(fires(reading: { _ = self.store.meta(for: a.id) }, when: change))
        store.apply(.statusChanged(a.id, .waitingUnseen))

        XCTAssertFalse(fires(reading: { _ = self.store.meta(for: b.id) }, when: change), "kardeş terminal")
        store.apply(.statusChanged(a.id, .waitingUnseen))
        XCTAssertFalse(fires(reading: { _ = self.store.terminals(in: "/repo/b") }, when: change), "başka checkout'un listesi")
        store.apply(.statusChanged(a.id, .waitingUnseen))
        XCTAssertFalse(fires(reading: { _ = self.store.visibleIDs(in: .all) }, when: change), "kimlik listesi yalnız yapıdır")
        store.apply(.statusChanged(a.id, .waitingUnseen))
        XCTAssertFalse(fires(reading: { _ = self.store.slots }, when: change))
        store.apply(.statusChanged(a.id, .waitingUnseen))
        XCTAssertFalse(fires(reading: { _ = self.store.cell(for: other.id)?.needsAttention }, when: change))
        store.apply(.statusChanged(a.id, .waitingUnseen))

        XCTAssertTrue(fires(reading: { _ = self.store.terminals(in: "/repo/a") }, when: change), "kendi checkout'unun listesi")
        store.apply(.statusChanged(a.id, .waitingUnseen))
        XCTAssertTrue(fires(reading: { _ = self.store.terminals }, when: change), "tam liste her değişimde uyanır")
    }

    /// Bir karta tıklamak: yalnız eski ve yeni aktif terminalin okuyanları uyanır.
    func testFocusChangeNotifiesOnlyTheTwoTerminalsInvolved() {
        let a = makeTerminal("a")
        let b = makeTerminal("b")
        let c = makeTerminal("c")
        store.focus(a.id)
        XCTAssertEqual(store.cell(for: a.id)?.isActive, true)

        let change = { self.store.focus(b.id) }
        XCTAssertFalse(fires(reading: { _ = self.store.isActive(c.id) }, when: change), "ilgisiz kart")
        store.focus(a.id)
        XCTAssertFalse(fires(reading: { _ = self.store.visibleIDs(in: .repo("/repo/a")) }, when: change), "grid'in kimlik listesi")
        store.focus(a.id)
        XCTAssertTrue(fires(reading: { _ = self.store.isActive(a.id) }, when: change), "eski aktif")
        store.focus(a.id)
        XCTAssertTrue(fires(reading: { _ = self.store.isActive(b.id) }, when: change), "yeni aktif")

        XCTAssertEqual(store.cell(for: a.id)?.isActive, false)
        XCTAssertEqual(store.cell(for: b.id)?.isActive, true)
        XCTAssertEqual(store.activeTerminalID, b.id)
    }

    func testAwaitingDecisionAndStallMirrorIntoTheCell() {
        let a = makeTerminal("a")
        let b = makeTerminal("b")

        XCTAssertFalse(fires(reading: { _ = self.store.isAwaitingDecision(b.id) }) {
            self.store.apply(.awaitingDecisionChanged(a.id, true))
        })
        XCTAssertEqual(store.isAwaitingDecision(a.id), true)
        XCTAssertEqual(store.awaitingDecisionIDs, [a.id])

        XCTAssertTrue(fires(reading: { _ = self.store.isStalled(a.id) }) {
            self.store.apply(.stalled(a.id, true))
        })
        XCTAssertTrue(store.isStalled(a.id))
        XCTAssertFalse(store.isStalled(b.id))
        store.apply(.stalled(a.id, false))
        XCTAssertFalse(store.isStalled(a.id))
    }

    /// Karar 77: turn'ü görülmeden kapanan terminal vurgulanır; karar bekleyen
    /// terminal yalnız seçili DEĞİLKEN vurgulanır.
    func testCellNeedsAttentionFollowsStatusSelectionAndDecision() {
        let a = makeTerminal("a")
        let b = makeTerminal("b")
        store.focus(b.id)
        XCTAssertEqual(store.cell(for: a.id)?.needsAttention, false)

        store.apply(.statusChanged(a.id, .waitingUnseen))
        XCTAssertEqual(store.cell(for: a.id)?.needsAttention, true)
        store.apply(.statusChanged(a.id, .working))

        store.apply(.awaitingDecisionChanged(a.id, true))
        XCTAssertEqual(store.cell(for: a.id)?.needsAttention, true, "seçili değilken karar bekliyor")
        store.focus(a.id)
        XCTAssertEqual(store.cell(for: a.id)?.needsAttention, false, "seçilince vurgu kalkar")
    }

    // MARK: - Yapı

    func testSpawnAndExitNotifyStructuralReaders() {
        let a = makeTerminal("a")
        let unknown = TerminalID()

        XCTAssertTrue(fires(reading: { _ = self.store.visibleIDs(in: .all) }) { _ = self.makeTerminal("b") })
        XCTAssertTrue(fires(reading: { _ = self.store.cell(for: unknown) }) { _ = self.makeTerminal("c") },
                      "olmayan terminali bekleyen, doğumla uyanır")
        XCTAssertTrue(fires(reading: { _ = self.store.terminals(in: "/repo/a") }) {
            self.store.apply(.exited(a.id, code: 0))
        })
        XCTAssertNil(store.cell(for: a.id), "ölen terminalin hücresi bırakılır")
        XCTAssertNil(store.meta(for: a.id))
    }

    func testMinimizeNotifiesVisibleListButNotCells() {
        let a = makeTerminal("a")
        let b = makeTerminal("b")
        XCTAssertFalse(fires(reading: { _ = self.store.meta(for: b.id) }) { self.store.minimize(a.id) })
        store.restore(a.id)
        XCTAssertTrue(fires(reading: { _ = self.store.visibleIDs(in: .repo("/repo/a")) }) { self.store.minimize(a.id) })
        XCTAssertEqual(store.visibleIDs(in: .repo("/repo/a")), [b.id])
        XCTAssertTrue(store.hasMinimized(in: .repo("/repo/a")))
        XCTAssertFalse(store.hasMinimized(in: .repo("/repo/b")))
    }

    func testSwapChangesTheStructure() {
        let a = makeTerminal("a")
        let b = makeTerminal("b")
        XCTAssertTrue(fires(reading: { _ = self.store.ids(in: .repo("/repo/a")) }) { self.store.swap(a.id, b.id) })
        XCTAssertEqual(store.ids(in: .repo("/repo/a")), [b.id, a.id])
        XCTAssertEqual(store.slots.map(\.id), [b.id, a.id])
    }

    // MARK: - Değerler eski seçicilerle aynı

    func testSelectorsReturnTheSameValuesAsTheFullList() {
        let a = makeTerminal("a")
        let b = makeTerminal("b", repo: "/repo/b")
        let c = makeTerminal("c")
        store.minimize(c.id)
        store.apply(.statusChanged(b.id, .working))

        XCTAssertEqual(store.terminals(in: "/repo/a"), store.terminals.filter { $0.repoPath == "/repo/a" })
        XCTAssertEqual(store.visibleTerminals(in: "/repo/a").map(\.id), [a.id])
        XCTAssertEqual(store.minimizedTerminals(in: "/repo/a").map(\.id), [c.id])
        XCTAssertEqual(store.terminals(in: .all).map(\.id), [a.id, b.id, c.id])
        XCTAssertEqual(store.meta(for: b.id), store.terminals.first { $0.id == b.id })
        XCTAssertEqual(store.meta(for: b.id)?.status, .working)
        XCTAssertEqual(store.totalCount, 3)
        XCTAssertEqual(store.checkoutPaths, ["/repo/a", "/repo/b"])
        XCTAssertEqual(store.ids(in: .all), store.terminals(in: .all).map(\.id))
    }

    /// Eşit değer hücreye yazılmaz: aynı durumun yeniden bildirilmesi kimseyi uyandırmaz.
    func testRepeatedIdenticalStatusDoesNotNotify() {
        let a = makeTerminal("a")
        store.apply(.statusChanged(a.id, .working))
        XCTAssertFalse(fires(reading: { _ = self.store.meta(for: a.id) }) {
            self.store.apply(.statusChanged(a.id, .working))
        })
    }
}
