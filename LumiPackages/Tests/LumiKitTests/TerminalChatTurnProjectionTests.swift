import Foundation
import XCTest
@testable import LumiKit

/// Karar 214: ham satırlar → tur çubukları, cevabına katlanan turlar, değişen
/// dosyalar kartı.
final class TerminalChatTurnProjectionTests: XCTestCase {
    typealias Record = TerminalTranscriptRecord

    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    private func user(_ id: String, at seconds: Double = 0, isSteer: Bool = false) -> Record {
        Record(id: id, role: .user, timestamp: date(seconds), parts: [.text(id)], isSteer: isSteer)
    }

    private func say(_ id: String, at seconds: Double = 1) -> Record {
        Record(id: id, role: .assistant, timestamp: date(seconds), parts: [.text(id)])
    }

    private func part(_ id: String, _ part: Record.Part, at seconds: Double = 1) -> Record {
        Record(id: id, role: .assistant, timestamp: date(seconds), parts: [part])
    }

    private func work(_ id: String, name: String = "Bash", changes: [TerminalChatFileChange] = [], isError: Bool = false) -> Record {
        part(id, .toolUse(TerminalChatToolCall(
            id: "t-" + id, name: name, label: id, isError: isError, isFinished: true, changes: changes
        )))
    }

    private func end(_ id: String, _ outcome: TerminalChatTurn.Outcome = .completed, at seconds: Double = 9) -> Record {
        Record(id: id, role: .system, timestamp: date(seconds), parts: [.turn(.ended(outcome: outcome, durationMs: nil))])
    }

    private func draw(
        _ records: [Record], expanded: Set<String> = [], files: Bool = false, isWorking: Bool = false
    ) -> [TerminalChatEntry] {
        let snapshot = TerminalChatTimeline.snapshot(from: records)
        return TerminalChatTurnProjection.project(
            entries: snapshot.entries, turns: snapshot.turns, expanded: expanded, showsFileChanges: files, isWorking: isWorking
        )
    }

    // MARK: - Katlama

    func testASettledTurnFoldsToItsPromptAndAnswer() {
        let records = [user("u1"), say("a1"), work("w1"), say("a2"), work("w2"), say("a3", at: 8), end("e1"), user("u2", at: 20)]
        let folded = draw(records)
        XCTAssertEqual(folded.map(\.id), ["u1", "turn:u1", "a3", "u2"])
        XCTAssertEqual(folded[1].kind, .turnBar)
        XCTAssertEqual(folded[1].turnID, "u1")
        XCTAssertEqual(folded[1].turn?.hiddenCount, 4)
        XCTAssertEqual(folded[1].turn?.isExpanded, false)
        XCTAssertEqual(folded[1].turn?.elapsedMs, 9_000)

        let open = draw(records, expanded: ["u1"])
        XCTAssertEqual(open.map(\.id), ["u1", "turn:u1", "a1", "tools:w1", "a2", "tools:w2", "a3", "u2"])
        XCTAssertEqual(open[1].turn?.isExpanded, true)
    }

    func testTheRunningTurnIsOpenOnlyWhileTheAgentWorks() {
        let records = [user("u1"), say("a1"), work("w1")]
        let running = draw(records, isWorking: true)
        XCTAssertEqual(running.map(\.id), ["u1", "turn:u1", "a1", "tools:w1"])
        XCTAssertEqual(running[1].turn?.outcome, .running)

        let paused = draw(records)
        XCTAssertEqual(paused.map(\.id), ["u1", "turn:u1", "a1", "tools:w1"], "son satır cevap değil: izin bekliyor olabilir")
        XCTAssertEqual(paused[1].turn?.outcome, .completed)
        XCTAssertEqual(paused[1].turn?.hiddenCount, 0)

        XCTAssertEqual(draw(records + [say("a2")]).map(\.id), ["u1", "turn:u1", "a2"], "cevap düştü: tur katlanır")
        XCTAssertEqual(draw([user("u1")], isWorking: true).map(\.id), ["u1", "turn:u1"], "cevap beklerken de süre görünür")
        XCTAssertEqual(draw([user("u1")]).map(\.id), ["u1"], "iş yoksa çubuk yoktur")
    }

