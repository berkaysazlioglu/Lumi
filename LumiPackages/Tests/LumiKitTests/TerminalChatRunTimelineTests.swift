import Foundation
import XCTest
@testable import LumiKit

/// Karar 214: iki düzyazı arasındaki iş tek satırdır — çağrılar, düşünceler,
/// plan güncellemeleri; canlı satırın yerine geçmesi ve geri çekilmesi.
final class TerminalChatRunTimelineTests: XCTestCase {
    typealias Record = TerminalTranscriptRecord

    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    private func assistant(_ id: String, _ parts: Record.Part..., at seconds: Double? = nil) -> Record {
        Record(id: id, role: .assistant, timestamp: seconds.map(date), parts: parts)
    }

    private func call(_ id: String, name: String = "Bash", isFinished: Bool = false, output: String? = nil) -> Record.Part {
        .toolUse(TerminalChatToolCall(id: id, name: name, label: id, output: output, isFinished: isFinished))
    }

    private func thought(_ id: String, _ text: String = "düşünüyor", from start: Double? = nil, to end: Double? = nil) -> Record.Part {
        .reasoning(TerminalChatReasoning(id: id, text: text, startedAt: start.map(date), endedAt: end.map(date)))
    }

    private func result(_ callID: String, at seconds: Double? = nil, isError: Bool = false, createdTaskID: String? = nil) -> Record {
        Record(id: "r-" + callID, role: .user, timestamp: seconds.map(date), parts: [
            .toolResult(TerminalChatToolResult(toolUseID: callID, isError: isError, output: "çıktı", createdTaskID: createdTaskID)),
        ])
    }

    private func todo(_ items: (String, TerminalChatTaskList.Status)...) -> TerminalChatTaskList {
        TerminalChatTaskList(items: TerminalChatTaskList.identified(items.map { ($0.0, nil, $0.1) }))
    }

    // MARK: - Düşünceler

    func testThoughtsAndCallsBetweenProseAreOneRow() {
        let entries = TerminalChatTimeline.entries(from: [
            assistant("a1", .text("başlıyorum")),
            assistant("a2", thought("th1", to: 10)), assistant("a3", call("t1")),
            assistant("a4", thought("th2", to: 20)), assistant("a5", call("t2")),
            assistant("a6", .text("bitti")),
        ])
        XCTAssertEqual(entries.map(\.kind), [.message, .tools, .message])
        XCTAssertEqual(entries[1].steps.map(\.id), ["thought:th1", "t1", "thought:th2", "t2"])
        XCTAssertEqual(entries[1].id, "thought:th1", "düşünceyle başlayan satır kimliğini korur")
    }

