import Foundation
@testable import LumiKit
import XCTest

/// Karar 214: "NEW" çizgisi, mesaj rayı, boş durumlar ve sütun — saf kurallar.
final class TerminalChatNavigationTests: XCTestCase {
    private let left = Date(timeIntervalSince1970: 1_000)
    private let returned = Date(timeIntervalSince1970: 2_000)

    private func user(_ id: String, at time: TimeInterval = 500, turn: String? = nil) -> TerminalChatEntry {
        TerminalChatEntry(id: id, author: .user, text: "prompt \(id)", timestamp: Date(timeIntervalSince1970: time), turnID: turn ?? id)
    }

    private func agent(_ id: String, _ text: String = "reply", at time: TimeInterval = 1_500, turn: String? = nil) -> TerminalChatEntry {
        TerminalChatEntry(id: id, author: .assistant, text: text, timestamp: Date(timeIntervalSince1970: time), turnID: turn)
    }

    private func bar(_ turn: String) -> TerminalChatEntry {
        TerminalChatEntry(
            id: "bar-\(turn)", author: .assistant, text: "", timestamp: nil, kind: .turnBar,
            turn: TerminalChatTurn(id: turn, outcome: .completed, hiddenCount: 2), turnID: turn
        )
    }

    // MARK: - NEW

    func testMarksTheFirstRowThatArrivedWhileAway() {
        let before = [user("u1"), agent("a1", at: 600)]
        let mark = TerminalChatNewMarker.mark(before)
        let now = before + [user("u2", at: 1_100), agent("a2"), agent("a3")]

        let missed = TerminalChatNewMarker.missed(since: mark, in: now, returnedAt: returned)

        XCTAssertEqual(missed, .init(firstID: "a2", lastID: "a3"), "kendi mesajı yeni sayılmaz")
        XCTAssertEqual(missed.flatMap { TerminalChatNewMarker.anchor(for: $0, raw: now, drawn: now) }, "a2")
    }

    func testAReplyThatKeptGrowingCountsAsMissed() {
        let before = [user("u1"), agent("a1", "Yarı", at: 900)]
        let mark = TerminalChatNewMarker.mark(before)

        XCTAssertNil(TerminalChatNewMarker.missed(since: mark, in: before, returnedAt: returned), "hiçbir şey gelmedi")
        let grown = [user("u1"), agent("a1", "Yarım kalan cevap tamamlandı", at: 900)]
        XCTAssertEqual(TerminalChatNewMarker.missed(since: mark, in: grown, returnedAt: returned)?.firstID, "a1")
    }

    func testRowsWrittenAfterTheReturnAreNotNews() {
        let before = [user("u1")]
        let now = before + [agent("a1", at: 2_500)]
        XCTAssertNil(TerminalChatNewMarker.missed(since: TerminalChatNewMarker.mark(before), in: now, returnedAt: returned))
    }

    /// `/clear` ya da geri sarma: kalınan satır yok, kıyas yapılmaz.
    func testNothingIsMarkedWhenTheLastSeenRowIsGone() {
        let mark = TerminalChatNewMarker.mark([user("u1"), agent("a1")])
        XCTAssertNil(TerminalChatNewMarker.missed(since: mark, in: [agent("b1"), agent("b2")], returnedAt: returned))
    }

    func testMarkerSitsAboveTheBarOfAFoldedTurn() throws {
        let raw = [user("u1", turn: "t1"), agent("w1", turn: "t1"), agent("w2", turn: "t1"), agent("a1", turn: "t1")]
        let missed = try XCTUnwrap(TerminalChatNewMarker.missed(
            since: TerminalChatNewMarker.mark([raw[0]]), in: raw, returnedAt: returned
        ))

        let answered = [raw[0], bar("t1"), raw[3]]
        XCTAssertEqual(TerminalChatNewMarker.anchor(for: missed, raw: raw, drawn: answered), "bar-t1")
        let folded = [raw[0], bar("t1")]
        XCTAssertEqual(TerminalChatNewMarker.anchor(for: missed, raw: raw, drawn: folded), "bar-t1", "bütün satırlar gizli")
        XCTAssertNil(TerminalChatNewMarker.anchor(for: missed, raw: raw, drawn: [raw[0]]))
    }

    /// Kaçırılanlar iki tura yayılmış: katlı ilk turun çubuğu, ikincinin satırı değil.
    func testFirstMissedTurnWinsEvenWhenOnlyItsBarIsDrawn() throws {
        let raw = [user("u1", turn: "t1"), agent("w1", turn: "t1"), user("u2", turn: "t2"), agent("a2", turn: "t2")]
        let missed = TerminalChatNewMarker.Missed(firstID: "w1", lastID: "a2")
        XCTAssertEqual(TerminalChatNewMarker.anchor(for: missed, raw: raw, drawn: [raw[0], bar("t1"), raw[2], raw[3]]), "bar-t1")
    }

    // MARK: - Ray

