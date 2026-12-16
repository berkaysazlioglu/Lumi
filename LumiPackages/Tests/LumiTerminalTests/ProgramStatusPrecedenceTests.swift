import Foundation
import XCTest
@testable import LumiTerminal

/// Karar 189: hook ↔ OSC 7501 öncelik kuralı (Orca `hook-precedence.ts`).
final class ProgramStatusPrecedenceTests: XCTestCase {
    private let receivedAt: TimeInterval = 10_000
    private var fallback: ProgramStatusYield { .until(receivedAt + ProgramStatusPrecedence.hookSilenceFallback) }

    private func hookRow(_ state: AgentRowState, agent: String = "codex") -> AgentStatusRow {
        AgentStatusRow(origin: .hook, state: state, agent: agent, receivedAt: receivedAt)
    }

    private func yield(
        _ previous: AgentStatusRow?, _ program: AgentRowState,
        agent: String? = "codex", since: TimeInterval? = nil
    ) -> ProgramStatusYield {
        ProgramStatusPrecedence.yield(previous: previous, program: program, programAgent: agent, programWorkingSince: since)
    }

    func testNoHookRowMeansProgramAppliesImmediately() {
        XCTAssertEqual(yield(nil, .working), .none)
        let programRow = AgentStatusRow(origin: .program, state: .working, agent: "codex", receivedAt: receivedAt)
        XCTAssertEqual(yield(programRow, .done), .none)
    }

    func testAgreementCannotBeEndedBySilence() {
        XCTAssertEqual(yield(hookRow(.working), .working), .forever)
        XCTAssertEqual(yield(hookRow(.done), .done), .forever)
    }

    func testDisagreementWaitsForTwoMinutesOfHookSilence() {
        XCTAssertEqual(yield(hookRow(.working), .done), fallback)
        XCTAssertEqual(yield(hookRow(.working), .waiting), fallback)
        XCTAssertEqual(yield(hookRow(.waiting), .done), fallback)
    }

    func testSettledTurnYieldsOnlyToWorkBegunAfterIt() {
        XCTAssertEqual(yield(hookRow(.done), .working), .forever, "çalışma başlangıcı bilinmiyor")
        XCTAssertEqual(yield(hookRow(.done), .working, since: receivedAt - 1), .forever, "turn'den önceki working")
        XCTAssertEqual(yield(hookRow(.done), .working, since: receivedAt + 1), fallback)
        XCTAssertEqual(yield(hookRow(.done), .waiting, since: receivedAt + 1), .none)
    }

    func testQuestionHoldsAgainstWorkingThatBeganBeforeIt() {
        XCTAssertEqual(yield(hookRow(.waiting), .working, since: receivedAt), .forever)
        XCTAssertEqual(yield(hookRow(.waiting), .working, since: receivedAt + 1), fallback)
    }

    func testDifferentAgentTakesOverOnlyAFinishedHookAgent() {
        XCTAssertEqual(yield(hookRow(.done, agent: "claude"), .working, agent: "codex"), .none)
        XCTAssertEqual(yield(hookRow(.working, agent: "claude"), .done, agent: "codex"), fallback)
    }

    func testAppMapping() {
        XCTAssertEqual(ProgramStatusPrecedence.agent(forApp: "codex"), "codex")
        XCTAssertEqual(ProgramStatusPrecedence.agent(forApp: "claude-code"), "claude")
        XCTAssertNil(ProgramStatusPrecedence.agent(forApp: nil))
    }
}

/// Karar 189: hakemin satır takibi ve sessizlik sonrası yeniden öneri.
final class ProgramStatusArbiterTests: XCTestCase {
    private let clock = TestClock()
    private let recheck = TestScheduler()
    private lazy var arbiter = ProgramStatusArbiter(clock: clock, recheckScheduler: recheck)

    private func projection(_ state: AgentRowState, boundary: Bool = false, app: String? = "codex") -> ProgramStatusProjection {
        ProgramStatusProjection(state: state, outcome: state == .done && !boundary ? .success : nil,
                                isSessionBoundary: boundary, app: app, removesRow: false)
    }

    func testProgramDrivesWhenNoHookSpoke() {
        XCTAssertEqual(arbiter.offer(projection(.working)), [.decisionResolved, .working])
        XCTAssertEqual(arbiter.row?.origin, .program)
        XCTAssertEqual(arbiter.offer(projection(.done)), [.decisionResolved, .turnEnded])
        XCTAssertEqual(arbiter.offer(projection(.done, boundary: true)), [.decisionResolved, .sessionIdle])
    }

    func testNonCodexReportsNeverDriveStatus() {
        XCTAssertNil(arbiter.offer(projection(.working, app: "claude-code")))
        XCTAssertNil(arbiter.offer(projection(.working, app: "grok-build")))
        XCTAssertNil(arbiter.offer(projection(.working, app: nil)))
        XCTAssertNil(arbiter.row)
    }

    func testHookOwnsTheRowUntilSilenceThenRecheckApplies() {
        arbiter.noteHook(state: .working, agent: "codex")
        XCTAssertNil(arbiter.offer(projection(.done)))
        XCTAssertEqual(recheck.lastInterval ?? 0, ProgramStatusPrecedence.hookSilenceFallback, accuracy: 0.01)
        let applied = Recorder()
        arbiter.onRecheckEffects = { applied.effects = $0 }
        clock.advance(by: ProgramStatusPrecedence.hookSilenceFallback + 0.01)
        recheck.fire()
        XCTAssertEqual(applied.effects, [.decisionResolved, .turnEnded])
        XCTAssertEqual(arbiter.row?.origin, .program)
    }

    func testNewHookCancelsTheRecheck() {
        arbiter.noteHook(state: .working, agent: "codex")
        XCTAssertNil(arbiter.offer(projection(.done)))
        arbiter.noteHook(state: .done, agent: "codex")
        XCTAssertFalse(recheck.isScheduled)
    }

    func testRemovalDropsOnlyAProgramRow() {
        var removal = ProgramStatusProjection.restBoundary
        removal.removesRow = true
        arbiter.noteHook(state: .done, agent: "codex")
        XCTAssertNil(arbiter.offer(removal), "hook satırı yerinde kalır")
        arbiter.reset()
        _ = arbiter.offer(projection(.working))
        XCTAssertEqual(arbiter.offer(removal), [.decisionResolved, .sessionIdle])
        XCTAssertNil(arbiter.row)
    }

    func testErrorAndBlockedMapping() {
        let failed = ProgramStatusProjection(state: .done, outcome: .failure, isSessionBoundary: false, app: "codex", removesRow: false)
        XCTAssertEqual(ProgramStatusArbiter.effects(for: failed), [.decisionResolved, .turnFailed])
        XCTAssertEqual(ProgramStatusArbiter.effects(for: projection(.blocked)), [.decisionRequested, .working])
        XCTAssertEqual(ProgramStatusArbiter.effects(for: projection(.waiting)), [.decisionRequested, .working])
    }
}

private final class Recorder {
    var effects: [AgentHookEffect] = []
}
