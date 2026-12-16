import Foundation
import LumiKit
import XCTest
@testable import LumiTerminal

/// Karar 189: Codex durumunun Orca paritesi — hook'lar + OSC 7501 + Interrupt.
final class TerminalPipelineCodexStatusTests: XCTestCase {
    private let terminal = TerminalID()
    private let clock = TestClock()
    private let interrupt = TestScheduler()
    private let recheck = TestScheduler()
    private var pipeline: TerminalPipeline!
    private var statuses: StatusLog!

    override func setUp() {
        super.setUp()
        pipeline = TerminalPipeline(
            queue: DispatchQueue(label: "lumi.test.pipeline.codex.\(UUID().uuidString)"),
            coalescerScheduler: TestScheduler(),
            interruptScheduler: interrupt,
            programStatusRecheckScheduler: recheck,
            clock: clock,
            initialProvider: .codex
        )
        let log = StatusLog()
        statuses = log
        pipeline.onStatusChange = { log.append($0) }
    }

    private func osc(_ state: String) {
        _ = pipeline.processOutput(Data("\u{1B}]7501;state=\(state)\u{1B}\\".utf8))
    }

    private func codexHook(
        _ kind: AgentHookEventKind, toolName: String? = nil, agentID: String? = nil,
        source: String? = nil, sessionID: String? = nil, toolUseID: String? = nil
    ) -> AgentHookEvent {
        AgentHookEvent(
            provider: .codex, terminalID: terminal, kind: kind, sessionID: sessionID,
            agentID: agentID, toolName: toolName, source: source, toolUseID: toolUseID
        )
    }

    // MARK: - OSC 7501 (hook'suz Codex)

