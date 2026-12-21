import Foundation
import XCTest
@testable import LumiTerminal

/// Karar 200: bütün terminallerin io → main teslimleri tek zamanlayıcıdan
/// geçer — oturum başına FIFO, görünür terminal önce, dilim bütçesiyle.
@MainActor
final class MainDeliverySchedulerTests: XCTestCase {
    private final class Hooks: @unchecked Sendable {
        var drains: [@Sendable () -> Void] = []
        var continuations: [@Sendable () -> Void] = []
    }

    private final class Log: @unchecked Sendable {
        var entries: [String] = []
    }

    private func make(
        budget: TimeInterval = 1,
        maxDeferral: TimeInterval = 100
    ) -> (MainDeliveryScheduler, TestClock, Hooks) {
        let clock = TestClock()
        let hooks = Hooks()
        let scheduler = MainDeliveryScheduler(
            sliceBudget: budget,
            maxDeferral: maxDeferral,
            clock: clock,
            scheduleDrain: { hooks.drains.append($0) },
            scheduleContinuation: { hooks.continuations.append($0) }
        )
        return (scheduler, clock, hooks)
    }

    private func post(_ name: String, on lane: MainDeliveryScheduler.Lane, _ scheduler: MainDeliveryScheduler, _ log: Log, advancing clock: TestClock? = nil, by cost: TimeInterval = 0) {
        scheduler.post({ [log] in
            log.entries.append(name)
            clock?.advance(by: cost)
        }, on: lane)
    }

    func testSingleLaneDeliversInPostOrderWithOneDrain() {
        let (scheduler, _, hooks) = make()
        let lane = MainDeliveryScheduler.Lane()
        let log = Log()

        for name in ["batch1", "status", "batch2", "exit"] { post(name, on: lane, scheduler, log) }

        XCTAssertEqual(hooks.drains.count, 1, "bekleyen işler tek boşaltmaya biner")
        hooks.drains[0]()
        XCTAssertEqual(log.entries, ["batch1", "status", "batch2", "exit"], "oturum içi sıra FIFO'dur")
        XCTAssertTrue(hooks.continuations.isEmpty)
    }

    func testVisibleLaneIsDrainedBeforeHiddenLanes() {
        let (scheduler, _, hooks) = make()
        let hidden = MainDeliveryScheduler.Lane()
        let visible = MainDeliveryScheduler.Lane()
        scheduler.setPriority(true, for: visible)
        let log = Log()

        post("h1", on: hidden, scheduler, log)
        post("v1", on: visible, scheduler, log)
        post("h2", on: hidden, scheduler, log)
        post("v2", on: visible, scheduler, log)
        hooks.drains[0]()

        XCTAssertEqual(log.entries, ["v1", "v2", "h1", "h2"])
    }

    /// Bütçe dolunca kalan iş runloop'a bırakılır: arada olaylar ve çizim koşar.
    func testSliceYieldsWhenBudgetIsSpent() {
        let (scheduler, clock, hooks) = make(budget: 0.008)
        let lane = MainDeliveryScheduler.Lane()
        let log = Log()

        for name in ["a", "b", "c"] { post(name, on: lane, scheduler, log, advancing: clock, by: 0.005) }
        hooks.drains[0]()

        XCTAssertEqual(log.entries, ["a", "b"], "8 ms bütçe 5 ms'lik iki işte dolar")
        XCTAssertEqual(hooks.continuations.count, 1)
        hooks.continuations[0]()
        XCTAssertEqual(log.entries, ["a", "b", "c"])
        XCTAssertEqual(hooks.continuations.count, 1, "iş bitince yeni devam zamanlanmaz")
    }

    func testPostAfterDrainSchedulesAgain() {
        let (scheduler, _, hooks) = make()
        let lane = MainDeliveryScheduler.Lane()
        let log = Log()

        post("a", on: lane, scheduler, log)
        hooks.drains[0]()
        post("b", on: lane, scheduler, log)

        XCTAssertEqual(hooks.drains.count, 2)
        hooks.drains[1]()
        XCTAssertEqual(log.entries, ["a", "b"])
    }

    /// Gizli şerit süresiz aç kalmaz: akış kontrolü kilitlenmesin, stall
    /// gözetimi yanlış alarm vermesin.
    func testOverdueHiddenLaneIsServedBeforeVisibleWork() {
        let (scheduler, clock, hooks) = make(maxDeferral: 0.25)
        let hidden = MainDeliveryScheduler.Lane()
        let visible = MainDeliveryScheduler.Lane()
        scheduler.setPriority(true, for: visible)
        let log = Log()

        post("h1", on: hidden, scheduler, log)
        clock.advance(by: 0.3)
        post("v1", on: visible, scheduler, log)
        hooks.drains[0]()

        XCTAssertEqual(log.entries.first, "h1")
        XCTAssertEqual(Set(log.entries), ["h1", "v1"])
    }

    func testWorkPostedFromInsideADeliveryRunsInTheSameDrain() {
        let (scheduler, _, hooks) = make()
        let lane = MainDeliveryScheduler.Lane()
        let log = Log()

        scheduler.post({ [log] in
            log.entries.append("outer")
            scheduler.post({ log.entries.append("inner") }, on: lane)
        }, on: lane)
        hooks.drains[0]()

        XCTAssertEqual(log.entries, ["outer", "inner"])
        XCTAssertEqual(hooks.drains.count, 1)
    }

    /// Gerçek kuyruklarla uçtan uca: arka plan thread'lerinden gelen teslimler
    /// kaybolmaz ve şerit başına sıra korunur.
    func testConcurrentPostsFromBackgroundKeepPerLaneOrder() async {
        let scheduler = MainDeliveryScheduler(sliceBudget: 0.0005)
        let lanes = (0 ..< 4).map { _ in MainDeliveryScheduler.Lane() }
        let logs = lanes.map { _ in Log() }
        let perLane = 300

        await withTaskGroup(of: Void.self) { group in
            for (index, lane) in lanes.enumerated() {
                let log = logs[index]
                group.addTask {
                    for value in 0 ..< perLane {
                        scheduler.post({ log.entries.append(String(value)) }, on: lane)
                    }
                }
            }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline, logs.contains(where: { $0.entries.count < perLane }) {
            try? await Task.sleep(for: .milliseconds(5))
        }

        for log in logs {
            XCTAssertEqual(log.entries, (0 ..< perLane).map(String.init))
        }
    }
}
