import Foundation
import XCTest
@testable import LumiKit
import LumiTestSupport
@testable import LumiState

/// Kullanım ve DeepSeek bakiye store'larının "en yeni istek kazanır" kuralı
/// ve refresh beklemesinin gözlemlenebilir anı (`refreshAvailableAt`).
@MainActor
final class UsageStoreFreshnessTests: XCTestCase {
    @MainActor final class ClockBox {
        var value: Date
        init(_ value: Date) { self.value = value }
    }

    // MARK: - En yeni istek kazanır

    func testOlderResponseArrivingLateDoesNotOverwriteNewerOne() async throws {
        let service = GatedUsageService()
        let store = UsageStore(service: service)

        let stale = Task { await store.loadInitialIfNeeded() }           // eski hesap
        try await service.waitForPendingFetches(1)
        let fresh = Task { await store.refreshAfterSourceChange() }     // hesap değişti
        try await service.waitForPendingFetches(2)

        await service.resolve(index: 1, percent: 80)                   // yeni hesap önce döner
        await fresh.value
        XCTAssertEqual(store.indicatorPercent, 80)

        await service.resolve(index: 0, percent: 10)                   // eski hesap geç döner
        await stale.value
        XCTAssertEqual(store.indicatorPercent, 80, "geç dönen eski yanıt yeni yüzdeyi ezmez")
        XCTAssertFalse(store.isLoading)
    }

    func testLoadingStaysOnUntilTheNewestRequestFinishes() async throws {
        let service = GatedUsageService()
        let store = UsageStore(service: service)

        let first = Task { await store.loadInitialIfNeeded() }
        try await service.waitForPendingFetches(1)
        let second = Task { await store.refreshAfterSourceChange() }
        try await service.waitForPendingFetches(2)

        await service.resolve(index: 0, percent: 10)
        await first.value
        XCTAssertTrue(store.isLoading, "eski istek bitince gösterge yüklemeyi bırakmaz")

        await service.resolve(index: 1, percent: 20)
        await second.value
        XCTAssertFalse(store.isLoading)
        XCTAssertEqual(store.indicatorPercent, 20)
    }

    // MARK: - Bekleme anı

    func testRefreshAvailableAtIsTheEndOfTheAntiSpamWindow() async {
        let clock = ClockBox(Date(timeIntervalSince1970: 1000))
        let service = FakeUsageService(outcome: .success(Self.snapshot(percent: 5)))
        let store = UsageStore(service: service, now: { clock.value })
        XCTAssertNil(store.refreshAvailableAt)

        await store.loadInitialIfNeeded()

        let available = Date(timeIntervalSince1970: 1000 + UsageStore.minRefreshInterval)
        XCTAssertEqual(store.refreshAvailableAt, available)
        XCTAssertFalse(store.canRefresh(at: available.addingTimeInterval(-1)))
        XCTAssertTrue(store.canRefresh(at: available), "bekleme tam o anda biter")
    }

    func testDisabledStoreCannotRefreshAtAnyTime() async {
        let store = UsageStore(service: FakeUsageService(outcome: .success(Self.snapshot(percent: 5))))
        store.setEnabled(false)
        XCTAssertFalse(store.canRefresh(at: .distantFuture))
    }

    // MARK: - DeepSeek

    func testDeepSeekClearDropsTheInFlightResponse() async throws {
        let service = GatedDeepSeekService()
        let store = DeepSeekBalanceStore(service: service)
        store.setEnabled(true)

        let load = Task { await store.loadInitialIfNeeded() }
        try await service.waitForPendingFetch()
        store.clear()                                                  // anahtar silindi
        await service.resolve(total: 9)
        await load.value

        XCTAssertNil(store.balance, "silinen anahtarın bakiyesi geri yazılmaz")
        XCTAssertFalse(store.isLoading)
    }

    func testDeepSeekRefreshAvailableAtFollowsTheLastAttempt() async {
        let clock = ClockBox(Date(timeIntervalSince1970: 500))
        let store = DeepSeekBalanceStore(
            service: FakeDeepSeekBalanceService(outcome: .success(Self.balance(total: 1))),
            now: { clock.value }
        )
        store.setEnabled(true)
        await store.loadInitialIfNeeded()

        let available = Date(timeIntervalSince1970: 500 + DeepSeekBalanceStore.minRefreshInterval)
        XCTAssertEqual(store.refreshAvailableAt, available)
        XCTAssertTrue(store.canRefresh(at: available))
        store.clear()
        XCTAssertNil(store.refreshAvailableAt)
    }

    // MARK: - Yardımcılar

    nonisolated static func snapshot(percent: Int) -> UsageSnapshot {
        UsageSnapshot(
            limits: [
                UsageLimit(
                    kind: .session,
                    rawLabel: "Current session",
                    window: UsageWindow(percentUsed: percent, resetsAt: nil, resetsRaw: "", timezone: nil)
                )
            ],
            mode: .subscription,
            fetchedAt: Date()
        )
    }

    nonisolated static func balance(total: Decimal) -> DeepSeekBalance {
        DeepSeekBalance(
            isAvailable: true,
            accounts: [DeepSeekBalance.Account(currency: "USD", total: total, granted: 0, toppedUp: total)],
            fetchedAt: Date()
        )
    }
}

/// Yanıtı test elle verene kadar bekleten kullanım servisi.
private actor GatedUsageService: UsageServicing {
    nonisolated let provider: AgentProvider = .claude
    private var pending: [CheckedContinuation<UsageSnapshot, any Error>] = []

    func fetch() async throws -> UsageSnapshot {
        try await withCheckedThrowingContinuation { pending.append($0) }
    }

    func waitForPendingFetches(_ count: Int) async throws {
        for _ in 0..<500 where pending.count < count {
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func resolve(index: Int, percent: Int) {
        pending[index].resume(returning: UsageStoreFreshnessTests.snapshot(percent: percent))
    }
}

/// Yanıtı test elle verene kadar bekleten DeepSeek servisi.
private actor GatedDeepSeekService: DeepSeekBalanceServicing {
    private var pending: CheckedContinuation<DeepSeekBalance, any Error>?

    func fetch() async throws -> DeepSeekBalance {
        try await withCheckedThrowingContinuation { pending = $0 }
    }

    func waitForPendingFetch() async throws {
        for _ in 0..<500 where pending == nil {
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func resolve(total: Decimal) {
        pending?.resume(returning: UsageStoreFreshnessTests.balance(total: total))
        pending = nil
    }
}
