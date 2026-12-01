import Foundation
import XCTest
@testable import LumiState

/// Sağ panel hedefinin izleme + yükleme köprüsü: birleştirme penceresi, repo
/// route'unun beklememesi, açık tab'ı olmayan eski hedefin bırakılması ve
/// geçişlerin tek zincirde sıralanması.
@MainActor
final class ToolsTargetCoordinatorTests: XCTestCase {
    private var log: [String] = []
    private var openTabs: Set<String> = []
    private var gate: SleepGate!
    private var coordinator: ToolsTargetCoordinator!

    override func setUp() async throws {
        log = []
        openTabs = []
        gate = SleepGate()
        let gate = self.gate!
        coordinator = ToolsTargetCoordinator(
            operations: .init(
                watch: { [weak self] in self?.log.append("watch \($0)") },
                unwatch: { [weak self] in self?.log.append("unwatch \($0)") },
                load: { [weak self] in self?.log.append("load \($0)") },
                release: { [weak self] in self?.log.append("release \($0)") }
            ),
            isOpenTab: { [weak self] in self?.openTabs.contains($0) == true },
            sleep: { try await gate.sleep($0) }
        )
    }

    override func tearDown() async throws {
        coordinator.stop()
        gate.open()
    }

    // MARK: - Plan (saf)

    func testPlanSwitchingBetweenCheckoutsWithoutTabsReleasesThePrevious() {
        let plan = ToolsTargetPlan.make(watched: "/a", held: "/a", target: "/b") { _ in false }
        XCTAssertEqual(plan, ToolsTargetPlan(unwatch: "/a", release: "/a", watch: "/b"))
    }

    func testPlanKeepsOpenTabCaches() {
        let plan = ToolsTargetPlan.make(watched: "/a", held: "/a", target: "/b") { $0 == "/a" }
        XCTAssertEqual(plan, ToolsTargetPlan(unwatch: "/a", watch: "/b"))
    }

    func testPlanToNilOnlyUnwatches() {
        let plan = ToolsTargetPlan.make(watched: "/a", held: "/a", target: nil) { _ in false }
        XCTAssertEqual(plan, ToolsTargetPlan(unwatch: "/a"), "geri dönüş için önbellek tutulur")
    }

    func testPlanReturningToHeldTargetOnlyWatches() {
        let plan = ToolsTargetPlan.make(watched: nil, held: "/a", target: "/a") { _ in false }
        XCTAssertEqual(plan, ToolsTargetPlan(watch: "/a"))
    }

    func testPlanAfterNilReleasesHeldWhenTargetDiffers() {
        let plan = ToolsTargetPlan.make(watched: nil, held: "/a", target: "/b") { _ in false }
        XCTAssertEqual(plan, ToolsTargetPlan(release: "/a", watch: "/b"))
    }

    func testPlanForUnchangedTargetIsEmpty() {
        let plan = ToolsTargetPlan.make(watched: "/a", held: "/a", target: "/a") { _ in false }
        XCTAssertEqual(plan, ToolsTargetPlan())
    }

    // MARK: - Birleştirme

    func testDebouncedChangesCoalesceToTheLastTarget() async {
        coordinator.targetChanged(to: "/a", immediately: false)
        coordinator.targetChanged(to: "/b", immediately: false)
        coordinator.targetChanged(to: "/c", immediately: false)
        await waitUntil { self.gate.waiting == 3 }
        XCTAssertTrue(log.isEmpty, "pencere kapanmadan hiçbir şey koşmaz")

        gate.open()

        await waitUntil { self.log.contains("load /c") }
        XCTAssertEqual(log, ["watch /c", "load /c"])
        XCTAssertEqual(gate.requested.first, ToolsTargetCoordinator.settleDelay)
        XCTAssertEqual(ToolsTargetCoordinator.settleDelay, .milliseconds(150))
    }

    func testImmediateChangeSkipsTheWindowAndDropsThePending() async {
        coordinator.targetChanged(to: "/a", immediately: false)
        coordinator.targetChanged(to: "/b", immediately: true)

        await waitUntil { self.log.contains("load /b") }
        gate.open()
        await settleChain()

        XCTAssertEqual(log, ["watch /b", "load /b"], "bekleyen /a hiç yüklenmez")
    }

    func testRepeatedTargetDoesNotRestartTheWindow() async {
        coordinator.targetChanged(to: "/a", immediately: false)
        coordinator.targetChanged(to: "/a", immediately: false)
        await waitUntil { self.gate.waiting == 1 }
        await settleChain()
        XCTAssertEqual(gate.requested.count, 1)
    }

    func testBouncingBackToTheWatchedTargetDoesNothing() async {
        coordinator.targetChanged(to: "/a", immediately: true)
        await waitUntil { self.log.contains("load /a") }
        log = []

        coordinator.targetChanged(to: "/b", immediately: false)
        coordinator.targetChanged(to: "/a", immediately: false)
        await waitUntil { self.gate.waiting == 2 }
        gate.open()
        await settleChain()

        XCTAssertTrue(log.isEmpty, "A → B → A birleşmesinde izleme ve yükleme değişmez: \(log)")
    }

    // MARK: - Bırakma

    func testSwitchingReleasesPreviousCheckoutWithoutTab() async {
        coordinator.targetChanged(to: "/a", immediately: true)
        coordinator.targetChanged(to: "/b", immediately: true)

        await waitUntil { self.log.contains("load /b") }
        // Yükleme zinciri beklemediği için `load /a`nın yeri sabit değildir;
        // geçiş adımlarının sırası sabittir.
        let steps = log.filter { !$0.hasPrefix("load") }
        XCTAssertEqual(steps, ["watch /a", "release /a", "unwatch /a", "watch /b"])
        XCTAssertFalse(coordinator.isLive("/a"))
        XCTAssertTrue(coordinator.isLive("/b"))
    }

    func testSwitchingKeepsOpenTabCaches() async {
        openTabs = ["/a"]
        coordinator.targetChanged(to: "/a", immediately: true)
        coordinator.targetChanged(to: "/b", immediately: true)

        await waitUntil { self.log.contains("load /b") }
        XCTAssertFalse(log.contains("release /a"))
        XCTAssertTrue(coordinator.isLive("/a"), "açık tab canlı kalır")
    }

    func testForgetDropsWatcherAndHeldCacheImmediately() async {
        coordinator.targetChanged(to: "/a", immediately: true)
        await waitUntil { self.log.contains("load /a") }

        coordinator.forget("/a")

        XCTAssertFalse(coordinator.isLive("/a"), "kapanan tab'ın geç tik'i ağacı doğurmaz")
        await waitUntil { self.log.contains("unwatch /a") }
        XCTAssertNil(coordinator.watched)
        XCTAssertNil(coordinator.held)
    }

    // MARK: - Yardımcılar

    /// Zincirin boşalması için ana aktöre birkaç tur verir.
    private func settleChain() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(10))
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .milliseconds(2000)
        while !condition() {
            if ContinuousClock.now > deadline { return XCTFail("koşul zamanında sağlanmadı: \(log)") }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }
}

/// Elle açılan bekleme: `sleep` `open()` çağrılana dek askıda kalır; iptal
/// edilen bekleme açılınca `CancellationError` fırlatır.
private final class SleepGate: @unchecked Sendable {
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

    func open() {
        let ready = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { waiters.removeAll() }
            return waiters
        }
        for continuation in ready { continuation.resume() }
    }
}
