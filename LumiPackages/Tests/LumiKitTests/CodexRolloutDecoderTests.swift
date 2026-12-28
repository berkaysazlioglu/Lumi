import Foundation
import Testing
@testable import LumiKit

/// Karar 214: Codex rollout öğeleri → chat kayıtları.
@Suite struct CodexRolloutDecoderTests {
    @Test func messagesKeepOrderTextAndNarration() {
        var rollout = CodexRolloutFixture()
        let user = rollout.item(#"{"type":"UserMessage","id":"u1","content":[{"type":"text","text":"fix the parser","text_elements":[]}]}"#)
        #expect(user.map(\.role) == [.user])
        #expect(user.parts == [.text("fix the parser")])
        #expect(user[0].id == "codex-1")
        #expect(user[0].timestamp != nil)

        let said = rollout.item(#"{"type":"AgentMessage","id":"m1","content":[{"type":"Text","text":"Looking."}],"phase":"commentary"}"#)
        #expect(said.parts == [.narration("Looking.")])
        let reply = rollout.item(#"{"type":"AgentMessage","id":"m2","content":[{"type":"Text","text":"Done."}],"phase":"final_answer"}"#)
        #expect(reply.parts == [.text("Done.")])
        #expect(reply[0].role == .assistant)
    }

    @Test func rawResponseMessagesAreNeverShown() {
        var rollout = CodexRolloutFixture()
        #expect(rollout.response(#"{"type":"message","role":"user","id":"x","content":[{"type":"input_text","text":"<environment_context>…"}]}"#).isEmpty)
        #expect(rollout.response(#"{"type":"message","role":"assistant","id":"m1","content":[{"type":"output_text","text":"Done."}]}"#).isEmpty)
        #expect(rollout.event(#"{"type":"user_message","message":"kopya"}"#).isEmpty)
        #expect(rollout.add(type: "world_state", payload: #"{"type":"x"}"#).isEmpty)
        #expect(rollout.item(#"{"type":"SomethingNew","id":"n1"}"#).isEmpty)
        #expect(rollout.item(#"{"type":"Extension","kind":"clock.sleep","id":"n2","durationMs":60000}"#).isEmpty)
    }

    @Test func pastedImagesKeepTheirNumberAndFallBackToTheRawPrompt() throws {
        var rollout = CodexRolloutFixture()
        _ = rollout.response(#"{"type":"message","id":"r1","role":"user","content":[{"type":"input_image","image_url":"data:image/png;base64,AAAA"}]}"#)
        let user = rollout.item(#"{"type":"UserMessage","id":"u1","content":[{"type":"local_image","path":"/var/tmp/clip.png"},{"type":"text","text":"[Image #1] what is this"}]}"#)
        guard case .image(let image) = user.parts[1] else { return #expect(Bool(false), "görsel yok") }
        #expect(image.pasteNumber == 1)
        #expect(image.candidatePaths == ["/var/tmp/clip.png"])
        let location = try #require(image.location)
        #expect(location.line.offset == 1_000, "ham kopyanın satırı")
        #expect(location.path == [.key("payload"), .key("content"), .image(0)])
    }

    @Test func dataURLImagePointsAtItsOwnLine() {
        var rollout = CodexRolloutFixture()
        let user = rollout.item(#"{"type":"UserMessage","id":"u1","content":[{"type":"text","text":"bak"},{"type":"image","image_url":"data:image/png;base64,AAAA"}]}"#)
        guard case .image(let image) = user.parts[1] else { return #expect(Bool(false), "görsel yok") }
        #expect(image.location?.path == [.key("payload"), .key("item"), .key("content"), .index(1)])
    }

    @Test func commandCarriesScriptOutputExitCodeAndDuration() throws {
        var rollout = CodexRolloutFixture()
        let call = try #require(rollout.command("cd /work/app && swift test\necho ok", exitCode: 1, output: "\u{1B}[31mred\u{1B}[0m").call)
        #expect(call.category == .command)
        #expect(call.label == "swift test …")
        #expect(call.detail == "cd /work/app && swift test\necho ok")
        #expect(call.output == "red")
        #expect(call.exitCode == 1)
        #expect(call.durationMs == 1_051)
        #expect(call.isError && call.isFinished)
    }

    @Test func parsedCommandsBecomeReadSearchAndList() throws {
        var rollout = CodexRolloutFixture()
        let read = try #require(rollout.command("cat src/a.swift", id: "e1", parsed: #"[{"type":"read","cmd":"cat src/a.swift","name":"a.swift","path":"src/a.swift"}]"#).call)
        #expect(read.category == .read)
        #expect(read.label == "a.swift")
        #expect(read.filePath == "/work/app/src/a.swift")

        let two = try #require(rollout.command("cat a b", id: "e2", parsed: #"[{"type":"read","path":"a.swift"},{"type":"read","path":"b.swift"},{"type":"read","path":"c.swift"}]"#).call)
        #expect(two.label == "a.swift, b.swift +1")
        #expect(two.filePath == nil)

        let search = try #require(rollout.command("rg foo src", id: "e3", parsed: #"[{"type":"search","query":"foo","path":"src"}]"#).call)
        #expect(search.category == .search)
        #expect(search.label == "foo")

        let list = try #require(rollout.command("ls", id: "e4", parsed: #"[{"type":"list_files","path":null}]"#).call)
        #expect(list.category == .listFiles)
        #expect(list.label == "app", "yolsuz listeleme çalışma dizinini adlandırır")

        let mixed = try #require(rollout.command("cat a; rg b", id: "e5", parsed: #"[{"type":"read","path":"a"},{"type":"search","query":"b"}]"#).call)
        #expect(mixed.category == .command)
        #expect(mixed.label == "cat a; rg b")
    }

    @Test func declinedCommandIsAFailureWithoutOutput() throws {
        var rollout = CodexRolloutFixture()
        let call = try #require(rollout.item(#"{"type":"CommandExecution","id":"e1","command":["/bin/zsh","-lc","touch a"],"cwd":"file:///work/app","parsed_cmd":[],"source":"agent","status":"declined"}"#).call)
        #expect(call.isError && call.isFinished)
        #expect(call.output == "Declined")
        #expect(call.exitCode == nil)
    }

    @Test func userShellCommandIsTheUsersRow() {
        var rollout = CodexRolloutFixture()
        let records = rollout.item(#"{"type":"CommandExecution","id":"e1","command":["/bin/zsh","-lc","git status"],"source":"user_shell","status":"completed","aggregated_output":"clean","exit_code":0}"#)
        #expect(records.map(\.role) == [.user])
        #expect(records.parts == [.shellCommand("git status"), .commandOutput(text: "clean", isError: false)])
    }

    @Test func fileChangeCarriesEveryFileWithRealLineNumbers() throws {
        var rollout = CodexRolloutFixture()
        let changes = #"{"/work/app/new.txt":{"type":"add","content":"one\ntwo\n"},"/work/app/old.txt":{"type":"update","unified_diff":"@@ -3,2 +3,3 @@\n ctx\n-gone\n+new\n+more\n","move_path":"/work/app/renamed.txt"},"/work/app/x.txt":{"type":"delete","content":"bye\n"}}"#
        let call = try #require(rollout.item(#"{"type":"FileChange","id":"f1","changes":\#(changes),"status":"completed","stdout":"Success.","stderr":""}"#).call)
        #expect(call.category == .fileChange)
        #expect(call.label == "3 files")
        #expect(call.changes.map(\.kind) == [.added, .renamed, .deleted])
        #expect(call.changes.map(\.additions) == [2, 2, 0])
        #expect(call.changes.map(\.deletions) == [0, 1, 1])
        let renamed = call.changes[1]
        #expect(renamed.path == "/work/app/renamed.txt")
        #expect(renamed.previousPath == "/work/app/old.txt")
        let lines = try #require(renamed.diff?.hunks.first?.lines)
        #expect(lines.map(\.oldLineNumber) == [3, 4, nil, nil])
        #expect(lines.map(\.newLineNumber) == [3, nil, 4, 5])
    }

    @Test func failedFileChangeShowsTheErrorNotADiff() throws {
        var rollout = CodexRolloutFixture()
        let call = try #require(rollout.item(#"{"type":"FileChange","id":"f1","changes":{"/work/app/a.txt":{"type":"add","content":"x"}},"status":"failed","stdout":"","stderr":"patch does not apply"}"#).call)
        #expect(call.isError)
        #expect(call.changes.isEmpty && call.diff == nil)
        #expect(call.label == "a.txt")
        #expect(call.output == "patch does not apply")
    }

    @Test func integrationCallsCarryServerArgumentsAndError() throws {
        var rollout = CodexRolloutFixture()
        let ok = try #require(rollout.item(#"{"type":"McpToolCall","id":"p1","server":"linear","tool":"list_issues","arguments":{"query":"login"},"status":"completed","duration":{"secs":0,"nanos":3000000},"result":{"content":[{"type":"text","text":"2 issues"}],"isError":false}}"#).call)
        #expect(ok.category == .mcp)
        #expect((ok.server, ok.name, ok.label) == ("linear", "list_issues", "login"))
        #expect(ok.output == "2 issues" && ok.durationMs == 3 && !ok.isError)
        let failed = try #require(rollout.item(#"{"type":"McpToolCall","id":"p2","server":"linear","tool":"list_issues","arguments":{},"status":"failed","error":{"message":"needs approval"}}"#).call)
        #expect(failed.isError && failed.output == "needs approval")
    }

    @Test func imagesAndWebSearches() throws {
        var rollout = CodexRolloutFixture()
        let view = try #require(rollout.item(#"{"type":"ImageView","id":"i1","path":"/work/app/shot.png"}"#).call)
        #expect(view.category == .read && view.label == "shot.png")
        #expect(view.images.map(\.candidatePaths) == [["/work/app/shot.png"]])

        let made = try #require(rollout.item(#"{"type":"Extension","kind":"image_gen.generation","id":"g1","status":"completed","revisedPrompt":"A red kite","result":"AAAA","savedPath":"/work/ig_1.png"}"#).call)
        #expect(made.images.first?.candidatePaths == ["/work/ig_1.png"])
        #expect(made.images.first?.location?.path == [.key("payload"), .key("item"), .key("result")])
        #expect(made.label == "A red kite")
        let failed = try #require(rollout.item(#"{"type":"Extension","kind":"image_gen.generation","id":"g2","status":"failed","revisedPrompt":"A red kite","result":""}"#).call)
        #expect(failed.isError && failed.images.isEmpty && failed.output == "Image generation failed")

        let hits = (1...7).map { #"{"type":"text_result","title":"Page \#($0)","url":"https://example.com/\#($0)"}"# } + [#"{"title":"no link"}"#]
        let search = try #require(rollout.item(#"{"type":"Extension","kind":"web.search","id":"w1","query":"swift pty …","action":{"type":"search","query":null,"queries":["swift pty","pty resize"]},"results":[\#(hits.joined(separator: ","))]}"#).call)
        #expect(search.category == .webSearch)
        #expect(search.label == "swift pty, pty resize")
        #expect(search.webHits.count == 5)
        let page = try #require(rollout.item(#"{"type":"Extension","kind":"web.search","id":"w2","query":"q","action":{"type":"openPage","url":"https://example.com/a"},"results":[]}"#).call)
        #expect(page.category == .webFetch && page.label == "https://example.com/a")
    }

    @Test func reasoningPlanAndReview() {
        var rollout = CodexRolloutFixture()
        #expect(rollout.item(#"{"type":"Reasoning","id":"r0","summary_text":[],"raw_content":[]}"#).isEmpty)
        let thought = rollout.item(#"{"type":"Reasoning","id":"r1","summary_text":["Compare","Decide"],"raw_content":[]}"#)
        guard case .reasoning(let reasoning)? = thought.parts.first else { return #expect(Bool(false), "düşünce yok") }
        #expect(reasoning.text == "Compare\n\nDecide")
        #expect(reasoning.endedAt?.timeIntervalSince(reasoning.startedAt ?? .distantPast) == 12)

        #expect(rollout.item(##"{"type":"Plan","id":"p1","text":"# Rename\n\n- Move\n"}"##).parts == [.text("# Rename\n\n- Move")])
        let review = rollout.item(#"{"type":"ExitedReviewMode","id":"v1","review_output":{"overall_explanation":"One bug.","findings":[{"title":"Off by one","body":"Use <","code_location":{"absolute_file_path":"/work/a.swift","line_range":{"start":4,"end":5}}}]}}"#)
        #expect(review.parts == [.text("One bug.\n\n- **Off by one** — `/work/a.swift:4`\n  Use <")])
    }

    @Test func asyncQuestionReplyReadsAsAnAnswer() {
        var rollout = CodexRolloutFixture()
        let reply = #"<send_user_message_question_reply>[{"answer":"Red","question":"Which color?","questionItemId":"x"}]</send_user_message_question_reply>"#
        let user = rollout.item(#"{"type":"UserMessage","id":"u1","content":[{"type":"text","text":\#(CodexRolloutFixture.quoted(reply))}]}"#)
        #expect(user.parts == [.text("> Which color?\n\nRed")])
    }

    @Test func updatePlanBecomesATaskList() {
        var rollout = CodexRolloutFixture()
        let arguments = CodexRolloutFixture.quoted(#"{"explanation":"Two steps","plan":[{"step":"Read","status":"completed"},{"step":"Fix","status":"in_progress"}]}"#)
        let records = rollout.response(#"{"type":"function_call","id":"fc","call_id":"c1","name":"update_plan","arguments":\#(arguments)}"#)
        guard case let .taskList(list, callID)? = records.parts.first else { return #expect(Bool(false), "liste yok") }
        #expect(callID == "c1")
        #expect(list.items.map(\.status) == [.completed, .inProgress])
        #expect(list.explanation == "Two steps")
    }

    // MARK: - Alt ajanlar

    @Test func subagentCardStartsFinishesAndRevives() {
        var rollout = CodexRolloutFixture()
        let child = CodexRolloutFixture.child
        func activity(_ kind: String) -> String {
            let model = kind == "started" ? "\"gpt-6-astra\"" : "null"
            return #"{"type":"SubAgentActivity","id":"c-\#(kind)","kind":"\#(kind)","agent_thread_id":"\#(child)","agent_path":"/root/shader","model":\#(model)}"#
        }
        let started = rollout.item(activity("started"))
        #expect(started.parts == [.agentUse(TerminalChatAgentRun(
            toolUseID: child, agentID: child, description: "shader", model: "gpt-6-astra", status: .background
        ))])
        #expect(rollout.item(activity("interacted")).isEmpty, "çalışan ajana mesaj kartı değiştirmez")
        #expect(rollout.item(activity("completed")).parts == [.taskUpdate(TerminalChatTaskUpdate(
            taskID: child, toolUseID: child, outcome: .completed
        ))])
        let report = rollout.response(#"{"type":"agent_message","id":"a1","author":"/root/shader","recipient":"/root","content":[{"type":"input_text","text":"Message Type: FINAL_ANSWER\nTask name: /root\nSender: /root/shader\nPayload:\nShader is ready."}]}"#)
        #expect(report.parts == [.taskUpdate(TerminalChatTaskUpdate(
            taskID: child, toolUseID: child, outcome: nil, report: "Shader is ready."
        ))])
        #expect(rollout.response(#"{"type":"agent_message","id":"a2","author":"/root/shader","recipient":"/root","content":[{"type":"input_text","text":"Message Type: MESSAGE\nPayload:\n"},{"type":"encrypted_content","text":"gAAAA"}]}"#).isEmpty)
        guard case .agentUse(let revived)? = rollout.item(activity("interacted")).parts.first else {
            return #expect(Bool(false), "yeniden çalışmadı")
        }
        #expect(revived.status == .background && revived.model == "gpt-6-astra")
    }

    @Test func reportCompletesTheAgentInVersionsWithoutACompletionItem() {
        var rollout = CodexRolloutFixture()
        _ = rollout.item(#"{"type":"SubAgentActivity","id":"c1","kind":"started","agent_thread_id":"\#(CodexRolloutFixture.child)","agent_path":"/root/a/b"}"#)
        let report = rollout.response(#"{"type":"agent_message","author":"/root/a/b","content":[{"type":"input_text","text":"Message Type: FINAL_ANSWER\nPayload:\nOK"}]}"#)
        guard case .taskUpdate(let update)? = report.parts.first else { return #expect(Bool(false)) }
        #expect(update.outcome == .completed)
    }

    @Test func copiedParentHistoryOfAForkedChildIsHidden() {
        var rollout = CodexRolloutFixture(metadata: #","subagent_history_start_ordinal":4"#)
        _ = rollout.add(type: "session_meta", payload: #"{"id":"parent","cwd":"/elsewhere","history_mode":"legacy"}"#)
        #expect(rollout.exec(#"text(await tools.exec_command({cmd:"ls"}))"#).isEmpty)
        #expect(rollout.event(#"{"type":"turn_aborted","turn_id":"T0","reason":"interrupted"}"#).isEmpty)
        #expect(rollout.start().parts == [.turn(.started), .contextWindow(258_400)])
        #expect(rollout.item(#"{"type":"AgentMessage","id":"m1","content":[{"type":"Text","text":"Child"}]}"#).parts == [.text("Child")])
        #expect(rollout.decoder.cwd == "/work/app", "ilk başlık geçerlidir")
    }
}
