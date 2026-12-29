import Testing
import Foundation
@testable import LumiState
import LumiKit
import LumiTestSupport

// `remote_wait_for_terminal` (karar 221).

private let start = ContinuousClock.now

private func session(
    _ status: TerminalStatus, asking: Bool = false, provider: AgentProvider? = .claude, activity: TimeInterval = 0
) -> RemoteSessionInfo {
    RemoteSessionInfo(id: "aaaaaaaa-1111", title: "Fix build", repoName: "game", status: status.rawValue,
                      provider: provider, awaitingDecision: asking, lastActivityAt: Date(timeIntervalSince1970: activity))
}

@MainActor
struct RemoteTurnWaitTests {
    @Test func aRestingAgentIsReportedOnceItsStateSettles() {
        var turn = RemoteTurnWait(prompt: nil)
        #expect(turn.observe(session(.working), at: start) == nil)
        #expect(turn.observe(session(.waitingUnseen), at: start + .seconds(1)) == nil)
        // Stop'tan sonra süren tur "bitti" değildir.
        #expect(turn.observe(session(.working), at: start + .seconds(2)) == nil)
        #expect(turn.observe(session(.waitingUnseen), at: start + .seconds(3)) == nil)
        #expect(turn.observe(session(.waitingUnseen), at: start + .seconds(3) + RemoteTurnWait.settle) == .stopped)
    }

    @Test func aQuicklyApprovedPermissionIsNotADecision() {
        var turn = RemoteTurnWait(prompt: nil)
        #expect(turn.observe(session(.working, asking: true), at: start) == nil)
        #expect(turn.observe(session(.working), at: start + .seconds(1)) == nil)
        #expect(turn.observe(session(.working, asking: true), at: start + .seconds(2)) == nil)
        #expect(turn.observe(session(.working, asking: true), at: start + .seconds(4)) == .needsDecision)
    }

    @Test func theOldDoneIsNotTheAnswerToANewPrompt() {
        let prompt = RemotePromptMark(at: start, baseline: .sent(lastActivityAt: Date(timeIntervalSince1970: 10)))
        var turn = RemoteTurnWait(prompt: prompt)
        #expect(turn.observe(session(.waitingSeen, activity: 10), at: start + .seconds(5)) == nil)
        #expect(!turn.hasStarted)
        #expect(turn.observe(session(.working, activity: 20), at: start + .seconds(6)) == nil)
        #expect(turn.hasStarted)
        #expect(turn.observe(session(.waitingUnseen, activity: 30), at: start + .seconds(7)) == nil)
        #expect(turn.observe(session(.waitingUnseen, activity: 30), at: start + .seconds(9)) == .stopped)
    }

    @Test func aTurnThatFinishedBeforeTheWaitIsNotCalledUnstarted() {
        let prompt = RemotePromptMark(at: start, baseline: .sent(lastActivityAt: Date(timeIntervalSince1970: 10)))
        var turn = RemoteTurnWait(prompt: prompt)
        #expect(turn.observe(session(.waitingUnseen, activity: 25), at: start + .seconds(4)) == nil)
        #expect(turn.observe(session(.waitingUnseen, activity: 25), at: start + .seconds(6)) == .stopped)
    }

    @Test func aPromptThatNeverStartsIsReportedAfterTheGrace() {
        var turn = RemoteTurnWait(prompt: RemotePromptMark(at: start, baseline: .newTerminal))
        #expect(turn.observe(session(.idle, activity: 5), at: start + .seconds(20)) == nil)
        #expect(turn.observe(session(.idle, activity: 5), at: start + .seconds(30)) == nil)
        #expect(turn.observe(session(.idle, activity: 5), at: start + .seconds(32)) == .notStarted)
    }

    @Test func closingTheTerminalOrTheAgentEndsTheWait() {
        var closed = RemoteTurnWait(prompt: nil)
        #expect(closed.observe(nil, at: start) == .closed)
        var exited = RemoteTurnWait(prompt: nil)
        #expect(exited.observe(session(.idle, provider: nil), at: start) == .agentExited)
    }
}

/// Zamanı uyku ilerletir; `script` her adımda hub'ın durumunu değiştirebilir.
@MainActor
private final class WaitFixture {
    let controller = FakeRemoteControllerService(hubs: [RemoteHubInfo(id: "hub-build", name: "Build Mac", isOnline: true)])
    private(set) var elapsed: Duration = .zero
    var script: [(at: Duration, step: @MainActor () -> Void)] = []
    private(set) var toolbox: RemoteMCPToolbox!

    init(_ first: RemoteSessionInfo) {
        show(first)
        toolbox = RemoteMCPToolbox(
            controller: controller,
            now: { [unowned self] in start + self.elapsed },
            sleep: { [unowned self] duration in
                self.elapsed += duration
                while let next = self.script.first, next.at <= self.elapsed {
                    self.script.removeFirst()
                    next.step()
                }
            })
    }

