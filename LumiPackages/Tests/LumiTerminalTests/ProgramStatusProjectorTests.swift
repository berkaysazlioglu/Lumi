import Foundation
import XCTest
@testable import LumiTerminal

/// Karar 189: OSC 7501 kayıtlarının satır projeksiyonu. Diziler codex-cli
/// 0.172.0'ın PTY'de gerçekten yazdıklarıdır (2026-12-16 kaydı): açılışta
/// `idle, working, idle`; turn'de `working, done`; Esc'te `working, idle`;
/// çıkışta `idle, clear`.
final class ProgramStatusProjectorTests: XCTestCase {
    private func codex(_ state: String) -> ProgramStatusStreamEvent {
        guard case .some(.report(let report)) = ProgramStatusProtocol.parseBody("state=\(state):app=codex") else {
            fatalError("geçersiz test raporu")
        }
        return .message(.report(report))
    }

    private let clear = ProgramStatusStreamEvent.message(.report(ProgramStatusReport(id: nil, state: .clear)))

    private func state(_ projection: ProgramStatusProjection) -> String {
        if projection.removesRow { return "removed" }
        if projection.isSessionBoundary { return "rest" }
        switch (projection.state, projection.outcome) {
        case (.working, _): return "working"
        case (.waiting, _): return "waiting"
        case (.blocked, _): return "blocked"
        case (.done, .failure): return "failed"
        case (.done, _): return "done"
        }
    }

    private func run(_ events: [ProgramStatusStreamEvent]) -> [String] {
        var projector = ProgramStatusProjector()
        return events.flatMap { projector.process([$0]) }.map(state)
    }

    func testCodexStartupWorkSettlesToRest() {
        XCTAssertEqual(run([codex("idle"), codex("working"), codex("idle")]), ["rest", "working", "rest"])
    }

    func testFinishedTurnSurvivesTheFollowingIdle() {
        XCTAssertEqual(run([codex("working"), codex("done"), codex("idle")]), ["working", "done"])
    }

    func testEscapeInterruptIsRestNotAResult() {
        XCTAssertEqual(run([codex("working"), codex("idle")]), ["working", "rest"])
    }

    func testExitClearRemovesTheRow() {
        XCTAssertEqual(run([codex("working"), codex("done"), codex("idle"), clear]), ["working", "done", "removed"])
    }

    func testErrorIsAFailedTurn() {
        XCTAssertEqual(run([codex("working"), codex("error")]), ["working", "failed"])
    }

    func testBlockedKinds() {
        XCTAssertEqual(run([codex("blocked:kind=permission")]), ["waiting"])
        XCTAssertEqual(run([codex("blocked:kind=question")]), ["waiting"])
        XCTAssertEqual(run([codex("blocked:kind=auth")]), ["blocked"])
        XCTAssertEqual(run([codex("blocked")]), ["blocked"])
    }

    func testRedrawRepeatsAreDeduplicated() {
        XCTAssertEqual(run([codex("working"), codex("working"), codex("working")]), ["working"])
    }

    func testPromptStartEndsALiveProgramButKeepsItsResult() {
        XCTAssertEqual(run([codex("working"), .promptStart]), ["working", "removed"])
        XCTAssertEqual(run([codex("working"), codex("done"), .promptStart]), ["working", "done"])
    }

    func testNextInvocationStartsFresh() {
        // Kalan done kaydından sonra yeni çağrının ilk idle'ı dinlenmedir.
        XCTAssertEqual(
            run([codex("working"), codex("done"), .promptStart, codex("idle")]),
            ["working", "done", "rest"]
        )
    }

    func testFullResetRemovesEverything() {
        XCTAssertEqual(run([codex("working"), .fullReset]), ["working", "removed"])
    }

    func testProjectionCarriesTheApp() {
        var projector = ProgramStatusProjector()
        XCTAssertEqual(projector.process([codex("working")]).first?.app, "codex")
    }
}
