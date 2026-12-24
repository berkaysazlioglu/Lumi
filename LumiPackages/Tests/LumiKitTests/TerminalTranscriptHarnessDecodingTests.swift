import Foundation
import XCTest
@testable import LumiKit

/// Karar 196: harness kayıtlarının terminal chat'indeki karşılığı — komut
/// çıktısı, alt ajan, arka plan görevi, sıkıştırma, skill listesi.
final class TerminalTranscriptHarnessDecodingTests: XCTestCase {
    private let line = TranscriptLineLocation(transcriptPath: "/t/s.jsonl", sessionID: "sid", offset: 0, length: 1)

    private func decode(_ json: String) throws -> TerminalTranscriptRecord? {
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let record = try XCTUnwrap(object as? [String: Any])
        return TerminalTranscriptRecordDecoder.decode(record, index: 0, line: line, fallbackCwd: "/repo")
    }

    // MARK: - Komut çıktısı

    func testLocalCommandOutputIsANoticeWithoutANSI() throws {
        let stdout = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"o1","message":{"content":"<local-command-stdout>\u001b[2mSet model to `Opus 5.5`\u001b[22m and saved</local-command-stdout>"}}
        """#))
        XCTAssertEqual(stdout.parts, [.commandOutput(text: "Set model to `Opus 5.5` and saved", isError: false)])
        let stderr = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"o2","message":{"content":"<local-command-stderr>Not enough messages to compact.</local-command-stderr>"}}
        """#))
        XCTAssertEqual(stderr.parts, [.commandOutput(text: "Not enough messages to compact.", isError: true)])
        XCTAssertNil(try decode(#"{"type":"user","uuid":"o3","message":{"content":"<local-command-stdout></local-command-stdout>"}}"#))
    }

    /// Karar 212: Claude Code yerel komutların çoğunu `system / local_command`
    /// kaydı olarak yazar; chat onları da gösterir.
    func testLocalCommandsWrittenAsSystemRecordsAreShown() throws {
        let command = try XCTUnwrap(decode(#"""
        {"type":"system","subtype":"local_command","uuid":"s1","parentUuid":"p0","isMeta":false,
         "content":"<command-name>/rename</command-name>\n<command-message>rename</command-message>\n<command-args>yeni ad</command-args>"}
        """#))
        XCTAssertEqual(command.parts, [.command(name: "rename", args: "yeni ad")])
        XCTAssertEqual(command.role, .user)
        XCTAssertEqual(command.parentID, "p0", "komut da geri sarılmış konuşmayı sürdürebilir")
        let output = try XCTUnwrap(decode(#"""
        {"type":"system","subtype":"local_command","uuid":"s2","parentUuid":"s1",
         "content":"<local-command-stdout>Session renamed to: \u001b[1myeni ad\u001b[22m</local-command-stdout>"}
        """#))
        XCTAssertEqual(output.parts, [.commandOutput(text: "Session renamed to: yeni ad", isError: false)])
        XCTAssertNil(output.parentID)
        XCTAssertNil(try decode(#"{"type":"system","subtype":"local_command","uuid":"s3","content":"<local-command-stdout></local-command-stdout>"}"#))
        XCTAssertNil(try decode(#"{"type":"system","subtype":"turn_duration","uuid":"s4","content":"<command-name>/x</command-name>"}"#))
    }

    /// `/context`: terminal ızgarası yerine markdown tabloları; uzun listeler
    /// ayrılır, ızgaranın altındaki öneriler özete eklenir.
    func testContextCommandBecomesOneReportCard() throws {
        let records = try [
            #"{"type":"system","subtype":"local_command","uuid":"c1","parentUuid":"p0","content":"<command-name>/context</command-name>\n<command-args></command-args>"}"#,
            #"{"type":"system","subtype":"local_command","uuid":"c2","parentUuid":"c1","content":"<local-command-stdout> \u001b[1mContext usage\u001b[22m\n⛁ ⛁ ⛶   Opus 5.6\n\n \u001b[1mSuggestions\u001b[22m\n ⚠\ufe0f Bash results using 310k tokens (31%) → save ~155k\n   Pipe output through head.\n\n ℹ Auto-compact is off\n   Turn it on in /config.</local-command-stdout>"}"#,
            ###"{"type":"user","isMeta":true,"uuid":"c3","parentUuid":"c2","message":{"role":"user","content":"## Context Usage\n\n**Tokens:** 10k / 1m (1%)\n\n### Estimated usage by category\n\n| Category | Tokens |\n|---|---|\n| Skills | 10k |\n\n### MCP Tools\n\n| Tool | Tokens |\n|---|---|\n| a__b | 2k |\n\n### Skills\n\n| Skill | Tokens |\n|---|---|\n| x | 1 |\n"}}"###,
        ].map { try XCTUnwrap(decode($0)) }
        let entries = TerminalChatTimeline.entries(from: records)
        XCTAssertEqual(entries.map(\.kind), [.command, .report])
        XCTAssertEqual(entries.first?.text, "/context")
        XCTAssertEqual(entries.last?.id, "c2", "satır yerinde kalır, içeriği değişir")
        let report = try XCTUnwrap(entries.last?.report)
        XCTAssertEqual(report.overview, """
        ## Context Usage

        **Tokens:** 10k / 1m (1%)

        ### Estimated usage by category

        | Category | Tokens |
        |---|---|
        | Skills | 10k |

        ### Suggestions

        - **Bash results using 310k tokens (31%) → save ~155k**\("  ")
          Pipe output through head.
        - **Auto-compact is off**\("  ")
          Turn it on in /config.
        """)
        XCTAssertTrue(report.details.hasPrefix("### MCP Tools"))
        XCTAssertTrue(report.details.hasSuffix("| x | 1 |"))

        // Döküm gelmezse terminal çıktısı kalır; öneri ve bölüm yoksa özet yeter.
        XCTAssertEqual(TerminalChatTimeline.entries(from: Array(records.prefix(2))).map(\.kind), [.command, .notice])
        XCTAssertEqual(TerminalChatTimeline.entries(from: [records[2]]).map(\.kind), [.report])
        XCTAssertEqual(TerminalChatReport(markdown: "## Context Usage\n\nx\n"), TerminalChatReport(overview: "## Context Usage\n\nx"))
        // Diğer `isMeta` kayıtları gizli kalır.
        XCTAssertNil(try decode(#"{"type":"user","isMeta":true,"uuid":"m","message":{"content":"<system-reminder>x</system-reminder>"}}"#))
    }

    func testBashModeCommandAndItsOutput() throws {
        let input = try XCTUnwrap(decode(#"{"type":"user","uuid":"b1","message":{"content":"<bash-input>git status</bash-input>"}}"#))
        XCTAssertEqual(input.parts, [.shellCommand("git status")])
        let output = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"b2","message":{"content":"<bash-stdout>On branch main</bash-stdout><bash-stderr></bash-stderr>"}}
        """#))
        XCTAssertEqual(output.parts, [.commandOutput(text: "On branch main", isError: false)])
        let failure = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"b3","message":{"content":"<bash-stdout></bash-stdout><bash-stderr>fatal: not a git repository</bash-stderr>"}}
        """#))
        XCTAssertEqual(failure.parts, [.commandOutput(text: "fatal: not a git repository", isError: true)])
        XCTAssertNil(try decode(#"{"type":"user","uuid":"b4","message":{"content":"<bash-stdout></bash-stdout><bash-stderr></bash-stderr>"}}"#))
        let entries = TerminalChatTimeline.entries(from: [input, output])
        XCTAssertEqual(entries.map(\.kind), [.command, .notice])
        XCTAssertEqual(entries.first?.text, "! git status")
    }

    // MARK: - Alt ajan

    func testAgentToolUseBecomesAnAgentRun() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"assistant","uuid":"a1","message":{"model":"claude-fable-5-2","content":[
          {"type":"tool_use","id":"toolu_a","name":"Agent","input":{"description":"Toast'ları taşı","subagent_type":"general-purpose","model":"opus","prompt":"Repoda çalış"}}]}}
        """#))
        XCTAssertEqual(record.model, "claude-fable-5-2")
        XCTAssertEqual(record.parts, [.agentUse(TerminalChatAgentRun(
            toolUseID: "toolu_a", description: "Toast'ları taşı", agentType: "general-purpose",
            model: "opus", prompt: "Repoda çalış"
        ))])
    }

    func testAssistantRecordCarriesItsEffortLevel() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"assistant","uuid":"a1","effort":"xhigh","message":{"model":"claude-opus-5-6","content":[{"type":"text","text":"x"}]}}
        """#))
        XCTAssertEqual(record.effort, .xhigh)
        let unknown = try XCTUnwrap(decode(#"""
        {"type":"assistant","uuid":"a2","effort":"turbo","message":{"content":[{"type":"text","text":"x"}]}}
        """#))
        XCTAssertNil(unknown.effort, "tanınmayan seviye yok sayılır")
    }

    func testBackgroundAgentLaunchAndFinishedForegroundAgentResults() throws {
        let launch = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"r1","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_a","content":[{"type":"text","text":"Async agent launched"}]}]},
         "toolUseResult":{"isAsync":true,"status":"async_launched","agentId":"ab3e","description":"x"}}
        """#))
        guard case .toolResult(let launched) = launch.parts.first else { return XCTFail("araç sonucu bekleniyordu") }
        XCTAssertEqual(launched.agent, TerminalChatToolResult.AgentOutcome(agentID: "ab3e", isLaunch: true))

        let done = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"r2","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_b","content":[{"type":"text","text":"delivered"}]}]},
         "toolUseResult":{"status":"completed","agentId":"aab7","totalToolUseCount":4,"totalTokens":9000,"totalDurationMs":42000,
           "handbackReport":{"text":"## Rapor"},"content":[{"type":"text","text":"This agent's report was delivered to you as a message from x"}]}}
        """#))
        guard case .toolResult(let finished) = done.parts.first else { return XCTFail("araç sonucu bekleniyordu") }
        XCTAssertEqual(finished.agent, TerminalChatToolResult.AgentOutcome(
            agentID: "aab7", isLaunch: false, report: "## Rapor", toolUses: 4, tokens: 9000, durationMs: 42000
        ))
    }

    func testHandbackReportIsATaskUpdateEvenThoughTheRecordIsMeta() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"h1","isMeta":true,"message":{"content":"Another Claude session sent a message:"},
         "origin":{"kind":"peer","handback":true,"senderTaskId":"ab3e","handbackReportText":"## Karar 188\n\nBitti."}}
        """#))
        XCTAssertEqual(record.parts, [.taskUpdate(TerminalChatTaskUpdate(taskID: "ab3e", report: "## Karar 188\n\nBitti."))])
    }

    // MARK: - Arka plan görevleri

    func testBackgroundShellLaunchCarriesItsTaskID() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"b1","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_s","content":"Command running in background with ID: bjo9","is_error":false}]},
         "toolUseResult":{"stdout":"","stderr":"","backgroundTaskId":"bjo9"}}
        """#))
        guard case .toolResult(let result) = record.parts.first else { return XCTFail("araç sonucu bekleniyordu") }
        XCTAssertEqual(result.backgroundTaskID, "bjo9")
        XCTAssertEqual(result.output, "Command running in background with ID: bjo9")
        XCTAssertNil(result.agent)
    }

    func testTaskNotificationInBothShapesAndTaskStop() throws {
        let turn = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"n1","message":{"content":"<task-notification>\n<task-id>bi7w</task-id>\n<tool-use-id>toolu_s</tool-use-id>\n<status>completed</status>\n<summary>Background command \"build\" completed (exit code 0)</summary>\n</task-notification>"}}
        """#))
        XCTAssertEqual(turn.parts, [.taskUpdate(TerminalChatTaskUpdate(
            taskID: "bi7w", toolUseID: "toolu_s", outcome: .completed,
            summary: #"Background command "build" completed (exit code 0)"#
        ))])

        let attachment = try XCTUnwrap(decode(#"""
        {"type":"attachment","uuid":"n2","attachment":{"type":"queued_command","commandMode":"task-notification",
          "prompt":"<task-notification>\n<task-id>ab3e</task-id>\n<tool-use-id>toolu_a</tool-use-id>\n<status>failed</status>\n<summary>Agent \"x\" failed</summary>\n<result>Derleme kırık</result>\n</task-notification>",
          "usage":{"totalTokens":121625,"toolUses":26,"durationMs":411456}}}
        """#))
        XCTAssertEqual(attachment.parts, [.taskUpdate(TerminalChatTaskUpdate(
            taskID: "ab3e", toolUseID: "toolu_a", outcome: .failed, summary: #"Agent "x" failed"#,
            report: "Derleme kırık", toolUses: 26, tokens: 121_625, durationMs: 411_456
        ))])

        let stop = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"k1","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_k","content":"{\"message\":\"Successfully stopped task: b8jp\"}"}]},
         "toolUseResult":{"message":"Successfully stopped task: b8jp","task_id":"b8jp","task_type":"local_bash","command":"sleep 100"}}
        """#))
        XCTAssertEqual(stop.parts.last, .taskUpdate(TerminalChatTaskUpdate(taskID: "b8jp", outcome: .stopped)))
    }

    // MARK: - Sıkıştırma

    func testCompactBoundarySummaryAndRepeatedStdout() throws {
        let boundary = try XCTUnwrap(decode(#"""
        {"type":"system","subtype":"compact_boundary","uuid":"c1","content":"Conversation compacted",
         "compactMetadata":{"trigger":"manual","preTokens":328854,"postTokens":21027}}
        """#))
        XCTAssertEqual(boundary.role, .system)
        XCTAssertEqual(boundary.parts, [.compaction(TerminalChatCompaction(trigger: .manual, preTokens: 328_854, postTokens: 21_027))])

        let summary = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"c2","isCompactSummary":true,"message":{"content":"This session is being continued from a previous conversation.\n\n<system-reminder>\n<tools-used-before-summary>Bash</tools-used-before-summary>\n</system-reminder>\nSummary:\n1. Primary Request: toast'lar sağ üste"}}
        """#))
        XCTAssertEqual(summary.parts, [.compactSummary("1. Primary Request: toast'lar sağ üste")])

        XCTAssertNil(try decode(#"""
        {"type":"user","uuid":"c3","repeatsCompactSummary":true,"message":{"content":"<local-command-stdout>Compacted (ctrl+o to see full summary)</local-command-stdout>"}}
        """#), "özeti yineleyen stdout ayrıca gösterilmez")
        XCTAssertNil(try decode(#"{"type":"system","subtype":"turn_duration","uuid":"t1","durationMs":5}"#))
    }

    // MARK: - Skill listesi

    func testSkillListingKeepsNamesWithColonsAndTheirSummaries() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"attachment","uuid":"s1","attachment":{"type":"skill_listing","isInitial":true,
          "names":["ui-lab","codex:rescue","no-summary"],
          "content":"- ui-lab: Spins up a design lab: several takes\n- codex:rescue: Delegate work to Codex"}}
        """#))
        XCTAssertEqual(record.role, .system)
        XCTAssertEqual(record.parts, [.skills([
            TerminalChatSkill(name: "ui-lab", summary: "Spins up a design lab: several takes"),
            TerminalChatSkill(name: "codex:rescue", summary: "Delegate work to Codex"),
            TerminalChatSkill(name: "no-summary", summary: ""),
        ], isInitial: true)])
    }

    // MARK: - Metin yardımcıları

    func testToolDetailAndTextHelpers() {
        let bash = TerminalChatToolSummary.call(id: "1", name: "Bash", input: ["command": "swift build\n  --verbose"])
        XCTAssertEqual(bash.detail, "swift build\n  --verbose", "açılan satır komutun tamamını gösterir")
        XCTAssertEqual(TerminalChatToolSummary.call(id: "2", name: "Read", input: ["file_path": "/tmp/a.swift"]).detail, "/tmp/a.swift")
        XCTAssertEqual(
            TerminalChatToolSummary.call(id: "3", name: "TaskStop", input: ["task_id": "b1", "force": true, "nested": ["x": 1]]).detail,
            "force: 1\ntask_id: b1"
        )
        XCTAssertEqual(TerminalChatText.strippingANSI("\u{1B}[1;32mok\u{1B}[0m \u{1B}]8;;http://x\u{07}link"), "ok link")
        XCTAssertEqual(TerminalChatText.clipped("abcdef", limit: 4), "abcd\n… (2 more characters)")
        XCTAssertEqual(TerminalChatText.clipped("abc", limit: 4), "abc")
    }
}
