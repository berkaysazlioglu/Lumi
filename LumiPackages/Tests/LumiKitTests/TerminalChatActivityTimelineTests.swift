import Foundation
import XCTest
@testable import LumiKit

/// Karar 196: ajan kartı, arka plan görevleri, komut / çıktı / sıkıştırma
/// satırları, model adı ve skill listesi — kayıtlardan chat görünümüne.
final class TerminalChatActivityTimelineTests: XCTestCase {
    private func record(_ id: String, _ role: TerminalTranscriptRecord.Role, _ parts: [TerminalTranscriptRecord.Part],
                        at seconds: Double? = nil, model: String? = nil) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(
            id: id, role: role, timestamp: seconds.map(Date.init(timeIntervalSince1970:)), parts: parts, model: model
        )
    }

    private func agent(_ id: String, _ description: String = "Görev") -> TerminalTranscriptRecord.Part {
        .agentUse(TerminalChatAgentRun(toolUseID: id, description: description, agentType: "general-purpose", prompt: "p"))
    }

    private func bash(_ id: String, label: String = "swift build") -> TerminalTranscriptRecord.Part {
        .toolUse(TerminalChatToolCall(id: id, name: "Bash", label: label, detail: label))
    }

    // MARK: - Ajan

    func testForegroundAgentGetsItsOwnCardAndItsResult() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            record("a1", .assistant, [bash("t1"), agent("ag1"), bash("t2")]),
            record("r1", .user, [.toolResult(TerminalChatToolResult(
                toolUseID: "ag1", output: "ham çıktı",
                agent: .init(agentID: "x1", isLaunch: false, report: "## Rapor", toolUses: 3, tokens: 1200, durationMs: 9000)
            ))]),
        ])
        XCTAssertEqual(snapshot.entries.map(\.kind), [.tools, .agent, .tools], "ajan araç grubunu böler")
        let run = snapshot.entries[1].agent
        XCTAssertEqual(snapshot.entries[1].id, "agent:ag1")
        XCTAssertEqual(run?.status, .completed)
        XCTAssertEqual(run?.report, "## Rapor")
        XCTAssertEqual(run?.toolUses, 3)
        XCTAssertTrue(snapshot.backgroundTasks.isEmpty)
    }

    func testAgentWithoutResultIsRunningAndFailedResultMarksItFailed() {
        let running = TerminalChatTimeline.snapshot(from: [record("a1", .assistant, [agent("ag1")])])
        XCTAssertEqual(running.entries[0].agent?.status, .running)
        XCTAssertTrue(running.backgroundTasks.isEmpty, "ön plandaki ajan şeride girmez")

        let failed = TerminalChatTimeline.snapshot(from: [
            record("a1", .assistant, [agent("ag1")]),
            record("r1", .user, [.toolResult(TerminalChatToolResult(toolUseID: "ag1", isError: true, output: "kesildi"))]),
        ])
        XCTAssertEqual(failed.entries[0].agent?.status, .failed)
        XCTAssertEqual(failed.entries[0].agent?.report, "kesildi")
    }

    func testBackgroundAgentRunsUntilItsNotificationAndTakesTheHandbackReport() {
        var records = [
            record("a1", .assistant, [agent("ag1", "Toast'ları taşı")]),
            record("r1", .user, [.toolResult(TerminalChatToolResult(
                toolUseID: "ag1", agent: .init(agentID: "task-9", isLaunch: true)
            ))]),
        ]
        var snapshot = TerminalChatTimeline.snapshot(from: records)
        XCTAssertEqual(snapshot.entries[0].agent?.status, .background)
        XCTAssertEqual(snapshot.backgroundTasks, [
            TerminalChatBackgroundTask(id: "ag1", kind: .agent, title: "Toast'ları taşı", entryID: "agent:ag1"),
        ])

        records.append(record("h1", .user, [.taskUpdate(TerminalChatTaskUpdate(taskID: "task-9", report: "## Bitti"))]))
        records.append(record("n1", .user, [.taskUpdate(TerminalChatTaskUpdate(
            taskID: "task-9", toolUseID: "ag1", outcome: .completed, toolUses: 26, tokens: 121_625, durationMs: 411_456
        ))]))
        snapshot = TerminalChatTimeline.snapshot(from: records)
        let run = snapshot.entries[0].agent
        XCTAssertEqual(snapshot.entries.count, 1, "bildirim ve rapor satır üretmez")
        XCTAssertEqual(run?.status, .completed)
        XCTAssertEqual(run?.report, "## Bitti", "rapor yalnız teslim kaydında gelir; bildirim onu silmez")
        XCTAssertEqual(run?.toolUses, 26)
        XCTAssertTrue(snapshot.backgroundTasks.isEmpty)
    }

    // MARK: - Arka plan shell'i

    func testBackgroundShellIsListedUntilNotifiedOrStopped() {
        let launched: [TerminalTranscriptRecord] = [
            record("a1", .assistant, [bash("t1", label: "swift test"), bash("t2", label: "sleep 100")]),
            record("r1", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t1", output: "bg", backgroundTaskID: "b1"))]),
            record("r2", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t2", output: "bg", backgroundTaskID: "b2"))]),
        ]
        var snapshot = TerminalChatTimeline.snapshot(from: launched)
        XCTAssertEqual(snapshot.entries[0].tools.map(\.shell?.status), [.running, .running])
        XCTAssertEqual(snapshot.entries[0].tools.map(\.output), ["bg", "bg"])
        XCTAssertEqual(snapshot.backgroundTasks.map(\.title), ["swift test", "sleep 100"])
        XCTAssertEqual(snapshot.backgroundTasks.map(\.entryID), ["tools:a1", "tools:a1"])

        snapshot = TerminalChatTimeline.snapshot(from: launched + [
            record("n1", .user, [.taskUpdate(TerminalChatTaskUpdate(
                taskID: "b1", toolUseID: "t1", outcome: .failed, summary: "exit code 1"
            ))]),
            // `TaskStop` yalnız görev kimliğini bilir.
            record("k1", .user, [.taskUpdate(TerminalChatTaskUpdate(taskID: "b2", outcome: .stopped))]),
        ])
        XCTAssertEqual(snapshot.entries[0].tools.map(\.shell?.status), [.failed, .stopped])
        XCTAssertEqual(snapshot.entries[0].tools[0].shell?.summary, "exit code 1")
        XCTAssertTrue(snapshot.backgroundTasks.isEmpty)
    }

    func testTasksStartedBeforeTheTerminalWasBornAreStopped() {
        let records = [
            record("a1", .assistant, [agent("ag-old")], at: 100),
            record("r1", .user, [.toolResult(TerminalChatToolResult(toolUseID: "ag-old", agent: .init(agentID: "o", isLaunch: true)))], at: 101),
            record("a2", .assistant, [bash("t-old")], at: 110),
            record("r2", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t-old", backgroundTaskID: "bo"))], at: 111),
            record("u1", .user, [.text("devam")], at: 500),
            record("a3", .assistant, [agent("ag-new")], at: 600),
            record("r3", .user, [.toolResult(TerminalChatToolResult(toolUseID: "ag-new", agent: .init(agentID: "n", isLaunch: true)))], at: 601),
        ]
        let snapshot = TerminalChatTimeline.snapshot(from: records, liveSince: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(snapshot.entries[0].agent?.status, .stopped)
        XCTAssertEqual(snapshot.entries[1].tools[0].shell?.status, .stopped)
        XCTAssertEqual(snapshot.backgroundTasks.map(\.id), ["ag-new"])
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).backgroundTasks.count, 3, "sınır yoksa hepsi koşuyor sayılır")
    }

    // MARK: - Komutlar ve sıkıştırma

    func testCommandItsOutputAndCompactionBecomeTheirOwnRows() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            record("c1", .user, [.command(name: "model", args: "opus")]),
            record("o1", .user, [.commandOutput(text: "Set model to `Opus 5.5` and saved as your default", isError: false)]),
            record("c2", .user, [.command(name: "figma:figma-use", args: "")]),
            // Claude Code'un yazdığı sıra: sınır, özet, SONRA `/compact` zarfı.
            record("b1", .system, [.compaction(TerminalChatCompaction(trigger: .manual, preTokens: 300_000, postTokens: 20_000))]),
            record("s1", .user, [.compactSummary("1. Özet")]),
            record("c3", .user, [.command(name: "compact", args: "")]),
        ])
        XCTAssertEqual(snapshot.entries.map(\.kind), [.command, .notice, .command, .command, .compaction])
        XCTAssertEqual(snapshot.entries.map(\.text), [
            "/model opus", "Set model to `Opus 5.5` and saved as your default", "/figma-use", "/compact", "1. Özet",
        ])
        XCTAssertEqual(snapshot.entries[0].author, .user)
        XCTAssertEqual(snapshot.entries[4].id, "compact:b1")
        XCTAssertEqual(snapshot.entries[4].compaction, TerminalChatCompaction(
            trigger: .manual, preTokens: 300_000, postTokens: 20_000, summary: "1. Özet"
        ))
    }

    func testSummaryArrivingBeforeItsBoundaryStillMakesOneRow() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            record("s1", .user, [.compactSummary("özet")]),
            record("b1", .system, [.compaction(TerminalChatCompaction(trigger: .automatic, preTokens: 9, postTokens: 1))]),
            record("b2", .system, [.compaction(TerminalChatCompaction(trigger: .manual))]),
        ])
        XCTAssertEqual(snapshot.entries.map(\.kind), [.compaction, .compaction])
        XCTAssertEqual(snapshot.entries[0].compaction, TerminalChatCompaction(
            trigger: .automatic, preTokens: 9, postTokens: 1, summary: "özet"
        ))
        XCTAssertNil(snapshot.entries[1].compaction?.summary)
    }

    func testOnlyMessageBubblesAreSearched() {
        let entries = TerminalChatTimeline.entries(from: [
            record("u1", .user, [.text("model konusu")]),
            record("c1", .user, [.command(name: "model", args: "")]),
            record("o1", .user, [.commandOutput(text: "Set model to x", isError: false)]),
        ])
        XCTAssertEqual(TerminalChatSearchQuery(text: "model").matchIndices(in: entries), [0])
    }

    // MARK: - Model ve skill'ler

    func testModelNameFollowsAssistantRecordsAndModelCommandOutput() {
        var records = [record("a1", .assistant, [.text("x")], model: "claude-fable-5-2")]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).modelName, "Fable 5.2")
        records.append(record("o1", .user, [.commandOutput(text: "Set model to `Opus 5.5` and saved", isError: false)]))
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).modelName, "Opus 5.5")
        records.append(record("a2", .assistant, [.text("y")], model: "<synthetic>"))
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).modelName, "Opus 5.5", "sentetik kayıt model değildir")
        XCTAssertNil(TerminalChatTimeline.snapshot(from: []).modelName)
    }

    /// Karar 209: effort asistan kaydından ya da `/effort` çıktısından okunur.
    func testEffortFollowsAssistantRecordsAndEffortCommandOutput() {
        var records = [TerminalTranscriptRecord(
            id: "a1", role: .assistant, timestamp: nil, parts: [.text("x")], model: "claude-opus-5-6", effort: .high
        )]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).effort, .high)
        records.append(record("a2", .assistant, [.text("y")]))
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).effort, .high, "alanı olmayan kayıt seviyeyi silmez")
        records.append(record("o1", .user, [
            .commandOutput(text: "Set effort level to xhigh (saved as your default for new sessions)", isError: false),
        ]))
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).effort, .xhigh)
        XCTAssertNil(TerminalChatTimeline.snapshot(from: []).effort)
        XCTAssertNil(ClaudeEffortLevel.announced(in: "Set effort level to auto"))
        XCTAssertNil(ClaudeEffortLevel.announced(in: "Set model to Opus 5.6"))
    }

    func testModelDisplayNames() {
        XCTAssertEqual(ClaudeModelName.displayName("claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(ClaudeModelName.displayName("claude-3-5-sonnet-20241022"), "Sonnet 3.5")
        XCTAssertEqual(ClaudeModelName.displayName("claude-opus-4-1-20250805[1m]"), "Opus 4.1")
        XCTAssertEqual(ClaudeModelName.displayName("deepseek-chat"), "deepseek-chat")
        XCTAssertNil(ClaudeModelName.displayName(""))
        XCTAssertEqual(ClaudeModelName.announcedName(in: "Set model to Sonnet 5.5 (1M context) and saved"), "Sonnet 5.5")
        XCTAssertNil(ClaudeModelName.announcedName(in: "Compacted"))
    }

    func testSkillListingsMerge() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            record("s1", .system, [.skills([.init(name: "a", summary: "A"), .init(name: "b", summary: "B")], isInitial: true)]),
            record("s2", .system, [.skills([.init(name: "b", summary: "B2"), .init(name: "c", summary: "C")], isInitial: false)]),
        ])
        XCTAssertEqual(snapshot.skills.map(\.name), ["a", "b", "c"])
        XCTAssertTrue(snapshot.entries.isEmpty)
    }

    // MARK: - Slash kataloğu ve biçimler

    func testSlashMenuMatchingAndTerminalScreens() {
        let catalog = TerminalChatSlashCommands.catalog(skills: [
            .init(name: "codex:rescue", summary: "Delegate"), .init(name: "compact", summary: "çakışan skill"),
        ])
        XCTAssertEqual(catalog.filter { $0.name == "compact" }.count, 1, "yerleşik komut ezilmez")
        XCTAssertNil(TerminalChatSlashCommands.matches(draft: "merhaba", in: catalog))
        XCTAssertNil(TerminalChatSlashCommands.matches(draft: "/model opus", in: catalog), "ad yazımı boşlukta biter")
        XCTAssertEqual(TerminalChatSlashCommands.matches(draft: "/", in: catalog)?.count, catalog.count)
        XCTAssertEqual(TerminalChatSlashCommands.matches(draft: "/co", in: catalog)?.map(\.name), ["compact", "context", "cost", "config", "codex:rescue"])
        XCTAssertEqual(TerminalChatSlashCommands.matches(draft: "/resc", in: catalog)?.map(\.name), ["codex:rescue"])
        XCTAssertEqual(TerminalChatSlashCommands.matches(draft: "/zzz", in: catalog), [])

        XCTAssertTrue(TerminalChatSlashCommands.opensTerminalScreen("/model"))
        XCTAssertFalse(TerminalChatSlashCommands.opensTerminalScreen("/model opus"))
        XCTAssertTrue(TerminalChatSlashCommands.opensTerminalScreen("/effort"))
        XCTAssertFalse(TerminalChatSlashCommands.opensTerminalScreen("/effort high"))
        XCTAssertTrue(TerminalChatSlashCommands.opensTerminalScreen(" /config "))
        XCTAssertFalse(TerminalChatSlashCommands.opensTerminalScreen("/compact kısa tut"))
        XCTAssertFalse(TerminalChatSlashCommands.opensTerminalScreen("/codex:rescue"))
        XCTAssertFalse(TerminalChatSlashCommands.opensTerminalScreen("merhaba /config"))
        XCTAssertTrue(catalog.first { $0.name == "add-dir" }?.requiresArgument == true)
        XCTAssertFalse(catalog.first { $0.name == "compact" }?.requiresArgument == true)
    }

    func testFormats() {
        XCTAssertEqual(TerminalChatFormat.tokens(950), "950")
        XCTAssertEqual(TerminalChatFormat.tokens(22_140), "22k")
        XCTAssertEqual(TerminalChatFormat.tokens(1_500), "1.5k")
        XCTAssertEqual(TerminalChatFormat.tokens(328_854), "329k")
        XCTAssertEqual(TerminalChatFormat.tokens(1_250_000), "1.3M")
        XCTAssertEqual(TerminalChatFormat.duration(milliseconds: 411_456), "6m 51s")
        XCTAssertEqual(TerminalChatFormat.duration(milliseconds: 42_000), "42s")
        XCTAssertEqual(TerminalChatFormat.duration(milliseconds: 3_700_000), "1h 1m")
        XCTAssertEqual(
            TerminalChatFormat.agentStats(TerminalChatAgentRun(toolUseID: "t", description: "d", toolUses: 1, tokens: 121_625, durationMs: 411_456)),
            "1 tool use · 122k tokens · 6m 51s"
        )
        XCTAssertEqual(
            TerminalChatFormat.compactionTitle(TerminalChatCompaction(trigger: .manual, preTokens: 328_854, postTokens: 21_027)),
            "Conversation compacted · 329k → 21k tokens"
        )
        XCTAssertEqual(TerminalChatFormat.compactionTitle(TerminalChatCompaction(trigger: .automatic)), "Conversation auto-compacted")
    }
}
