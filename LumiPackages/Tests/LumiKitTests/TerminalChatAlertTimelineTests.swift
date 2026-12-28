import Foundation
import XCTest
@testable import LumiKit

/// Hata kutusunun hangi tura yazıldığı ve Claude kayıtlarından uca kadar
/// (çözücü → zaman çizelgesi → katlama) değişen dosyalar kartı.
final class TerminalChatAlertTimelineTests: XCTestCase {
    typealias Record = TerminalTranscriptRecord

    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    private func user(_ id: String, at seconds: Double) -> Record {
        Record(id: id, role: .user, timestamp: date(seconds), parts: [.text(id)])
    }

    private func say(_ id: String, at seconds: Double) -> Record {
        Record(id: id, role: .assistant, timestamp: date(seconds), parts: [.text(id)])
    }

    private func end(_ id: String, at seconds: Double) -> Record {
        Record(id: id, role: .system, timestamp: date(seconds), parts: [.turn(.ended(outcome: .completed, durationMs: nil))])
    }

    /// Claude'un hata kaydı: kutu + başarısız tur.
    private func failure(_ id: String, _ text: String, at seconds: Double, limit: TerminalChatUsageLimit? = nil) -> Record {
        Record(id: id, role: .assistant, timestamp: date(seconds), parts: [
            .alert(TerminalChatAlert(tone: limit == nil ? .error : .warning, text: text, usageLimit: limit)),
            .turn(.ended(outcome: .failed, durationMs: nil)),
        ])
    }

    private func draw(_ records: [Record], files: Bool = false) -> [TerminalChatEntry] {
        let snapshot = TerminalChatTimeline.snapshot(from: records)
        return TerminalChatTurnProjection.project(
            entries: snapshot.entries, turns: snapshot.turns, expanded: [], showsFileChanges: files, isWorking: false
        )
    }

    private var answered: [Record] { [user("u1", at: 1), say("a1", at: 2), end("e1", at: 3)] }

    // MARK: - Tur dışı hata

    /// Tur yokken gelen kutu, son satır tursuz diye önceki tura yazılmaz:
    /// yazılsaydı o turun cevabı kutunun altına katlanırdı.
    func testAnAlertAfterATurnlessRowStaysOutOfTheLastTurn() {
        let turnless: [(String, [Record])] = [
            ("komut çıktısı", [Record(id: "n1", role: .user, timestamp: date(4), parts: [.commandOutput(text: "5h: 40%", isError: false)])]),
            ("sıkıştırma", [Record(id: "c1", role: .system, timestamp: date(4), parts: [.compaction(TerminalChatCompaction(trigger: .manual))])]),
            ("önceki tursuz kutu", [failure("x0", "ilk hata", at: 4)]),
        ]
        for (name, rows) in turnless {
            let records = answered + rows + [failure("x1", "sonraki hata", at: 5)]
            let snapshot = TerminalChatTimeline.snapshot(from: records)
            XCTAssertNil(snapshot.entries.last?.turnID, name)
            XCTAssertEqual(snapshot.entries.last?.id, "alert:x1", name)
            let drawn = draw(records)
            XCTAssertTrue(drawn.contains { $0.id == "a1" }, "\(name): önceki cevap görünür kalır")
            XCTAssertEqual(drawn.last?.id, "alert:x1", name)
        }
    }

    /// Kendi turunda gelen kutu o turundur (değişmeyen davranış).
    func testAnAlertInsideATurnBelongsToIt() {
        let snapshot = TerminalChatTimeline.snapshot(from: [user("u1", at: 1), failure("x1", "olmadı", at: 2)])
        XCTAssertEqual(snapshot.entries.map(\.turnID), ["u1", "u1"])
        XCTAssertEqual(snapshot.turns.map(\.outcome), [.failed])
    }

