import Foundation
import Testing
@testable import LumiKit

/// Karar 214: Codex turları, sayaçları ve canlı satırlar.
@Suite struct CodexRolloutLifecycleTests {
    // MARK: - Tur

    @Test func turnStartsAndEnds() {
        var rollout = CodexRolloutFixture()
        #expect(rollout.start().parts == [.turn(.started), .contextWindow(258_400)])
        #expect(rollout.event(#"{"type":"task_complete","turn_id":"T1","last_agent_message":"Done.","duration_ms":4200}"#).parts
            == [.turn(.ended(outcome: .completed, durationMs: 4_200))])
        #expect(rollout.event(#"{"type":"turn_aborted","turn_id":"T1","reason":"interrupted","duration_ms":900}"#).parts
            == [.turn(.ended(outcome: .interrupted, durationMs: 900))])
        #expect(rollout.event(#"{"type":"thread_rolled_back","num_turns":2}"#).parts == [.rollback(turns: 2)])
    }

    @Test func usageLimitFailureNamesTheFullWindow() {
        var rollout = CodexRolloutFixture()
        _ = rollout.tokens(1_000)
        let records = rollout.event(#"{"type":"task_complete","turn_id":"T1","duration_ms":10,"error":{"message":"You've hit your limit.","codex_error_info":"usage_limit_exceeded"}}"#)
        guard case .alert(let alert)? = records.parts.first else { return #expect(Bool(false), "bildirim yok") }
        #expect(alert.text == "Codex hit its session limit.")
        #expect(alert.details == "You've hit your limit.")
        #expect(alert.usageLimit == TerminalChatUsageLimit(name: "session", resetsAt: Date(timeIntervalSince1970: 1_798_130_000)))
        #expect(records.parts.last == .turn(.ended(outcome: .failed, durationMs: 10)))
    }

    @Test func errorCodeCanBeAnObjectAndIsReportedOnce() {
        var rollout = CodexRolloutFixture()
        let error = #""message":"Try again.","codex_error_info":{"server_overloaded":{"status":503}}"#
        let first = rollout.event(#"{"type":"error",\#(error)}"#)
        guard case .alert(let alert)? = first.parts.first else { return #expect(Bool(false), "bildirim yok") }
        #expect(alert.text.contains("service is busy"))
        #expect(rollout.event(#"{"type":"task_complete","error":{\#(error)}}"#).parts == [.turn(.ended(outcome: .failed, durationMs: nil))])
    }

    @Test func settingsCarryModelEffortAndPermission() {
        var rollout = CodexRolloutFixture()
        let context = rollout.add(type: "turn_context", payload: #"{"turn_id":"T1","model":"gpt-6.3-astra","effort":"ultra","approval_policy":"on-request","approvals_reviewer":"auto_review","active_permission_profile":{"id":":workspace"}}"#)
        #expect(context.first?.model == "gpt-6.3-astra")
        #expect(context.first?.effortID == "ultra")
        #expect(context.first?.codexPermission == .autoReview)
        #expect(context.first?.parts.isEmpty == true)
        let applied = rollout.event(#"{"type":"thread_settings_applied","thread_settings":{"model":"gpt-6-sol","reasoning_effort":null,"approval_policy":"never","approvals_reviewer":"user","active_permission_profile":{"id":":danger-full-access"}}}"#)
        #expect(applied.first?.model == "gpt-6-sol")
        #expect(applied.first?.effortID == nil)
        #expect(applied.first?.codexPermission == .fullAccess)
    }

    @Test func contextComesFromTheLastResponse() {
        var rollout = CodexRolloutFixture()
        let records = rollout.tokens(14_359)
        #expect(records.first?.contextTokens == 14_359)
        #expect(records.parts == [.contextWindow(258_400)])
    }

    @Test func compactionReadsItsSizesFromTheSurroundingCounts() {
        var rollout = CodexRolloutFixture()
        _ = rollout.start()
        _ = rollout.tokens(190_794)
        _ = rollout.tokens(26_737, input: 0)
        #expect(rollout.item(#"{"type":"ContextCompaction","id":"cc"}"#).parts
            == [.compaction(TerminalChatCompaction(trigger: .automatic, preTokens: 190_794, postTokens: 26_737))])
        _ = rollout.start(trigger: nil)
        #expect(rollout.item(#"{"type":"ContextCompaction","id":"cd"}"#).parts
            == [.compaction(TerminalChatCompaction(trigger: .manual, preTokens: 190_794, postTokens: 26_737))])
    }

    // MARK: - Canlı satır

    @Test func liveRowIsReplacedByTheRealItem() throws {
        var rollout = CodexRolloutFixture()
        let live = try #require(rollout.exec(#"text(await tools.exec_command({cmd:"cd app && swift test",yield_time_ms:1000}))"#).call)
        #expect(!live.isFinished)
        #expect(live.category == .command && live.label == "swift test")
        let done = try #require(rollout.command("cd app && swift test").call)
        #expect(done.id == live.id && done.isFinished)
        #expect(rollout.output("Script completed").isEmpty, "satır çoktan kapandı")
    }

    @Test func secondCommandOfAScriptGetsItsOwnRow() throws {
        var rollout = CodexRolloutFixture()
        let live = try #require(rollout.exec(#"await Promise.all([tools.exec_command({cmd:"ls a"}),tools.exec_command({cmd:"ls b"})])"#).call)
        #expect(try #require(rollout.command("ls b", id: "e2").call).id == "e2")
        #expect(try #require(rollout.command("ls a", id: "e1").call).id == live.id)
    }

    @Test func rawScriptIsNeverALabel() throws {
        var rollout = CodexRolloutFixture()
        #expect(rollout.exec("const n = 1 + 1; text(n)", call: "c0").isEmpty)
        #expect(rollout.exec(#"text(await tools.write_stdin({session_id:4,chars:""}))"#, call: "c1").isEmpty)
        let unknown = try #require(rollout.exec("const c = list[0]; await tools.exec_command({cmd:c})", call: "c2").call)
        #expect(unknown.label.isEmpty)
        #expect(try #require(rollout.command("make").call).id == unknown.id, "metni bilinmeyen satır ilk komutundur")
        let partial = try #require(rollout.exec(#"await tools.exec_command({cmd:"touch part"+n+".txt"})"#, call: "c3").call)
        #expect(partial.label == "touch part…")
        #expect(try #require(rollout.command("touch part2.txt", id: "e9").call).id == partial.id)
    }

    @Test func rowWithoutAnItemIsDropped() throws {
        var rollout = CodexRolloutFixture()
        let live = try #require(rollout.exec(#"await tools.exec_command({cmd:"rm x"})"#).call)
        #expect(rollout.output("Working on it").isEmpty, "notify metni betiği bitirmez")
        #expect(rollout.output("Script failed", text: "Script error:\nrejected").parts == [.toolDropped(id: live.id)])
    }

    @Test func yieldedScriptBecomesABackgroundCommandUntilItsItemLands() throws {
        var rollout = CodexRolloutFixture()
        let live = try #require(rollout.exec(#"await tools.exec_command({cmd:"sleep 9"})"#).call)
        let detached = try #require(rollout.output("Script running with cell ID g3:1").call)
        #expect(detached.id == live.id && detached.shell?.status == .running)
        _ = rollout.response(#"{"type":"function_call","call_id":"w1","name":"wait","arguments":"{\"cell_id\":\"g3:1\"}"}"#)
        #expect(rollout.output("Script running with cell ID g3:1", call: "w1").isEmpty)
        #expect(rollout.event(#"{"type":"task_complete","turn_id":"T1"}"#).parts == [.turn(.ended(outcome: .completed, durationMs: nil))])
        let done = try #require(rollout.command("sleep 9").call)
        #expect(done.id == live.id && done.shell == nil && done.isFinished)
    }

    @Test func waitThatCollectsAnEmptyScriptDropsItsRow() throws {
        var rollout = CodexRolloutFixture()
        let live = try #require(rollout.exec(#"await tools.image_gen__imagegen({prompt:"kite"})"#).call)
        #expect(rollout.output("Script running with cell ID 7").isEmpty)
        _ = rollout.response(#"{"type":"function_call","call_id":"w1","name":"wait","arguments":"{\"cell_id\":\"7\"}"}"#)
        #expect(rollout.output("Script completed", call: "w1").parts == [.toolDropped(id: live.id)])
    }

    @Test func commandLeftInASessionKeepsRunningAndStopsWithTheTurn() throws {
        var rollout = CodexRolloutFixture()
        _ = rollout.exec(#"await tools.exec_command({cmd:"npm run dev"})"#)
        let output = rollout.output("Script completed", text: #"{"chunk_id":"a","session_id":99207,"output":""}"#)
        #expect(output.call?.shell?.status == .running)
        let aborted = rollout.event(#"{"type":"turn_aborted","turn_id":"T1","reason":"interrupted"}"#)
        #expect(aborted.call?.shell?.status == .stopped)
        #expect(aborted.parts.last == .turn(.ended(outcome: .interrupted, durationMs: nil)))
        #expect(Set(aborted.map(\.id)).count == aborted.count, "kayıt kimlikleri benzersizdir")
    }

    @Test func blockingQuestionShowsTheAnswer() throws {
        var rollout = CodexRolloutFixture()
        let arguments = CodexRolloutFixture.quoted(#"{"questions":[{"id":"scope","question":"Which scope?","options":[{"label":"Large","description":"All."}]},{"id":"name","question":"Which name?","options":[]}]}"#)
        let asked = try #require(rollout.response(#"{"type":"function_call","call_id":"q1","name":"request_user_input","arguments":\#(arguments)}"#).call)
        #expect(asked.name == "request_user_input" && !asked.isFinished)
        let answered = try #require(rollout.add(type: "retained_context", payload: #"{"type":"verified_answer","turn_id":"T1","call_id":"q1","questions":[{"question":"Which scope?\nLarge: All.","answer":"Large"},{"question":"Which name?","answer":"None of the above\nuser_note: Gamma"}]}"#).call)
        #expect(answered.id == asked.id && answered.isFinished)
        #expect(answered.output == "Which scope?\nLarge\n\nWhich name?\nGamma")
        #expect(rollout.response(#"{"type":"function_call_output","call_id":"q1","output":"{\"answers\":{}}"}"#).isEmpty)
    }

    @Test func skippedQuestionStaysAsUnanswered() throws {
        var rollout = CodexRolloutFixture()
        let arguments = CodexRolloutFixture.quoted(#"{"questions":[{"id":"a","question":"Which?"}]}"#)
        _ = rollout.response(#"{"type":"function_call","call_id":"q1","name":"request_user_input","arguments":\#(arguments)}"#)
        let output = try #require(rollout.response(#"{"type":"function_call_output","call_id":"q1","output":"{\"answers\":{}}"}"#).call)
        #expect(output.output == "Not answered" && output.isFinished)
    }

    @Test func timelineShowsOneRowPerCommand() {
        var rollout = CodexRolloutFixture()
        var builder = TerminalChatTimelineBuilder()
        builder.add(rollout.exec(#"await tools.exec_command({cmd:"ls"})"#, call: "c1"))
        builder.add(rollout.command("ls", id: "e1"))
        builder.add(rollout.output("Script completed", call: "c1"))
        builder.add(rollout.item(#"{"type":"AgentMessage","id":"m","content":[{"type":"Text","text":"Hm"}]}"#))
        builder.add(rollout.exec(#"await tools.exec_command({cmd:"rm x"})"#, call: "c2"))
        builder.add(rollout.output("Script failed", call: "c2"))
        let entries = builder.snapshot().entries
        #expect(entries.map(\.kind) == [.tools, .message], "sonuçsuz kalan satır kalkar")
        #expect(entries[0].tools.map(\.isFinished) == [true])
    }

    // MARK: - Eski biçim

    @Test func legacyRolloutUsesEventsAndResponseItems() throws {
        var rollout = CodexRolloutFixture(paginated: false)
        #expect(rollout.event(#"{"type":"user_message","message":"fix it","local_images":["/tmp/a.png"]}"#).parts.count == 2)
        #expect(rollout.response(#"{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>"}]}"#).isEmpty)
        #expect(rollout.response(#"{"type":"reasoning","summary":[{"type":"summary_text","text":"Think"}]}"#).parts.count == 1)
        let command = try #require(rollout.response(#"{"type":"function_call","call_id":"c1","name":"shell","arguments":"{\"command\":[\"bash\",\"-lc\",\"ls -la\"]}"}"#).call)
        #expect(command.category == .command && command.label == "ls -la" && !command.isFinished)
        let result = rollout.response(#"{"type":"function_call_output","call_id":"c1","output":"{\"output\":\"a\\nb\",\"metadata\":{\"exit_code\":2,\"duration_seconds\":0.5}}"}"#)
        #expect(result.parts == [.toolResult(TerminalChatToolResult(toolUseID: "c1", isError: true, output: "a\nb", exitCode: 2, durationMs: 500))])
        let patch = CodexRolloutFixture.quoted("*** Begin Patch\n*** Update File: a.txt\n@@\n ctx\n-old\n+new\n*** End Patch\n")
        let edit = try #require(rollout.response(#"{"type":"custom_tool_call","call_id":"c2","name":"apply_patch","input":\#(patch)}"#).call)
        #expect(edit.changes.map(\.path) == ["/work/app/a.txt"])
        #expect(edit.changes.first?.additions == 1)
        #expect(rollout.event(#"{"type":"agent_message","message":"Fixed."}"#).parts == [.text("Fixed.")])
        #expect(rollout.event(#"{"type":"context_compacted"}"#).parts.count == 1)
        #expect(rollout.item(#"{"type":"AgentMessage","id":"m","content":[{"type":"Text","text":"Fixed."}]}"#).isEmpty, "eski biçimde öğe kopyadır")
    }
}