    func testPromptsAreTheUsersMessagesOnly() {
        let entries = [
            user("u1"), agent("a1"),
            TerminalChatEntry(id: "c", author: .user, text: "/model", timestamp: nil, kind: .command),
            TerminalChatEntry(id: "img", author: .user, text: " \n", timestamp: nil),
            TerminalChatEntry(id: "p", author: .user, text: "bekleyen", timestamp: nil, isPending: true),
        ]
        XCTAssertEqual(
            TerminalChatRail.prompts(in: entries),
            [.init(id: "u1", title: "prompt u1"), .init(id: "img", title: "Image attachment")]
        )
    }

    func testPreviewShowsTheTurnsAnswerNotItsFirstWords() {
        let tools = TerminalChatEntry(id: "t", author: .assistant, text: "", timestamp: nil, kind: .tools)
        let narration = TerminalChatEntry(id: "s", author: .assistant, text: "Bir de şuna bakayım", timestamp: nil, isNarration: true)
        let entries = [user("u1"), agent("n", "Bakıyorum"), tools, agent("a1", "Bitti:\n  iki dosya"), narration, user("u2")]
        XCTAssertEqual(TerminalChatRail.reply(to: "u1", in: entries), "Bitti: iki dosya")
        XCTAssertNil(TerminalChatRail.reply(to: "u2", in: entries))
    }

    func testTicksAreSampledEvenlyAndKeepTheEndsAndTheActiveOne() {
        XCTAssertEqual(TerminalChatRail.ticks(count: 5, active: 2, capacity: 20), [0, 1, 2, 3, 4])
        XCTAssertEqual(TerminalChatRail.ticks(count: 0, active: nil, capacity: 20), [])

        for active in [0, 1, 47, 98, 99] {
            let ticks = TerminalChatRail.ticks(count: 100, active: active, capacity: 10)
            XCTAssertEqual(ticks.count, 10)
            XCTAssertEqual(ticks, ticks.sorted())
            XCTAssertEqual(Set(ticks).count, 10, "çentikler tekrar etmez: \(ticks)")
            XCTAssertEqual(ticks.first, 0)
            XCTAssertEqual(ticks.last, 99)
            XCTAssertTrue(ticks.contains(active), "\(active) \(ticks)")
        }
        XCTAssertEqual(TerminalChatRail.capacity(listHeight: 2_000, pitch: 11), 20)
        XCTAssertEqual(TerminalChatRail.capacity(listHeight: 20, pitch: 11), 3)
    }

    func testActivePromptOwnsTheTopOfTheViewport() {
        let entries = [agent("a0"), user("u1"), agent("a1"), user("u2"), agent("a2")]
        XCTAssertEqual(TerminalChatRail.activePrompt(topRowID: "a1", in: entries), "u1")
        XCTAssertEqual(TerminalChatRail.activePrompt(topRowID: "u2", in: entries), "u2")
        XCTAssertEqual(TerminalChatRail.activePrompt(topRowID: "a0", in: entries), "u1", "ilk mesajın üstü ilk mesajındır")
        XCTAssertNil(TerminalChatRail.activePrompt(topRowID: "yok", in: entries))
        XCTAssertEqual(TerminalChatRail.neighbours(of: 1, count: 10, radius: 3), 0..<5)
        XCTAssertEqual(TerminalChatRail.neighbours(of: 9, count: 10, radius: 3), 6..<10)
    }

    // MARK: - Durum ve sütun

    func testStage() {
        func stage(_ supports: Bool, _ transcript: Bool, _ loaded: Bool, rows: Bool = false, ended: Bool = false) -> TerminalChatStage {
            .resolve(supportsChat: supports, hasTranscript: transcript, isLoaded: loaded, hasRows: rows, sourceEnded: ended)
        }
        XCTAssertEqual(stage(false, false, false), .noConversation)
        XCTAssertEqual(stage(true, false, false), .empty, "Codex kimliğini ilk mesajla alır")
        XCTAssertEqual(stage(true, true, false), .loading)
        XCTAssertEqual(stage(true, true, false, ended: true), .missing)
        XCTAssertEqual(stage(true, true, true), .empty)
        XCTAssertEqual(stage(true, false, false, rows: true), .conversation, "ilk mesajın bekleyen balonu")
    }

    func testColumnIsCentredAndLeavesRoomForTheRail() {
        let wide = TerminalChatColumn(available: 1_000, maximum: 736, gutter: 16, reserved: 36)
        XCTAssertEqual(wide, .init(available: 1_000, maximum: 736, gutter: 16))
        XCTAssertEqual([wide.leading, wide.width, wide.trailing], [132, 736, 132])

        let tight = TerminalChatColumn(available: 700, maximum: 736, gutter: 16, reserved: 36)
        XCTAssertEqual([tight.leading, tight.width, tight.trailing], [16, 648, 36])
        let full = TerminalChatColumn(available: 1_000, maximum: .infinity, gutter: 16)
        XCTAssertEqual(full.width, 968)
        XCTAssertEqual(TerminalChatColumn(available: 10, maximum: 736, gutter: 16).width, 0)
    }
}