    /// `agentHooksEnabled` kapalıyken de Codex doğru durum verir (karar 176'nın bedeli kalktı).
    func testHooklessCodexIsDrivenByProgramStatus() {
        osc("idle:app=codex")
        osc("working:app=codex")
        osc("idle:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .idle, "açılış işi dinlenmeye döner")

        osc("working:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .working)
        osc("done:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .waitingUnseen)
        osc("idle:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .waitingUnseen, "görülmemiş sonuç korunur")
        XCTAssertEqual(statuses.values, [.working, .idle, .working, .waitingUnseen])
    }

    func testSeenHooklessTurnIsNotRearmedByRedraws() {
        osc("working:app=codex")
        osc("done:app=codex")
        pipeline.setTabFocused(true)
        pipeline.setTabFocused(false)
        XCTAssertEqual(pipeline.statusMachine.status, .waitingSeen)
        for _ in 0 ..< 3 {
            osc("idle:app=codex")
            _ = pipeline.processOutput(Data("redraw \u{1B}]0;codex\u{07}".utf8))
        }
        XCTAssertEqual(pipeline.statusMachine.status, .waitingSeen)
    }

    func testHooklessEscapeInterruptRestsWithoutAResult() {
        osc("working:app=codex")
        osc("idle:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .idle)
    }

    func testProgramErrorShowsError() {
        osc("working:app=codex")
        osc("error:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .error)
        osc("working:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .working, "yeni iş hatayı kaldırır")
    }

    func testProgramBlockedRaisesDecisionFlag() {
        osc("working:app=codex")
        osc("blocked:kind=permission:app=codex")
        XCTAssertTrue(pipeline.decisionTracker.isAwaitingDecision)
        XCTAssertEqual(pipeline.statusMachine.status, .working)
        osc("working:app=codex")
        XCTAssertFalse(pipeline.decisionTracker.isAwaitingDecision)
    }

    func testExitClearReturnsAProgramRowToIdle() {
        osc("working:app=codex")
        osc("clear")
        XCTAssertEqual(pipeline.statusMachine.status, .idle)
    }

    func testProgramStatusIsIdentityEvidence() {
        let plain = TerminalPipeline(queue: DispatchQueue(label: "lumi.test.pipeline.codex.id"), coalescerScheduler: TestScheduler())
        _ = plain.processOutput(Data("\u{1B}]7501;state=idle:app=codex\u{07}".utf8))
        XCTAssertEqual(plain.currentHint, .codex)
    }

    func testQueryIsNeverAnsweredAndChangesNothing() {
        // Lumi yanıt vermez (Claude başlık glifleri değişmesin); Codex yanıt beklemez.
        osc("?")
        XCTAssertEqual(statuses.values, [])
        XCTAssertEqual(pipeline.statusMachine.status, .idle)
    }

    // MARK: - Öncelik: hook'lar kazanır

    func testHooksWinWhileTheyAgreeOrSpeak() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        osc("working:app=codex")
        // 7501 `done` Stop hook'undan önce gelir: hook satırı sahibidir.
        osc("done:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .working)
        XCTAssertTrue(recheck.isScheduled)
        pipeline.processHookEvent(codexHook(.stop))
        XCTAssertEqual(pipeline.statusMachine.status, .waitingUnseen)
        XCTAssertFalse(recheck.isScheduled, "yeni hook yeniden öneriyi iptal eder")
        XCTAssertEqual(statuses.values, [.working, .waitingUnseen], "turn başına tek bitiş")
    }

    func testProgramTakesOverAfterTwoMinutesOfHookSilence() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(codexHook(.preToolUse, toolName: "shell"))
        osc("error:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .working)
        clock.advance(by: ProgramStatusPrecedence.hookSilenceFallback + 1)
        recheck.fire()
        XCTAssertEqual(pipeline.statusMachine.status, .error, "Codex başarısız turn için Stop göndermez")
    }

    func testStaleWorkingReportCannotReopenASettledTurn() {
        osc("working:app=codex")
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(codexHook(.stop))
        osc("blocked:kind=permission:app=codex")
        osc("working:app=codex")
        XCTAssertEqual(pipeline.statusMachine.status, .waitingUnseen)
        XCTAssertFalse(recheck.isScheduled)
    }

    /// codex-cli 0.172.0 ile geçici `CODEX_HOME`'da kaydedilen gerçek oturum
    /// (2026-12-16): açılış (hook yok, `SessionStart` ilk turn'e ertelenir),
    /// Esc ile kesilen turn (`Interrupt` hook'u, Stop yok), biten turn, çıkış.
    func testRecordedCodexSessionWithHooks() {
        osc("idle:app=codex")
        osc("working:app=codex")
        osc("idle:app=codex")
        pipeline.processHookEvent(codexHook(.sessionStart, source: "startup", sessionID: "thread"))
        pipeline.processHookEvent(codexHook(.userPromptSubmit, sessionID: "thread"))
        osc("working:app=codex")
        pipeline.processHookEvent(codexHook(.interrupt, sessionID: "thread"))
        osc("idle:app=codex")
        pipeline.processHookEvent(codexHook(.userPromptSubmit, sessionID: "thread"))
        osc("working:app=codex")
        osc("done:app=codex")
        pipeline.processHookEvent(codexHook(.stop, sessionID: "thread"))
        osc("idle:app=codex")
        osc("clear")
        XCTAssertEqual(statuses.values, [.working, .idle, .working, .waitingUnseen, .working, .waitingUnseen])
        XCTAssertFalse(recheck.isScheduled)
    }

    // MARK: - Interrupt hook'u ve klavye

    func testInterruptHookEndsTheTurnAndSignalsOnce() {
        let signals = StatusLog()
        pipeline.onInterruptInferred = { signals.append(.idle) }
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(codexHook(.interrupt))
        XCTAssertEqual(pipeline.statusMachine.status, .waitingUnseen)
        XCTAssertEqual(signals.values.count, 1)
        // Geç gelen 7501 idle aynı hükmü söyler: tekrar sinyal / durum yok.
        osc("idle:app=codex")
        pipeline.processHookEvent(codexHook(.interrupt))
        XCTAssertEqual(signals.values.count, 1)
        XCTAssertEqual(statuses.values, [.working, .waitingUnseen])
    }

    /// Orca: Codex'te Esc görünüm de kapatır, Ctrl+C yan sohbetten çıkar —
    /// klavyeden kesme çıkarılmaz; hüküm `Interrupt` hook'udur.
    func testCodexKeystrokesDoNotInferAnInterrupt() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        _ = pipeline.processInput(Data([0x1B]))
        _ = pipeline.processInput(Data([0x03]))
        XCTAssertFalse(interrupt.isScheduled)
        XCTAssertEqual(pipeline.statusMachine.status, .working)
    }

    // MARK: - Soru / onay

    func testAsyncQuestionKeepsDecisionUntilAnswered() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(AgentHookEvent(
            provider: .codex, terminalID: terminal, kind: .postToolUse,
            toolName: CodexHookFields.asyncQuestionTool, toolUseID: "call-1", asyncQuestionCount: 2
        ))
        XCTAssertTrue(pipeline.decisionTracker.isAwaitingDecision)
        pipeline.processHookEvent(codexHook(.preToolUse, toolName: "shell"))
        pipeline.processHookEvent(codexHook(.postToolUse, toolName: "shell"))
        XCTAssertTrue(pipeline.decisionTracker.isAwaitingDecision, "Codex soru arkasında çalışır")
        XCTAssertEqual(pipeline.statusMachine.status, .working)

        pipeline.processHookEvent(reply([CodexAsyncQuestionReply(callID: "call-1", index: 0)]))
        XCTAssertTrue(pipeline.decisionTracker.isAwaitingDecision)
        pipeline.processHookEvent(reply([CodexAsyncQuestionReply(callID: "call-1", index: 1)]))
        XCTAssertFalse(pipeline.decisionTracker.isAwaitingDecision)
    }

    func testSkipKeyClosesTheFocusedQuestion() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(AgentHookEvent(
            provider: .codex, terminalID: terminal, kind: .postToolUse,
            toolName: CodexHookFields.asyncQuestionTool, toolUseID: "call-1", asyncQuestionCount: 1
        ))
        XCTAssertTrue(pipeline.decisionTracker.isAwaitingDecision)
        _ = pipeline.processInput(Data([0x1D]))
        XCTAssertFalse(pipeline.decisionTracker.isAwaitingDecision)
        XCTAssertEqual(pipeline.statusMachine.status, .working)
    }

    func testStopDropsOpenQuestions() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(AgentHookEvent(
            provider: .codex, terminalID: terminal, kind: .postToolUse,
            toolName: CodexHookFields.asyncQuestionTool, toolUseID: "call-1", asyncQuestionCount: 1
        ))
        pipeline.processHookEvent(codexHook(.stop))
        XCTAssertFalse(pipeline.decisionTracker.isAwaitingDecision)
        XCTAssertEqual(pipeline.statusMachine.status, .waitingUnseen)
    }

    func testAutoReviewedApprovalDoesNotWaitForTheUser() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(AgentHookEvent(
            provider: .codex, terminalID: terminal, kind: .permissionRequest,
            toolName: "shell", isApprovalAutoReviewed: true
        ))
        XCTAssertFalse(pipeline.decisionTracker.isAwaitingDecision)
        XCTAssertEqual(pipeline.statusMachine.status, .working)
    }

    func testAnyLeadPostToolUseClosesTheApproval() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(codexHook(.permissionRequest, toolName: "shell"))
        XCTAssertTrue(pipeline.decisionTracker.isAwaitingDecision)
        pipeline.processHookEvent(codexHook(.postToolUse, toolName: "apply_patch"))
        XCTAssertFalse(pipeline.decisionTracker.isAwaitingDecision)
    }

    // MARK: - Oturum başlangıcı ve geçici thread'ler

    func testCompactSessionStartDoesNotEndARunningTurn() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(codexHook(.sessionStart, source: "compact"))
        XCTAssertEqual(pipeline.statusMachine.status, .working)
        pipeline.processHookEvent(codexHook(.sessionStart, source: "fork"))
        XCTAssertEqual(pipeline.statusMachine.status, .idle)
    }