    func testATurnWithOnlyAnAnswerHidesNothing() {
        let drawn = draw([user("u1"), say("a1"), end("e1")])
        XCTAssertEqual(drawn.map(\.id), ["u1", "turn:u1", "a1"])
        XCTAssertEqual(drawn[1].turn?.hiddenCount, 0)
    }

    func testATurnWithoutProseFoldsCompletely() {
        XCTAssertEqual(draw([user("u1"), work("w1"), end("e1", .interrupted)]).map(\.id), ["u1", "turn:u1"])
    }

    func testNarrationAndThoughtsFoldButAreNeverTheAnswer() {
        let thought = Record.Part.reasoning(TerminalChatReasoning(id: "th", text: "düşünce", endedAt: date(2)))
        let drawn = draw([
            user("u1"), part("n1", .narration("bakıyorum")), work("w1"), part("t1", thought), say("a1"),
            part("n2", .narration("not")), end("e1"),
        ])
        XCTAssertEqual(drawn.map(\.id), ["u1", "turn:u1", "a1"])
    }

    /// Yönlendirmeden önceki söz ve sonraki ilk cevap kalır.
    func testAnswersAroundASteerStay() {
        let drawn = draw([
            user("u1"), say("a1"), work("w1"), say("a2"), user("s1", isSteer: true), say("a3"), work("w2"), say("a4"), end("e1"),
        ])
        XCTAssertEqual(drawn.map(\.id), ["u1", "turn:u1", "a2", "s1", "a3", "a4"])
    }

    func testWordsBeforeAQuestionStay() {
        let drawn = draw([
            user("u1"), work("w1"), say("a1"), work("q1", name: "AskUserQuestion"), work("w2"), say("a2"), end("e1"),
        ])
        XCTAssertEqual(drawn.map(\.id), ["u1", "turn:u1", "a1", "a2"])
    }

    func testBackToBackRepliesStayTogether() {
        XCTAssertEqual(
            draw([user("u1"), work("w1"), say("a1"), say("a2"), end("e1")]).map(\.id), ["u1", "turn:u1", "a1", "a2"]
        )
    }

    func testAgentCardsAndCompactionOutliveTheFold() {
        let drawn = draw([
            user("u1"), part("g1", .agentUse(TerminalChatAgentRun(toolUseID: "ag", description: "Ara", status: .completed))),
            Record(id: "c1", role: .system, timestamp: date(2), parts: [.compaction(TerminalChatCompaction(trigger: .automatic))]),
            work("w1"), say("a1"), end("e1"),
        ])
        XCTAssertEqual(drawn.map(\.id), ["u1", "turn:u1", "agent:ag", "compact:c1", "a1"])
    }

    func testAFailedTurnEndsOnItsError() {
        let alert = Record.Part.alert(TerminalChatAlert(tone: .error, text: "olmadı"))
        let drawn = draw([user("u1"), say("a1"), work("w1"), part("x1", alert), end("e1", .failed)])
        XCTAssertEqual(drawn.map(\.id), ["u1", "turn:u1", "alert:x1"])
        XCTAssertEqual(drawn[1].turn?.outcome, .failed)
        let recovered = draw([user("u1"), part("x1", alert), say("a1"), end("e1")])
        XCTAssertEqual(recovered.map(\.id), ["u1", "turn:u1", "a1"], "atlatılan hata katlanır")
    }

    func testAPromptlessTurnHasItsBarOnTop() {
        XCTAssertEqual(draw([say("a1"), end("e1")]).map(\.id), ["turn:a1", "a1"])
    }

    func testAnInterruptedTurnWithoutOutputStillSaysSo() {
        let drawn = draw([user("u1"), end("e1", .interrupted, at: 4)])
        XCTAssertEqual(drawn.map(\.id), ["u1", "turn:u1"])
        XCTAssertEqual(drawn[1].turn?.elapsedMs, 4_000)
    }

    // MARK: - Değişen dosyalar

