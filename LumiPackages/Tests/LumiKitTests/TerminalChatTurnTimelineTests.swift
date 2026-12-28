import Foundation
import XCTest
@testable import LumiKit

/// Karar 214: turlar — kim açar, kim kapatır, hangi satır hangi turundur.
final class TerminalChatTurnTimelineTests: XCTestCase {
    typealias Record = TerminalTranscriptRecord

    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    private func user(_ id: String, _ text: String = "soru", at seconds: Double, isSteer: Bool = false) -> Record {
        Record(id: id, role: .user, timestamp: date(seconds), parts: [.text(text)], isSteer: isSteer)
    }

    private func assistant(_ id: String, _ parts: Record.Part..., at seconds: Double) -> Record {
        Record(id: id, role: .assistant, timestamp: date(seconds), parts: parts)
    }

    private func result(_ id: String, _ callID: String, at seconds: Double, isError: Bool = false) -> Record {
        Record(id: id, role: .user, timestamp: date(seconds), parts: [
            .toolResult(TerminalChatToolResult(toolUseID: callID, isError: isError, output: "ok")),
        ])
    }

    private func system(_ id: String, _ parts: Record.Part..., at seconds: Double) -> Record {
        Record(id: id, role: .system, timestamp: date(seconds), parts: parts)
    }

    private func call(_ id: String, isFinished: Bool = false) -> Record.Part {
        .toolUse(TerminalChatToolCall(id: id, name: "Bash", label: id, category: .command, isFinished: isFinished))
    }

    private func ended(_ outcome: TerminalChatTurn.Outcome = .completed, _ durationMs: Int? = nil) -> Record.Part {
        .turn(.ended(outcome: outcome, durationMs: durationMs))
    }

    // MARK: - Claude