    func testChildSessionStartIsIgnored() {
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(codexHook(.subagentStart, agentID: "child-1"))
        pipeline.processHookEvent(codexHook(.sessionStart, source: "startup", sessionID: "child-1"))
        XCTAssertEqual(pipeline.statusMachine.status, .working)
    }

    func testSideChatHooksCannotChangeTheMainTurn() {
        let main = AgentHookEvent(provider: .codex, terminalID: terminal, kind: .userPromptSubmit,
                                  sessionID: "main-thread", transcriptPath: "/tmp/rollout.jsonl")
        XCTAssertTrue(pipeline.processHookEvent(main))
        XCTAssertFalse(pipeline.processHookEvent(ephemeral(.sessionStart, source: "fork", session: "side-1")))
        XCTAssertFalse(pipeline.processHookEvent(ephemeral(.stop, session: "side-1")))
        XCTAssertEqual(pipeline.statusMachine.status, .working)
    }

    func testHiddenThreadStartIsDroppedButARealNewConversationStarts() {
        let main = AgentHookEvent(provider: .codex, terminalID: terminal, kind: .stop,
                                  sessionID: "main-thread", transcriptPath: "/tmp/rollout.jsonl")
        pipeline.processHookEvent(codexHook(.userPromptSubmit))
        pipeline.processHookEvent(main)
        XCTAssertFalse(pipeline.processHookEvent(ephemeral(.sessionStart, source: "startup", session: "title-1")))
        XCTAssertFalse(pipeline.processHookEvent(ephemeral(
            .userPromptSubmit, session: "title-1", prompt: "Generate a concise, single-line task title for this"
        )))
        XCTAssertEqual(pipeline.statusMachine.status, .waitingUnseen)

        XCTAssertFalse(pipeline.processHookEvent(ephemeral(.sessionStart, source: "startup", session: "new-1")))
        XCTAssertTrue(pipeline.processHookEvent(ephemeral(.userPromptSubmit, session: "new-1", prompt: "fix the bug")))
        XCTAssertEqual(pipeline.statusMachine.status, .working)
    }

