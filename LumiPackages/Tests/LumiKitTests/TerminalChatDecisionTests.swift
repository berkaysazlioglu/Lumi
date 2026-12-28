import LumiWire
import XCTest
@testable import LumiKit

/// Karar 211: izin / plan / soru kartının içeriği ve ekrandakiyle eşleşmesi.
final class TerminalChatDecisionTests: XCTestCase {
    private func event(
        _ kind: AgentHookEventKind, tool: String, input: String, agentID: String? = nil, at seconds: TimeInterval = 0
    ) -> AgentHookEvent {
        AgentHookEvent(
            provider: .claude, terminalID: TerminalID(), kind: kind, agentID: agentID, toolName: tool, toolInput: input,
            receivedAt: Date(timeIntervalSinceReferenceDate: seconds)
        )
    }

    private func decision(_ tool: String, _ input: String, at seconds: TimeInterval = 0) throws -> TerminalChatDecision {
        try XCTUnwrap(.from(event(.permissionRequest, tool: tool, input: input, at: seconds)))
    }

    private func approval(_ decision: TerminalChatDecision) throws -> TerminalChatDecision.Approval {
        guard case .approval(let approval) = decision.content else { throw XCTSkip("onay bekleniyordu") }
        return approval
    }

    func testApprovalCarriesCommandDiffAndPlan() throws {
        XCTAssertEqual(try approval(decision("Bash", #"{"command":"ls -la"}"#)).detail, "ls -la")

        let edit = try approval(decision("Edit", #"{"file_path":"/r/a.txt","old_string":"a\nb","new_string":"a\nc"}"#))
        XCTAssertEqual(edit.detail, "/r/a.txt")
        XCTAssertEqual(edit.diff?.hunks.first?.lines.map(\.kind), [.context, .deletion, .addition])

        let plan = try approval(decision("ExitPlanMode", ##"{"plan":"# Plan"}"##))
        XCTAssertEqual(plan.plan, "# Plan")
        XCTAssertEqual(try approval(decision("mcp__slack__send", #"{"channel":"x"}"#)).toolName, "send")
    }

    /// Alt ajanın izni de aynı terminalde sorulur.
    func testSubagentPermissionAlsoOpensACard() {
        XCTAssertNotNil(TerminalChatDecision.from(event(.permissionRequest, tool: "Bash", input: "{}", agentID: "a1")))
        XCTAssertNil(TerminalChatDecision.from(event(.preToolUse, tool: "Bash", input: "{}")), "yalnız izin isteği")
    }

    func testQuestionsAreTheSameCardForBothHookEvents() throws {
        let input = #"{"questions":[{"question":"Renk?","multiSelect":true,"options":[{"label":"Mavi","description":"d"}]}]}"#
        let asked = try XCTUnwrap(TerminalChatDecision.from(event(.preToolUse, tool: "AskUserQuestion", input: input)))
        XCTAssertEqual(asked.id, TerminalChatDecision.from(event(.permissionRequest, tool: "AskUserQuestion", input: input, at: 9))?.id)
        guard case .questions(let questions) = asked.content else { return XCTFail("soru bekleniyordu") }
        XCTAssertEqual(questions.first?.options.map(\.label), ["Mavi"])
        XCTAssertEqual(questions.first?.multiSelect, true)
        XCTAssertEqual(questions.first?.allowOther, true)
    }

    // MARK: - Ekrandaki karar

    func testParallelRequestsShowTheOneOnScreen() throws {
        let first = try decision("Bash", #"{"command":"echo 111 > p1.txt"}"#)
        let second = try decision("Bash", #"{"command":"echo 222 > p2.txt"}"#, at: 1)
        let screen = ["Bash command", " echo 222 >", " p2.txt", "❯ 1. Yes"]
        XCTAssertEqual(TerminalChatDecision.shown(on: screen, among: [first, second]), second, "satır sarması eşleşmeyi bozmaz")
        XCTAssertEqual(TerminalChatDecision.shown(on: [], among: [first]), first)
        XCTAssertNil(TerminalChatDecision.shown(on: ["başka bir şey"], among: [first, second]), "emin değilse gösterilmez")
    }

    /// Başı aynı iki uzun yol: kart ekrandakinden başkasını anlatmamalı.
    func testLongPathsWithACommonFolderAreToldApart() throws {
        let folder = "/private/tmp/a-very-long-shared-folder-name/project"
        let first = try decision("Read", #"{"file_path":"\#(folder)/one/a.txt"}"#)
        let second = try decision("Read", #"{"file_path":"\#(folder)/two/b.txt"}"#, at: 1)
        let screen = ["Read file", " Read(\(folder)/two/b.txt)"]
        XCTAssertEqual(TerminalChatDecision.shown(on: screen, among: [first, second]), second)
        XCTAssertNil(TerminalChatDecision.shown(on: ["Read(\(folder)/…"], among: [first, second]), "ayırt edilemiyorsa gösterilmez")
    }

    /// Aynı dosyanın iki düzenlemesi değişen satırlarıyla ayrılır.
    func testTwoEditsOfTheSameFileAreToldApart() throws {
        let first = try decision("Edit", #"{"file_path":"/r/a.txt","old_string":"elma","new_string":"armut"}"#)
        let second = try decision("Edit", #"{"file_path":"/r/a.txt","old_string":"kiraz","new_string":"vişne"}"#, at: 1)
        let screen = ["Edit file", "a.txt", "1 -kiraz", "1 +vişne"]
        XCTAssertEqual(TerminalChatDecision.shown(on: screen, among: [first, second]), second)
    }

    func testNewPlanSupersedesTheRejectedOne() throws {
        let old = try decision("ExitPlanMode", #"{"plan":"eski"}"#)
        let new = try decision("ExitPlanMode", #"{"plan":"yeni"}"#, at: 1)
        let bash = try decision("Bash", #"{"command":"ls"}"#)
        XCTAssertTrue(new.supersedes(old))
        XCTAssertFalse(new.supersedes(bash))
        XCTAssertFalse(bash.supersedes(old))
    }

    func testRunningTheToolResolvesTheMatchingRequest() throws {
        let request = try decision("Bash", #"{"command":"ls"}"#)
        XCTAssertTrue(request.isResolved(by: event(.postToolUse, tool: "Bash", input: #"{"command":"ls"}"#)))
        XCTAssertFalse(request.isResolved(by: event(.postToolUse, tool: "Bash", input: #"{"command":"pwd"}"#)))
        XCTAssertFalse(request.isResolved(by: event(.preToolUse, tool: "Bash", input: #"{"command":"ls"}"#)))
    }

    func testBusyPromptIsDetected() {
        XCTAssertTrue(TerminalChatDecision.isPromptBusy(on: ["  Send or clear your message to answer · ctrl+s to stash"]))
        XCTAssertFalse(TerminalChatDecision.isPromptBusy(on: ["❯ 1. Yes"]))
    }

    // MARK: - Hook alanları

    func testHookCarriesModeAndContextWindow() {
        let body = Data(#"{"hook_event_name":"Stop","permission_mode":"acceptEdits","context_window":{"context_window_size":1000000}}"#.utf8)
        let event = AgentHookEvent.parse(provider: .claude, terminalID: TerminalID(), body: body)
        XCTAssertEqual(event?.permissionMode, .acceptEdits)
        XCTAssertEqual(event?.contextWindowSize, 1_000_000)
    }

    // MARK: - Fark

    func testStructuredPatchBecomesNumberedLines() throws {
        let diff = try XCTUnwrap(TerminalChatDiff.result([
            "structuredPatch": [["oldStart": 5, "newStart": 5, "lines": [" a", "-b", "+c", "+d", " e", "\\ No newline at end of file"]]],
        ]))
        XCTAssertEqual([diff.additions, diff.deletions], [2, 1])
        XCTAssertEqual(diff.hunks[0].lines.map(\.newLineNumber), [5, nil, 6, 7, 8])
        XCTAssertEqual(diff.hunks[0].lines.map(\.oldLineNumber), [5, 6, nil, nil, 7])
    }

    func testCreatedFileIsAllAdditionsAndLongDiffsAreTruncated() throws {
        let content = (0..<(TerminalChatDiff.lineLimit + 50)).map { "l\($0)" }.joined(separator: "\n") + "\n"
        let diff = try XCTUnwrap(TerminalChatDiff.result(["type": "create", "content": content]))
        XCTAssertEqual(diff.additions, TerminalChatDiff.lineLimit + 50, "sayaç gerçek sayıyı söyler")
        XCTAssertEqual(diff.hunks.flatMap(\.lines).count, TerminalChatDiff.lineLimit)
        XCTAssertTrue(diff.isTruncated)
        XCTAssertNil(TerminalChatDiff.result(["stdout": "x"]))
        XCTAssertNil(TerminalChatDiff.result(["structuredPatch": [[String: Any]]()]))
    }
}