    func testResultsStillFindTheirCallAfterThoughtsFold() {
        let entries = TerminalChatTimeline.entries(from: [
            assistant("a1", thought("th1", to: 1)), assistant("a2", thought("th2", to: 2)),
            assistant("a3", call("t1")), result("t1"),
        ])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].tools.first?.output, "çıktı")
    }

    func testThoughtsWithoutCallsStayAsReasoningRows() {
        let entries = TerminalChatTimeline.entries(from: [
            assistant("a1", thought("th1", to: 1)), assistant("a2", thought("th2", to: 2)), assistant("a3", .text("cevap")),
        ])
        XCTAssertEqual(entries.map(\.kind), [.reasoning, .reasoning, .message])
        XCTAssertEqual(entries.prefix(2).map(\.steps.count), [1, 1])
    }

    /// Transkript yalnız bitişi yazar; düşünme önceki kayıtla başlamıştır.
    func testAThoughtStartsAtThePreviousRecord() {
        let entries = TerminalChatTimeline.entries(from: [
            Record(id: "u1", role: .user, timestamp: date(100), parts: [.text("soru")]),
            assistant("a1", thought("th1", to: 112), at: 112),
        ])
        guard case .thought(let thought) = entries[1].steps.first else { return XCTFail("düşünce bekleniyordu") }
        XCTAssertEqual(thought.startedAt, date(100))
        XCTAssertEqual(thought.endedAt, date(112))
    }

    /// Süren düşünce satır değildir; ardından gelen ilk şeyle biter.
    func testAnOpenThoughtIsLiveUntilSomethingFollows() {
        var builder = TerminalChatTimelineBuilder()
        builder.add([
            Record(id: "u1", role: .user, timestamp: date(1), parts: [.text("soru")]),
            assistant("a1", thought("th1", "ilk", from: 5), at: 5),
            assistant("a1b", thought("th1", "ilk ve devamı", from: 5), at: 6),
        ])
        XCTAssertEqual(builder.snapshot().entries.map(\.kind), [.message])
        XCTAssertEqual(builder.snapshot().liveReasoning?.text, "ilk ve devamı")

        builder.add([assistant("a2", call("t1"), at: 9)])
        let snapshot = builder.snapshot()
        XCTAssertNil(snapshot.liveReasoning)
        XCTAssertEqual(snapshot.entries.map(\.kind), [.message, .tools])
        guard case .thought(let thought) = snapshot.entries[1].steps.first else { return XCTFail("düşünce bekleniyordu") }
        XCTAssertEqual(thought.endedAt, date(9))
    }

    func testNarrationIsProseAndClosesTheRun() {
        let entries = TerminalChatTimeline.entries(from: [
            assistant("a1", call("t1")), assistant("a2", .narration("şimdi testlere bakıyorum")), assistant("a3", call("t2")),
        ])
        XCTAssertEqual(entries.map(\.kind), [.tools, .message, .tools])
        XCTAssertTrue(entries[1].isNarration)
    }

    func testAQuestionStandsOnItsOwnRow() {
        let entries = TerminalChatTimeline.entries(from: [
            assistant("a1", call("t1")), assistant("a2", call("q1", name: "AskUserQuestion")), assistant("a3", call("t2")),
        ])
        XCTAssertEqual(entries.map { $0.tools.map(\.id) }, [["t1"], ["q1"], ["t2"]])
    }

    // MARK: - Canlı satırlar (Codex)

    func testACallWithAKnownIDReplacesTheLiveOneInPlace() {
        let image = TerminalChatImage(id: "img")
        var builder = TerminalChatTimelineBuilder()
        builder.add([assistant("a1", call("t1")), assistant("a2", call("t2")), assistant("a3", .text("söz"))])
        builder.add([assistant("a4", .toolUse(TerminalChatToolCall(
            id: "t1", name: "Bash", label: "yeni", images: [image], output: "tamam", isFinished: true
        )))])
        let entries = builder.snapshot().entries
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].tools.map(\.label), ["yeni", "t2"])
        XCTAssertEqual(entries[0].images, [image])
    }

    /// Kesilen canlı satırı sonradan gelen gerçek kayıt bitirebilir.
    func testALateCallFinishesAnInterruptedOne() {
        var builder = TerminalChatTimelineBuilder()
        builder.add([
            assistant("a1", call("t1")),
            Record(id: "e1", role: .system, timestamp: nil, parts: [.turn(.ended(outcome: .interrupted, durationMs: nil))]),
        ])
        XCTAssertEqual(builder.snapshot().entries[0].tools.map(\.isInterrupted), [true])
        builder.add([assistant("a2", call("t1", isFinished: true, output: "geç geldi"))])
        XCTAssertEqual(builder.snapshot().entries[0].tools.map(\.isInterrupted), [false])
    }

    func testDroppedCallsLeaveTheRunAndEmptyRowsDisappear() {
        var builder = TerminalChatTimelineBuilder()
        builder.add([
            assistant("a1", call("t1"), call("live"), call("t2")),
            assistant("a2", .text("söz")),
            assistant("a3", call("alone")),
            assistant("a4", .agentUse(TerminalChatAgentRun(toolUseID: "ag", description: "Ara"))),
            assistant("a5", call("t3")),
        ])
        builder.add([assistant("d1", .toolDropped(id: "live")), assistant("d2", .toolDropped(id: "alone"))])
        // Kalan bağlar doğru satırları göstermeli.
        builder.add([result("t2"), result("t3"), result("ag")])
        let entries = builder.snapshot().entries
        XCTAssertEqual(entries.map(\.kind), [.tools, .message, .agent, .tools])
        XCTAssertEqual(entries[0].tools.map(\.id), ["t1", "t2"])
        XCTAssertEqual(entries[0].tools.map(\.isFinished), [false, true])
        XCTAssertEqual(entries[2].agent?.status, .completed)
        XCTAssertEqual(entries[3].tools.map(\.isFinished), [true])
        builder.add([assistant("d3", .toolDropped(id: "yok"))])
        XCTAssertEqual(builder.snapshot().entries.count, 4, "bilinmeyen kimlik bir şey yapmaz")
    }

    func testDroppingTheOnlyCallLeavesTheThoughts() {
        let entries = TerminalChatTimeline.entries(from: [
            assistant("a1", thought("th1", to: 1)), assistant("a2", thought("th2", to: 2)), assistant("a3", call("live")),
            assistant("d1", .toolDropped(id: "live")), assistant("a4", .text("cevap")),
        ])
        XCTAssertEqual(entries.map(\.kind), [.reasoning, .reasoning, .message])
    }

    func testAKnownAgentIsUpdatedInPlaceAndKeepsItsReport() {
        var builder = TerminalChatTimelineBuilder()
        builder.add([
            assistant("a1", .agentUse(TerminalChatAgentRun(
                toolUseID: "ag", agentID: "x", description: "Ara", status: .completed, report: "rapor"
            ))),
            assistant("a2", .text("söz")),
            assistant("a3", .agentUse(TerminalChatAgentRun(toolUseID: "ag", description: "Ara", status: .background))),
        ])
        let snapshot = builder.snapshot()
        XCTAssertEqual(snapshot.entries.map(\.kind), [.agent, .message])
        XCTAssertEqual(snapshot.entries[0].agent?.status, .background)
        XCTAssertEqual(snapshot.entries[0].agent?.report, "rapor")
        XCTAssertEqual(snapshot.entries[0].agent?.agentID, "x")
        XCTAssertEqual(snapshot.backgroundTasks.map(\.id), ["ag"])
    }

    /// Süre aracın fiilen başladığı andan sayılır: izin beklemesi girmez.
    func testDurationIsMeasuredFromTheActualStart() {
        let entries = TerminalChatTimeline.entries(from: [
            assistant("a1", call("t1"), at: 10),
            Record(id: "s1", role: .system, timestamp: date(40), parts: [.toolStarted(id: "t1")]),
            result("t1", at: 43),
        ])
        XCTAssertEqual(entries[0].tools.first?.durationMs, 3_000)
    }

    // MARK: - Görev listesi

    func testPlanUpdatesCarryWhatChanged() {
        let first = todo(("a", .inProgress), ("b", .pending))
        let second = todo(("a", .completed), ("b", .inProgress), ("c", .pending))
        let snapshot = TerminalChatTimeline.snapshot(from: [
            assistant("a1", .taskList(first, callID: "p1")), assistant("a2", call("t1")),
            assistant("a3", .taskList(second, callID: "p2")),
        ])
        XCTAssertEqual(snapshot.entries.count, 1)
        let updates = snapshot.entries[0].steps.compactMap { step -> TerminalChatPlanUpdate? in
            if case .plan(let update) = step { return update }
            return nil
        }
        XCTAssertNil(updates[0].changes, "ilk liste bütün gösterilir")
        XCTAssertEqual(updates[1].changes, [
            .updated(second.items[0]), .updated(second.items[1]), .added(second.items[2]),
        ])
        XCTAssertEqual(snapshot.taskList, second)
    }

    func testARejectedListIsForgotten() {
        let first = todo(("a", .inProgress))
        let snapshot = TerminalChatTimeline.snapshot(from: [
            assistant("a1", .taskList(first, callID: "p1")),
            assistant("a2", .taskList(todo(("b", .pending)), callID: "p2")),
            result("p2", isError: true),
        ])
        XCTAssertEqual(snapshot.taskList, first)
        XCTAssertEqual(snapshot.entries[0].tools.map(\.isError), [true], "başarısız çağrı olarak görünür")
    }

    /// `TaskCreate` / `TaskUpdate` liste değil değişiklik yazar; ardışık
    /// olanlar tek güncellemede birikir.
    func testTaskEditsAccumulateIntoOneUpdate() {
        func edit(_ id: String, _ edit: TerminalChatTaskEdit) -> Record {
            assistant("a-" + id, .taskEdit(edit, call: TerminalChatToolCall(id: id, name: "TaskUpdate", label: "")))
        }
        var records = [
            edit("c1", .create(text: "Oku", activeText: "Okuyor")), result("c1", createdTaskID: "1"),
            edit("c2", .create(text: "Yaz", activeText: nil)), result("c2", createdTaskID: "2"),
        ]
        var snapshot = TerminalChatTimeline.snapshot(from: records)
        XCTAssertEqual(snapshot.entries.flatMap(\.steps).count, 1)
        XCTAssertEqual(snapshot.taskList?.items.map(\.text), ["Oku", "Yaz"])

        records += [
            assistant("a9", call("t1")),
            edit("u1", .update(taskID: "1", status: .completed, text: nil, activeText: nil)), result("u1"),
            edit("u2", .update(taskID: "77", status: .completed, text: nil, activeText: nil)), result("u2"),
            edit("u3", .delete(taskID: "2")), result("u3"),
        ]
        snapshot = TerminalChatTimeline.snapshot(from: records)
        XCTAssertEqual(snapshot.taskList?.items.map(\.id), ["1"])
        XCTAssertEqual(snapshot.taskList?.items.first?.status, .completed)
        XCTAssertEqual(snapshot.taskList?.items.first?.activeText, "Okuyor")
        XCTAssertEqual(snapshot.entries.flatMap(\.tools).map(\.id), ["t1", "u2"], "bilinmeyen görev sıradan çağrıdır")
    }

    /// Biten liste sonraki turla kalkar; yönlendirme yeni tur değildir.
    func testTheDockedListLeavesOnceDoneAndALaterTurnStarts() {
        let done = todo(("a", .completed), ("b", .skipped))
        var records = [
            Record(id: "u1", role: .user, timestamp: date(1), parts: [.text("soru")]),
            assistant("a1", .taskList(done, callID: "p1"), at: 2),
            Record(id: "s1", role: .user, timestamp: date(3), parts: [.text("ek")], isSteer: true),
        ]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).taskList, done)
        records.append(Record(id: "u2", role: .user, timestamp: date(9), parts: [.text("yeni")]))
        XCTAssertNil(TerminalChatTimeline.snapshot(from: records).taskList)

        let emptied = TerminalChatTimeline.snapshot(from: [
            assistant("a1", .taskList(todo(("a", .pending)), callID: "p1")), assistant("a2", .taskList(todo(), callID: "p2")),
        ])
        XCTAssertNil(emptied.taskList, "boşaltılan liste kalkar")
        let open = todo(("a", .completed), ("b", .pending))
        let later = TerminalChatTimeline.snapshot(from: [
            assistant("a1", .taskList(open, callID: "p1")), Record(id: "u2", role: .user, timestamp: nil, parts: [.text("yeni")]),
        ])
        XCTAssertEqual(later.taskList, open, "bitmemiş liste sonraki turda da görünür")
    }

    /// Yeni kısımlarla da parça parça besleme aynı sonucu verir.
    func testChunkingDoesNotChangeTheResult() {
        var records: [Record] = []
        for turn in 0..<8 {
            let t = Double(turn * 100)
            records += [
                Record(id: "s\(turn)", role: .system, timestamp: date(t), parts: turn % 2 == 0 ? [.turn(.started)] : []),
                Record(id: "u\(turn)", role: .user, timestamp: date(t + 1), parts: [.text("soru \(turn)")]),
                assistant("th\(turn)", thought("th\(turn)", to: t + 3), at: t + 3),
                assistant("a\(turn)", call("live\(turn)"), call("t\(turn)"), at: t + 4),
                assistant("p\(turn)", .taskList(todo(("a", turn % 3 == 0 ? .completed : .pending)), callID: "p\(turn)"), at: t + 5),
                assistant("d\(turn)", .toolDropped(id: "live\(turn)"), at: t + 6),
                result("t\(turn)", at: t + 7),
                assistant("f\(turn)", .text("bitti"), at: t + 8),
                Record(id: "e\(turn)", role: .system, timestamp: date(t + 9), parts: turn % 3 == 0 ? [] : [.turn(.ended(outcome: .completed, durationMs: 9))]),
            ]
        }
        let expected = TerminalChatTimeline.snapshot(from: records)
        for chunk in [1, 2, 5, 13] {
            var builder = TerminalChatTimelineBuilder()
            for start in stride(from: 0, to: records.count, by: chunk) {
                builder.add(Array(records[start..<min(start + chunk, records.count)]))
                _ = builder.snapshot(liveSince: date(10_000))
            }
            XCTAssertEqual(builder.snapshot(), expected, "parça boyu \(chunk)")
        }
    }

    /// Rastgele akış: satır düşse, yer değiştirse, geri sarılsa da bağlar doğru
    /// satırı gösterir ve parça parça besleme aynı sonucu verir.
    func testRandomStreamsKeepTheLinksConsistent() {
        for seed in UInt64(1)...40 {
            var state = seed &* 6_364_136_223_846_793_005 &+ 1
            func roll(_ limit: Int) -> Int {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Int((state >> 33) % UInt64(limit))
            }
            var builder = TerminalChatTimelineBuilder()
            var records: [Record] = []
            for step in 0..<150 {
                let id = "\(step)", known = "c\(roll(step + 1))"
                let next: Record = switch roll(14) {
                case 0: Record(id: id, role: .user, timestamp: date(Double(step)), parts: [.text("soru")])
                case 1: Record(id: id, role: .system, timestamp: date(Double(step)), parts: [.turn(.started)])
                case 2: Record(id: id, role: .system, timestamp: date(Double(step)), parts: [.turn(.ended(
                    outcome: roll(2) == 0 ? .completed : .interrupted, durationMs: nil))])
                case 3: assistant(id, .text("söz"), at: Double(step))
                case 4: assistant(id, thought(id, to: Double(step)), at: Double(step))
                case 5, 6: assistant(id, .toolDropped(id: known))
                case 7: result(known)
                case 8: assistant(id, .agentUse(TerminalChatAgentRun(toolUseID: "g" + id, description: "Ara")), at: Double(step))
                case 9: assistant(id, .taskList(todo(("a\(roll(3))", .pending)), callID: "p" + id), at: Double(step))
                case 10 where roll(4) == 0: Record(id: id, role: .system, timestamp: nil, parts: [.rollback(turns: 1)])
                case 11: Record(id: id, role: .user, timestamp: nil, parts: [.command(name: "compact", args: "")])
                case 12: Record(id: id, role: .system, timestamp: nil, parts: [.compaction(TerminalChatCompaction(trigger: .manual))])
                default: assistant(id, call("c" + id), at: Double(step))
                }
                records.append(next)
                builder.add([next])
            }
            let snapshot = builder.snapshot()
            XCTAssertEqual(snapshot, TerminalChatTimeline.snapshot(from: records), "tohum \(seed)")
            for (id, location) in builder.calls {
                XCTAssertEqual(builder.rows[location.row].steps[location.step].call?.id, id, "tohum \(seed)")
            }
            for (id, row) in builder.agents { XCTAssertEqual(builder.rows[row].agent?.toolUseID, id, "tohum \(seed)") }
            XCTAssertFalse(snapshot.entries.contains { $0.kind == .tools && $0.steps.isEmpty }, "boş araç satırı kalmaz")
            XCTAssertEqual(Set(snapshot.entries.map(\.id)).count, snapshot.entries.count, "tohum \(seed)")
        }
    }
}