    private func diff(_ added: Int, _ removed: Int) -> TerminalChatDiff? {
        TerminalChatDiff(hunks: [DiffHunk(header: "", lines:
            (0..<added).map { DiffLine(kind: .addition, oldLineNumber: nil, newLineNumber: $0, text: "+") }
                + (0..<removed).map { DiffLine(kind: .deletion, oldLineNumber: $0, newLineNumber: nil, text: "-") })])
    }

    func testChangedFilesMergeEditsAndFollowRenames() {
        let records = [
            user("u1"),
            work("w1", changes: [.init(path: "/a", kind: .edited, diff: diff(2, 1)), .init(path: "/new", kind: .added, diff: diff(3, 0))]),
            work("w2", changes: [.init(path: "/a", kind: .edited, diff: diff(1, 0)), .init(path: "/tmp", kind: .added)]),
            work("w3", changes: [.init(path: "/b", kind: .renamed, previousPath: "/a"), .init(path: "/tmp", kind: .deleted)]),
            work("w4", changes: [.init(path: "/x", kind: .edited)], isError: true),
            say("a1"), end("e1"),
        ]
        let card = draw(records, files: true).last
        XCTAssertEqual(card?.id, "files:u1")
        XCTAssertEqual(card?.kind, .changedFiles)
        let files = card?.changedFiles?.files ?? []
        XCTAssertEqual(files.map(\.path), ["/b", "/new"], "oluşturulup silinen ve başarısız düzenlenen dosya yoktur")
        XCTAssertEqual(files.map(\.kind), [.renamed, .added])
        XCTAssertEqual(files.map(\.additions), [3, 3])
        XCTAssertEqual(files.first?.diffs.count, 2)
        XCTAssertEqual(card?.changedFiles?.deletions, 1)
        XCTAssertFalse(draw(records).contains { $0.kind == .changedFiles })
    }

    func testARunningTurnHasNoFileCard() {
        let records = [user("u1"), work("w1", changes: [.init(path: "/a", kind: .edited, diff: diff(1, 0))]), say("a1")]
        XCTAssertFalse(draw(records, files: true, isWorking: true).contains { $0.kind == .changedFiles })
        XCTAssertTrue(draw(records, files: true).contains { $0.kind == .changedFiles })
    }

    // MARK: - Artımlılık

    /// Biten turları hatırlayan projeksiyon, sıfırdan hesaplananla aynı satırları verir.
    func testTheIncrementalProjectionMatchesAFreshOne() {
        var records: [Record] = []
        for turn in 0..<10 {
            records += [user("u\(turn)", at: Double(turn)), say("a\(turn)"), work("w\(turn)", changes: [.init(path: "/f\(turn)", kind: .edited)])]
            if turn % 3 == 0 {
                records.append(part("g\(turn)", .agentUse(TerminalChatAgentRun(toolUseID: "ag\(turn)", description: "Ara"))))
            }
            records.append(say("f\(turn)"))
            if turn % 2 == 0 { records.append(end("e\(turn)")) }
            // Önceki turun satırı sonradan değişir.
            if turn > 1 { records.append(work("w\(turn - 1)", changes: [.init(path: "/geç\(turn)", kind: .added)])) }
        }
        var builder = TerminalChatTimelineBuilder()
        var projector = TerminalChatTurnProjector()
        for (index, record) in records.enumerated() {
            builder.add([record])
            let snapshot = builder.snapshot()
            let expanded: Set<String> = index % 7 < 3 ? ["u1", "u4"] : []
            let isWorking = index % 5 != 0
            XCTAssertEqual(
                projector.project(
                    entries: snapshot.entries, turns: snapshot.turns, expanded: expanded, showsFileChanges: true, isWorking: isWorking
                ),
                TerminalChatTurnProjection.project(
                    entries: snapshot.entries, turns: snapshot.turns, expanded: expanded, showsFileChanges: true, isWorking: isWorking
                ), "kayıt \(index)"
            )
        }
    }

    func testDrawnRowIDsAreUnique() {
        let drawn = draw([user("u1"), say("a1"), work("w1"), say("a1"), end("e1"), say("a1"), end("e2")], files: true)
        XCTAssertEqual(Set(drawn.map(\.id)).count, drawn.count)
    }
}