    func testPromptOpensTheTurnAndItsDurationClosesIt() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 10),
            assistant("a1", call("t1"), at: 12),
            result("r1", "t1", at: 14),
            assistant("a2", .text("bitti"), at: 15),
            system("d1", ended(.completed, 5_200), at: 16),
            user("u2", at: 100),
        ])
        XCTAssertEqual(snapshot.entries.map(\.turnID), ["u1", "u1", "u1", "u2"])
        XCTAssertEqual(snapshot.turns.map(\.id), ["u1", "u2"])
        XCTAssertEqual(snapshot.turns[0].outcome, .completed)
        XCTAssertEqual(snapshot.turns[0].startedAt, date(10))
        XCTAssertEqual(snapshot.turns[0].endedAt, date(16))
        XCTAssertEqual(snapshot.turns[0].elapsedMs, 5_200)
        XCTAssertEqual(snapshot.turns[1].outcome, .running)
    }

    func testSteerStaysInTheRunningTurn() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 10),
            assistant("a1", .text("bakıyorum"), at: 12),
            user("s1", "şunu da ekle", at: 13, isSteer: true),
            assistant("a2", .text("ekledim"), at: 15),
        ])
        XCTAssertEqual(snapshot.turns.map(\.id), ["u1"])
        XCTAssertEqual(snapshot.entries.map(\.turnID), ["u1", "u1", "u1", "u1"])
        XCTAssertEqual(snapshot.entries.map(\.isSteer), [false, false, true, false])
    }

    /// Kuyruktaki mesaj tur bittikten sonra teslim edildiyse yeni turdur.
    func testSteerWithoutARunningTurnOpensATurn() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 10), assistant("a1", .text("bitti"), at: 12), system("d1", ended(), at: 13),
            user("s1", at: 20, isSteer: true),
        ])
        XCTAssertEqual(snapshot.turns.map(\.id), ["u1", "s1"])
        XCTAssertEqual(snapshot.entries.last?.isSteer, false)
    }

    func testInterruptionMarksUnfinishedCallsAndRunningAgentsButNotBackgroundWork() {
        let shell = TerminalChatToolResult(toolUseID: "bg", backgroundTaskID: "task-1")
        let snapshot = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 10),
            assistant("a1", call("done"), call("bg"), call("cut"), at: 11),
            result("r1", "done", at: 12),
            Record(id: "r2", role: .user, timestamp: date(12), parts: [.toolResult(shell)]),
            assistant("a2", .agentUse(TerminalChatAgentRun(toolUseID: "ag", description: "Ara")), at: 13),
            Record(id: "i1", role: .user, timestamp: date(20), parts: [ended(.interrupted)]),
        ])
        let calls = snapshot.entries.flatMap(\.tools)
        XCTAssertEqual(calls.map(\.isInterrupted), [false, false, true])
        XCTAssertEqual(calls.map(\.isError), [false, false, false], "kesilen çağrı hata değildir")
        XCTAssertEqual(snapshot.entries.compactMap(\.agent?.status), [.stopped])
        XCTAssertEqual(snapshot.turns.first?.outcome, .interrupted)
        XCTAssertEqual(snapshot.turns.first?.elapsedMs, 10_000)
        XCTAssertEqual(snapshot.backgroundTasks.map(\.id), ["bg"], "arka plan shell'i koşmaya devam eder")
    }

    /// Sonu yazılmamış tur yeni mesajla kapanır: cevapla bittiyse tamamdır.
    func testANewPromptClosesAnUnclosedTurn() {
        let answered = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 10), assistant("a1", .text("bitti"), at: 30), user("u2", at: 500),
        ])
        XCTAssertEqual(answered.turns[0].outcome, .completed)
        XCTAssertEqual(answered.turns[0].endedAt, date(30), "son işin anı; yeni mesajınki değil")

        let cut = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 10), assistant("a1", call("t1"), at: 30), user("u2", at: 500),
        ])
        XCTAssertEqual(cut.turns[0].outcome, .interrupted)
        XCTAssertEqual(cut.entries[1].tools.first?.isInterrupted, true)

        let silent = TerminalChatTimeline.snapshot(from: [user("u1", at: 10), user("u2", at: 500)])
        XCTAssertNil(silent.turns[0].elapsedMs, "ajan hiç çalışmadı: süre uydurulmaz")
    }

    /// Arka plan işi bitince Claude kendiliğinden konuşur: mesajsız tur.
    func testWorkAfterATaskNotificationOpensAPromptlessTurn() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 10), assistant("a1", .text("başlattım"), at: 12), system("d1", ended(), at: 13),
            Record(id: "n1", role: .user, timestamp: date(50), parts: [.taskUpdate(TerminalChatTaskUpdate(taskID: "x"))]),
            assistant("a2", .text("ajan bitti"), at: 55),
        ])
        XCTAssertEqual(snapshot.turns.map(\.id), ["u1", "a2"])
        XCTAssertEqual(snapshot.turns[1].startedAt, date(50))
        XCTAssertEqual(snapshot.entries.last?.turnID, "a2")
    }

    func testSkillCommandOpensTheTurnWithItsFirstWorkButModelDoesNot() {
        let skill = TerminalChatTimeline.snapshot(from: [
            Record(id: "c1", role: .user, timestamp: date(10), parts: [.command(name: "review", args: "")]),
            assistant("a1", .text("bakıyorum"), at: 12),
        ])
        XCTAssertEqual(skill.turns.map(\.id), ["c1"])
        XCTAssertEqual(skill.turns[0].startedAt, date(10))
        XCTAssertEqual(skill.entries.map(\.turnID), ["c1", "c1"])

        let model = TerminalChatTimeline.snapshot(from: [
            Record(id: "c1", role: .user, timestamp: date(10), parts: [.command(name: "model", args: "opus")]),
            Record(id: "o1", role: .user, timestamp: date(11), parts: [.commandOutput(text: "ok", isError: false)]),
        ])
        XCTAssertEqual(model.turns, [], "yerel komut ajanın turu değildir")
        XCTAssertEqual(model.entries.map(\.turnID), [nil, nil])
    }

    /// Terminal bu süreçten önce ölmüş bir turu göstermeye devam etmez.
    func testATurnThatDiedBeforeTheTerminalWasBornIsClosed() {
        let records = [user("u1", at: 10), assistant("a1", call("t1"), at: 12)]
        let live = TerminalChatTimeline.snapshot(from: records, liveSince: date(5))
        XCTAssertEqual(live.turns[0].outcome, .running)
        let dead = TerminalChatTimeline.snapshot(from: records, liveSince: date(1_000))
        XCTAssertEqual(dead.turns[0].outcome, .interrupted)
        XCTAssertEqual(dead.entries[1].tools.first?.isInterrupted, true)
    }

    // MARK: - Codex

    func testExplicitTurnTakesItsStartAndEndFromTheAgent() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            system("s1", .turn(.started), at: 10),
            user("u1", at: 11),
            assistant("a1", call("t1", isFinished: true), at: 12),
            user("u2", "bir de şu", at: 13),
            assistant("a2", .text("tamam"), at: 14),
            system("e1", ended(.completed, 4_000), at: 15),
        ])
        XCTAssertEqual(snapshot.turns.map(\.id), ["u1"])
        XCTAssertEqual(snapshot.turns[0].startedAt, date(10))
        XCTAssertEqual(snapshot.turns[0].elapsedMs, 4_000)
        XCTAssertEqual(snapshot.entries.map(\.isSteer), [false, false, true, false], "tur içindeki ikinci mesaj yönlendirmedir")
    }

    func testAPromptWrittenBeforeItsTurnEventStaysInThatTurn() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 10), system("s1", .turn(.started), at: 11), assistant("a1", .text("x"), at: 12),
        ])
        XCTAssertEqual(snapshot.turns.map(\.id), ["u1"])
    }

    /// Bitişten sonra düşen komut yeni tur açmaz, biten turu da uyandırmaz.
    func testLateItemsOfAnExplicitTurnJoinItWhileItStaysClosed() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            system("s1", .turn(.started), at: 10), user("u1", at: 11), assistant("a1", .text("bitti"), at: 12),
            system("e1", ended(), at: 13),
            assistant("a2", call("late", isFinished: true), at: 40),
        ])
        XCTAssertEqual(snapshot.turns.map(\.outcome), [.completed])
        XCTAssertEqual(snapshot.entries.map(\.turnID), ["u1", "u1", "u1"])
    }

    func testRollbackDropsTheLastUserTurns() {
        var builder = TerminalChatTimelineBuilder()
        for turn in 1...3 {
            let base = Double(turn * 10)
            builder.add([
                system("s\(turn)", .turn(.started), at: base), user("u\(turn)", at: base + 1),
                assistant("a\(turn)", .text("cevap \(turn)"), at: base + 2), system("e\(turn)", ended(), at: base + 3),
            ])
        }
        builder.add([system("b1", .rollback(turns: 2), at: 50)])
        XCTAssertEqual(builder.snapshot().entries.map(\.id), ["u1", "a1"])
        XCTAssertEqual(builder.snapshot().turns.map(\.id), ["u1"])
        builder.add([system("b2", .rollback(turns: 9), at: 51)])
        XCTAssertEqual(builder.snapshot().entries, [])
        builder.add([user("u9", at: 60), assistant("a9", .text("yeniden"), at: 61)])
        XCTAssertEqual(builder.snapshot().turns.map(\.id), ["u9"], "geri sarma sonrası sohbet sürer")
    }

    /// Yalnız defter bilgisi taşıyan kayıt satır üretmez, diziyi bölmez.
    func testBookkeepingRecordsOnlyUpdateTheSession() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            system("s1", .turn(.started), at: 10), user("u1", at: 11),
            assistant("a1", call("t1", isFinished: true), at: 12),
            Record(
                id: "k1", role: .assistant, timestamp: date(13), parts: [.contextWindow(258_400)],
                model: "gpt-6", contextTokens: 9_000, effortID: "ultra", codexPermission: .fullAccess
            ),
            Record(id: "k2", role: .assistant, timestamp: date(14), parts: []),
            assistant("a2", call("t2", isFinished: true), at: 15),
        ])
        XCTAssertEqual(snapshot.entries.map(\.id), ["u1", "tools:a1"])
        XCTAssertEqual(snapshot.entries[1].steps.count, 2)
        XCTAssertEqual(snapshot.contextWindow, 258_400)
        XCTAssertEqual(snapshot.contextTokens, 9_000)
        XCTAssertEqual(snapshot.effortID, "ultra")
        XCTAssertEqual(snapshot.modelID, "gpt-6")
        XCTAssertEqual(snapshot.codexPermission, .fullAccess)
    }

    // MARK: - Hata ve limit

    func testUsageLimitHoldsUntilTheAgentWorksAgain() {
        let limit = TerminalChatUsageLimit(name: "session", resetsAt: date(900))
        var records = [
            user("u1", at: 10),
            assistant("a1", .alert(TerminalChatAlert(tone: .warning, text: "limit", usageLimit: limit)), ended(.failed), at: 12),
        ]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).usageLimit, limit)
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).turns.map(\.outcome), [.failed])
        records.append(user("u2", at: 20))
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).usageLimit, limit, "yalnız sormak limiti kaldırmaz")
        records.append(assistant("a2", .text("devam"), at: 22))
        XCTAssertNil(TerminalChatTimeline.snapshot(from: records).usageLimit)
    }

    func testModelSwitchAndClearBecomeDividers() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            Record(id: "c0", role: .user, timestamp: date(1), parts: [.command(name: "clear", args: "")]),
            Record(id: "a1", role: .assistant, timestamp: date(2), parts: [.text("x")], model: "claude-fable-5-2"),
            system("d1", ended(), at: 3),
            Record(id: "c1", role: .user, timestamp: date(4), parts: [.command(name: "model", args: "opus")]),
            Record(id: "o1", role: .user, timestamp: date(5), parts: [.commandOutput(text: "Set model to Opus 5.6", isError: false)]),
        ])
        XCTAssertEqual(snapshot.entries.compactMap(\.divider), [
            .contextCleared, .modelSwitch(from: "Fable 5.2", to: "Opus 5.6"),
        ])
        XCTAssertEqual(snapshot.modelName, "Opus 5.6")
    }
}