    // MARK: - Claude değişmez

    func testClaudeProgramStatusReportsAreIgnored() {
        let claude = TerminalPipeline(
            queue: DispatchQueue(label: "lumi.test.pipeline.claude.7501"),
            coalescerScheduler: TestScheduler(), interruptScheduler: TestScheduler()
        )
        claude.processHookEvent(AgentHookEvent(provider: .claude, terminalID: terminal, kind: .userPromptSubmit))
        _ = claude.processOutput(Data("\u{1B}]7501;state=done:app=claude-code\u{07}".utf8))
        XCTAssertEqual(claude.statusMachine.status, .working)
    }

    // MARK: - Yardımcılar

    private func reply(_ items: [CodexAsyncQuestionReply]) -> AgentHookEvent {
        AgentHookEvent(provider: .codex, terminalID: terminal, kind: .userPromptSubmit, asyncQuestionReplies: items)
    }

    private func ephemeral(
        _ kind: AgentHookEventKind, source: String? = nil, session: String, prompt: String? = nil
    ) -> AgentHookEvent {
        AgentHookEvent(
            provider: .codex, terminalID: terminal, kind: kind, sessionID: session,
            source: source, promptHead: prompt, isTranscriptPathNull: true
        )
    }
}

private final class StatusLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [TerminalStatus] = []

    func append(_ value: TerminalStatus) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var values: [TerminalStatus] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