    /// Codex turu kendisi duyurur: bitişinden sonra düşen hata yine o turundur.
    func testALateErrorOfAnAnnouncedTurnStillJoinsIt() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            Record(id: "s1", role: .system, timestamp: date(1), parts: [.turn(.started)]),
            user("u1", at: 1), say("a1", at: 2), end("e1", at: 3),
            Record(id: "x1", role: .system, timestamp: date(4), parts: [.alert(TerminalChatAlert(tone: .error, text: "geç hata"))]),
        ])
        XCTAssertEqual(snapshot.entries.map(\.turnID), ["u1", "u1", "u1"])
    }

    // MARK: - Aynı kutu

    /// Ret hem bildirim hem hata kaydı bırakır; arka arkaya aynı cümle tek kutudur.
    func testTheSameNoticeIsNotDrawnTwice() {
        let snapshot = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 1),
            failure("x1", "durduruldu", at: 2),
            failure("x2", "durduruldu", at: 3),
        ])
        XCTAssertEqual(snapshot.entries.map(\.id), ["u1", "alert:x1"])
        XCTAssertEqual(snapshot.turns.map(\.outcome), [.failed])

        let apart = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 1), failure("x1", "durduruldu", at: 2),
            user("u2", at: 3), failure("x2", "durduruldu", at: 4),
        ])
        XCTAssertEqual(apart.entries.map(\.id), ["u1", "alert:x1", "u2", "alert:x2"], "araya satır girdiyse yeni kutudur")
    }

    /// Uzun ya da çok satırlı hata cümleye girmez: iki FARKLI hata aynı genel
    /// cümleyi kurar. Ayrıntısı farklı kutu yeni kutudur — birleşseydi ikinci
    /// hatanın ne olduğu hiç görünmezdi. Tıpatıp aynısı yine tek kutudur.
    func testDifferentErrorsBehindTheSameSentenceStayApart() throws {
        func failed(_ id: String, _ text: String) -> String {
            #"{"type":"assistant","uuid":"\#(id)","isApiErrorMessage":true,"error":"server_error","message":{"model":"<synthetic>","stop_reason":"stop_sequence","content":[{"type":"text","text":"\#(text)"}]}}"#
        }
        let records = try decoded([
            Self.prompt,
            failed("x1", #"API Error: 500 upstream\nrequest id a1"#),
            failed("x2", #"API Error: 502 bad gateway\nrequest id b2"#),
            failed("x3", #"API Error: 502 bad gateway\nrequest id b2"#),
        ])
        let alerts = TerminalChatTimeline.snapshot(from: records).entries.compactMap(\.alert)
        XCTAssertEqual(alerts.map(\.details), ["500 upstream\nrequest id a1", "502 bad gateway\nrequest id b2"])
        XCTAssertEqual(Set(alerts.map(\.text)).count, 1, "cümle aynıdır; ayıran ayrıntıdır")
    }

    /// Ret istisnadır: bildirim ve API kaydı aynı olayı farklı sözle anlatır,
    /// ayrıntıları farklı olsa da tek kutudur. Başka ajanın reddi başka kutudur.
    func testARefusalToldTwiceIsOneNoticeWhateverItsDetails() {
        func refused(_ id: String, _ agent: String, _ detail: String, at seconds: Double) -> Record {
            Record(id: id, role: .assistant, timestamp: date(seconds), parts: [
                .alert(TerminalChatFailureCopy.alert(.safetyStop, agent: agent, detail: detail)),
                .turn(.ended(outcome: .failed, durationMs: nil)),
            ])
        }
        let told = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 1),
            refused("x1", "Claude", "Opus 9.9's safeguards stopped the response", at: 2),
            refused("x2", "Claude", "the model's safeguards flagged this request.\nTry rephrasing.", at: 3),
        ])
        XCTAssertEqual(told.entries.map(\.id), ["u1", "alert:x1"])
        XCTAssertEqual(told.entries.last?.alert?.details, "Opus 9.9's safeguards stopped the response")

        let others = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 1),
            refused("x1", "Claude", "a", at: 2),
            refused("x2", "Codex", "a", at: 3),
        ])
        XCTAssertEqual(others.entries.map(\.id), ["u1", "alert:x1", "alert:x2"])
    }

    /// Limit kutusu saatini taşır: yinelense de yazılır ve limit geçerli kalır.
    func testRepeatedLimitNoticesAreKept() {
        let first = TerminalChatUsageLimit(name: "session", resetsAt: date(900))
        let second = TerminalChatUsageLimit(name: "session", resetsAt: date(1_800))
        let snapshot = TerminalChatTimeline.snapshot(from: [
            user("u1", at: 1),
            failure("x1", "limit", at: 2, limit: first),
            failure("x2", "limit", at: 3, limit: second),
        ])
        XCTAssertEqual(snapshot.entries.count, 3)
        XCTAssertEqual(snapshot.usageLimit, second)
    }

    // MARK: - Ret, uçtan uca

    private func decoded(_ lines: [String]) throws -> [Record] {
        try lines.enumerated().compactMap { index, json in
            let record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            let line = TranscriptLineLocation(transcriptPath: "/t/s.jsonl", sessionID: "sid", offset: 0, length: 1)
            return TerminalTranscriptRecordDecoder.decode(record, index: index, line: line, fallbackCwd: "/repo")
        }
    }

    private static let notice = #"{"type":"system","subtype":"informational","level":"notice","uuid":"s1","timestamp":"2026-12-28T10:00:03.000Z","content":"Opus 9.9's safeguards stopped the response as a precaution · send again or switch models"}"#
    private static let prompt = #"{"type":"user","uuid":"u1","timestamp":"2026-12-28T10:00:00.000Z","message":{"content":"soru"}}"#

    /// Gerçek sıra: yarım cevap `refusal` ile biter, ardından bildirim gelir.
    func testARefusalMidTurnLeavesOneNoticeAndAClosedTurn() throws {
        let records = try decoded([
            Self.prompt,
            #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-28T10:00:02.000Z","message":{"stop_reason":"refusal","content":[{"type":"thinking","thinking":"","signature":"x"}]}}"#,
            Self.notice,
        ])
        let snapshot = TerminalChatTimeline.snapshot(from: records)
        XCTAssertEqual(snapshot.entries.map(\.kind), [.message, .alert])
        XCTAssertEqual(snapshot.turns.map(\.outcome), [.failed], "tur açık kalmaz")
        XCTAssertEqual(draw(records).map(\.kind), [.message, .turnBar, .alert])
    }

    /// Öteki gerçek sıra: önce bildirim, sonra API'nin ret kaydı.
    func testANoticeFollowedByTheErrorRecordLeavesOneNotice() throws {
        let records = try decoded([
            Self.prompt,
            Self.notice,
            #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-28T10:00:04.000Z","isApiErrorMessage":true,"error":"invalid_request","message":{"model":"<synthetic>","stop_reason":"refusal","content":[{"type":"text","text":"API Error: the model's safeguards flagged this request.\nTry rephrasing."}]}}"#,
        ])
        let snapshot = TerminalChatTimeline.snapshot(from: records)
        XCTAssertEqual(snapshot.entries.map(\.kind), [.message, .alert])
        XCTAssertEqual(snapshot.turns.map(\.outcome), [.failed])
    }

    /// Görev bildirimiyle uyanan ajan reddedilince geriye yalnız bildirim kalır;
    /// art arda uyanışlar kutuyu çoğaltmaz, önceki cevabı da katlamaz.
    func testRefusedWakeUpsLeaveOneTurnlessNotice() throws {
        let wake = #"{"type":"user","uuid":"n%d","origin":{"kind":"task-notification"},"message":{"content":"<task-notification>\n<task-id>b%d</task-id>\n<status>completed</status>\n</task-notification>"}}"#
        let lines = [
            Self.prompt,
            #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-28T10:00:01.000Z","message":{"content":[{"type":"text","text":"cevap"}]}}"#,
            #"{"type":"system","subtype":"turn_duration","uuid":"d1","timestamp":"2026-12-28T10:00:02.000Z","durationMs":2000}"#,
        ] + (1...3).flatMap { index in
            [String(format: wake, index, index), Self.notice.replacingOccurrences(of: #""uuid":"s1""#, with: #""uuid":"s\#(index)""#)]
        }
        let records = try decoded(lines)
        let snapshot = TerminalChatTimeline.snapshot(from: records)
        XCTAssertEqual(snapshot.entries.map(\.kind), [.message, .message, .alert])
        XCTAssertNil(snapshot.entries.last?.turnID)
        XCTAssertEqual(snapshot.turns.map(\.outcome), [.completed])
        XCTAssertTrue(draw(records).contains { $0.text == "cevap" })
    }

    // MARK: - Değişen dosyalar, uçtan uca

    /// `Write` ile doğup `rm` ile giden geçici dosya kartta yer almaz; komutun
    /// sildiği eski dosya "silindi"dir.
    func testFilesRemovedByACommandReachTheCardAsDeletions() throws {
        let gone = #"[{"oldStart":1,"oldLines":1,"newStart":0,"newLines":0,"lines":["-eski"]}]"#
        let records = try decoded([
            Self.prompt,
            #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-28T10:00:01.000Z","message":{"content":[{"type":"tool_use","id":"t1","name":"Write","input":{"file_path":"/repo/gecici.txt"}}]}}"#,
            #"{"type":"user","uuid":"r1","timestamp":"2026-12-28T10:00:02.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]},"toolUseResult":{"type":"create","filePath":"/repo/gecici.txt","content":"x\n","structuredPatch":[]}}"#,
            #"{"type":"assistant","uuid":"a2","timestamp":"2026-12-28T10:00:03.000Z","message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"rm gecici.txt eski.txt"}}]}}"#,
            #"""
            {"type":"user","uuid":"r2","timestamp":"2026-12-28T10:00:04.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"t2","content":""}]},"toolUseResult":{"stdout":"","bashEditDiff":{"files":[{"filePath":"/repo/gecici.txt","hunks":[{"oldStart":1,"oldLines":1,"newStart":0,"newLines":0,"lines":["-x"]}],"deleted":true},{"filePath":"/repo/eski.txt","hunks":\#(gone),"deleted":true}]}}}
            """#,
            #"{"type":"assistant","uuid":"a3","timestamp":"2026-12-28T10:00:05.000Z","message":{"content":[{"type":"text","text":"temizlendi"}]}}"#,
            #"{"type":"system","subtype":"turn_duration","uuid":"d1","timestamp":"2026-12-28T10:00:06.000Z","durationMs":6000,"isMeta":false}"#,
        ])
        let card = try XCTUnwrap(draw(records, files: true).last?.changedFiles)
        XCTAssertEqual(card.files.map(\.path), ["/repo/eski.txt"])
        XCTAssertEqual(card.files.map(\.kind), [.deleted])
    }
}
