import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 43 eki: Resource Manager `ps`'i yalnız gerektiğinde koşar — uygulama
/// önde, pencere ekranda ve alt bar görünürken; popover açıkken sık. Yeniden
/// gerekince hemen bir örnek alınır.
@MainActor
final class ResourceUsageSamplingTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var sampler: FakeProcessSampler!
    private var clock: ManualSleep!
    private var store: ResourceUsageStore!

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        sampler = FakeProcessSampler()
        clock = ManualSleep()
        let clock = self.clock!
        store = ResourceUsageStore(
            terminals: terminals, terminalService: service, sampler: sampler,
            appPID: 1, hostMemoryBytes: 1 << 34, now: { Date(timeIntervalSince1970: 42) },
            sleep: { try await clock.sleep($0) }
        )
    }

    override func tearDown() async throws {
        store.stop()
        clock.fire()
    }

    // MARK: - Kapı (saf)

    func testGateCadence() {
        typealias Gate = ResourceSamplingGate
        XCTAssertEqual(Gate(isStatusBarVisible: true).cadence, .idle)
        XCTAssertEqual(Gate(isStatusBarVisible: false).cadence, .paused, "focus mode: alt bar yok")
        XCTAssertEqual(Gate(isStatusBarVisible: true, isPopoverOpen: true).cadence, .frequent)
        XCTAssertEqual(Gate(isAppActive: false, isStatusBarVisible: true).cadence, .paused, "arka plan")
        XCTAssertEqual(Gate(isWindowVisible: false, isStatusBarVisible: true).cadence, .paused, "küçültülmüş pencere")
        XCTAssertEqual(
            Gate(isAppActive: false, isStatusBarVisible: true, isPopoverOpen: true).cadence, .paused,
            "kimse bakmıyorsa popover da örneklemez"
        )
    }

    // MARK: - Döngü

    func testDoesNotSampleUntilTheSegmentIsOnScreen() async {
        store.start()
        await settle()
        XCTAssertEqual(store.cadence, .paused)
        let count = await sampler.sampleCount
        XCTAssertEqual(count, 0, "alt bar görünmeden ps koşmaz")
    }

    func testSegmentOnScreenSamplesImmediatelyThenEveryIdleInterval() async {
        store.start()
        store.segmentAppeared()

        await waitForSamples(1)
        await waitUntil { self.clock.waiting == 1 }
        XCTAssertEqual(clock.requested.last, ResourceUsageStore.idleInterval)

        clock.fire()
        await waitForSamples(2)
    }

    func testBackgroundPausesAndForegroundSamplesImmediately() async {
        store.start()
        store.segmentAppeared()
        await waitForSamples(1)
        await waitUntil { self.clock.waiting == 1 }

        store.setAppActive(false)
        XCTAssertEqual(store.cadence, .paused)
        clock.fire()
        await settle()
        var count = await sampler.sampleCount
        XCTAssertEqual(count, 1, "arka planda örnek alınmaz")

        store.setAppActive(true)
        await waitForSamples(2)
        count = await sampler.sampleCount
        XCTAssertEqual(count, 2, "öne gelince beklemeden örnek")
    }

    func testHiddenWindowPauses() async {
        store.start()
        store.segmentAppeared()
        await waitForSamples(1)

        store.setWindowVisible(false)

        XCTAssertEqual(store.cadence, .paused)
        store.setWindowVisible(true)
        await waitForSamples(2)
    }

    func testFocusModeRemovingTheSegmentPauses() async {
        store.start()
        store.segmentAppeared()
        await waitForSamples(1)

        store.segmentDisappeared()

        XCTAssertEqual(store.cadence, .paused)
    }

    /// Arayüz yeniden kurulurken yeni segment eskisinden önce görünebilir.
    func testSegmentVisibilityIsCounted() {
        store.start()
        store.segmentAppeared()
        store.segmentAppeared()
        store.segmentDisappeared()
        XCTAssertEqual(store.cadence, .idle)
        store.segmentDisappeared()
        XCTAssertEqual(store.cadence, .paused)
        store.segmentDisappeared()
        store.segmentAppeared()
        XCTAssertEqual(store.cadence, .idle, "sayaç sıfırın altına inmez")
    }

    func testPopoverSamplesNowAndSpeedsUpClosingSlowsDownWithoutSampling() async {
        store.start()
        store.segmentAppeared()
        await waitForSamples(1)

        store.isPresented = true
        XCTAssertEqual(store.cadence, .frequent)
        await waitForSamples(2)
        await waitUntil { self.clock.requested.last == ResourceUsageStore.openInterval }

        store.isPresented = false
        XCTAssertEqual(store.cadence, .idle)
        await waitUntil { self.clock.requested.last == ResourceUsageStore.idleInterval }
        let count = await sampler.sampleCount
        XCTAssertEqual(count, 2, "seyrekleşme hemen örneklemez")
    }

    func testStopPauses() async {
        store.start()
        store.segmentAppeared()
        await waitForSamples(1)

        store.stop()

        XCTAssertEqual(store.cadence, .paused)
        clock.fire()
        await settle()
        let count = await sampler.sampleCount
        XCTAssertEqual(count, 1)
    }

    // MARK: - Rozet tutarlılığı

    /// Örnekleme dururken kapanan terminal rozetten hemen düşer; oturum
    /// sayısıyla çelişmez.
    func testClosedTerminalLeavesTheBadgeWhilePaused() async {
        let alpha = spawn("alpha", pid: 100)
        _ = spawn("beta", pid: 200)
        await sampler.setTable(ProcessTable.parse(psOutput: "100 1 1.0 1000\n200 1 2.0 3000"))
        await store.refresh()
        XCTAssertEqual(store.terminalMemoryBytes, 4000 * 1024)

        terminals.apply(.exited(alpha.id, code: 0))

        XCTAssertEqual(store.sessionCount, 1)
        XCTAssertEqual(store.terminalMemoryBytes, 3000 * 1024)
        XCTAssertEqual(store.terminalCPUPercent, 2.0)
    }

    // MARK: - Yardımcılar

    private func spawn(_ name: String, pid: Int32) -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: name, repoPath: "/r/a", createdAt: .now)
        terminals.apply(.spawned(meta))
        service.processIDs[meta.id] = pid
        return meta
    }

    private func waitForSamples(_ count: Int) async {
        let deadline = ContinuousClock.now + .milliseconds(2000)
        while await sampler.sampleCount < count {
            if ContinuousClock.now > deadline { return XCTFail("\(count). örnek alınmadı") }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .milliseconds(2000)
        while !condition() {
            if ContinuousClock.now > deadline { return XCTFail("koşul zamanında sağlanmadı") }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    /// Bekleyen görevlerin koşması için ana aktöre birkaç tur verir.
    private func settle() async {
        for _ in 0..<10 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
    }
}

/// Elle tetiklenen bekleme: `sleep` `fire()`'a kadar askıda kalır; iptal
/// edilmiş bekleme tetiklenince `CancellationError` fırlatır.
private final class ManualSleep: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var durations: [Duration] = []

    var waiting: Int { lock.withLock { waiters.count } }
    var requested: [Duration] { lock.withLock { durations } }

    func sleep(_ duration: Duration) async throws {
        await withCheckedContinuation { continuation in
            lock.withLock {
                waiters.append(continuation)
                durations.append(duration)
            }
        }
        try Task.checkCancellation()
    }

    func fire() {
        let ready = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { waiters.removeAll() }
            return waiters
        }
        for continuation in ready { continuation.resume() }
    }
}