    func show(_ session: RemoteSessionInfo?) {
        controller.emitConnected("hub-build", RemoteHubSnapshot(sessions: session.map { [$0] } ?? []))
    }

    func call(_ name: String, _ extra: [String: Any] = [:]) async -> MCPToolResult {
        let args = ["hub": "Build Mac", "terminal_id": "aaaaaaaa"].merging(extra) { $1 }
        return await toolbox.call(name: name, arguments: try! JSONSerialization.data(withJSONObject: args))
    }
}

@MainActor
struct RemoteWaitToolTests {
    @Test func sendThenWaitReturnsTheNewAnswer() async {
        let f = WaitFixture(session(.waitingSeen, activity: 1))
        f.controller.reading = .transcript([
            ChatMessage(id: "1", role: .assistant, blocks: [.text("Build is green.", presentation: nil)], timestampMs: nil, turnId: nil),
        ])
        #expect(!(await f.call(RemoteMCPTools.sendToTerminal, ["text": "fix it"])).isError)
        f.script = [
            (.seconds(3), { f.show(session(.working, activity: 2)) }),
            (.seconds(20), { f.show(session(.waitingUnseen, activity: 3)) }),
        ]
        let result = await f.call(RemoteMCPTools.waitForTerminal)
        #expect(!result.isError)
        #expect(result.text.contains("Build Mac / game / Fix build — done"))
        #expect(result.text.contains("Build is green."))
        #expect(f.elapsed >= .seconds(21))
    }

    @Test func aDecisionReturnsTheScreenWithTheMenu() async {
        let f = WaitFixture(session(.working, asking: true))
        f.controller.screen = "Bash(rm -rf build)\n❯ 1. Yes\n  2. No\n"
        let result = await f.call(RemoteMCPTools.waitForTerminal)
        #expect(result.text.contains("awaiting-decision") && result.text.contains("❯ 1. Yes"))
    }

    /// Hub'ın bayrağı izin verilince değil, izin verilen araç bitince düşer.
    @Test func anAnsweredDecisionIsWaitedOut() async {
        let f = WaitFixture(session(.working, asking: true, activity: 1))
        f.controller.screen = """
        ⏺ Bash(make build)
          ⎿  Running…
        ────────────────────────────────────────
        ❯
        ────────────────────────────────────────
          ⏵⏵ accept edits on (shift+tab to cycle) · esc to interrupt
        """
        f.controller.reading = .transcript([
            ChatMessage(id: "1", role: .assistant, blocks: [.text("Built.", presentation: nil)], timestampMs: nil, turnId: nil),
        ])
        f.script = [(.seconds(90), { f.show(session(.waitingUnseen, activity: 2)) })]
        let result = await f.call(RemoteMCPTools.waitForTerminal)
        #expect(result.text.contains("— done") && result.text.contains("Built."))
        #expect(f.elapsed >= .seconds(91) && f.elapsed < .seconds(93))
    }

    /// Ardışık izin: bayrak hiç düşmez, yeni menü ekrandan görülür.
    @Test func aSecondDecisionBehindTheFirstIsFound() async {
        let f = WaitFixture(session(.working, asking: true))
        f.controller.screen = "⏺ Bash(make build)\n  ⎿  Running…"
        f.script = [(.seconds(20), { f.controller.screen = "Do you want to proceed?\n❯ 1. Yes\n  2. No\n" })]
        #expect(await f.call(RemoteMCPTools.waitForTerminal).text.contains("Do you want to proceed?"))
        #expect(f.elapsed < .seconds(27))
    }

    @Test func theTimeoutSaysItIsStillWorking() async {
        let f = WaitFixture(session(.working))
        let result = await f.call(RemoteMCPTools.waitForTerminal, ["timeout_seconds": 10])
        #expect(!result.isError && result.text.contains("still working after 10s"))
        #expect(f.elapsed == .seconds(10))
    }

    @Test func aDroppedLinkIsWaitedOutButAClosedOneIsNot() async {
        let f = WaitFixture(session(.working, activity: 1))
        f.script = [
            (.seconds(2), { f.controller.emit(.linkChanged(hubId: "hub-build", .connecting)) }),
            (.seconds(8), { f.show(session(.waitingUnseen, activity: 2)) }),
        ]
        #expect(await f.call(RemoteMCPTools.waitForTerminal).text.contains("— done"))

        f.show(session(.working))
        f.script = [(f.elapsed + .seconds(1), { f.controller.emit(.linkChanged(hubId: "hub-build", .disconnected)) })]
        let ended = await f.call(RemoteMCPTools.waitForTerminal)
        #expect(ended.isError && ended.text.contains("remote_connect_hub"))
    }

    @Test func shellsHaveNoTurns() async {
        let f = WaitFixture(session(.idle, provider: nil))
        #expect(await f.call(RemoteMCPTools.waitForTerminal).isError)
    }
}
