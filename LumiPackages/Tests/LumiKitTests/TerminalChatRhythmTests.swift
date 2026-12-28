import LumiKit
import XCTest

/// Karar 214: satır boşlukları, satırın komşularına bağlı rolü ve küçük biçimler.
final class TerminalChatRhythmTests: XCTestCase {
    private func row(
        _ id: String, _ kind: TerminalChatEntry.Kind = .message, _ author: TerminalChatEntry.Author = .assistant,
        turn: String? = "t1", steer: Bool = false
    ) -> TerminalChatEntry {
        TerminalChatEntry(id: id, author: author, text: "x", timestamp: nil, kind: kind, turnID: turn, isSteer: steer)
    }

    private func user(_ id: String, turn: String? = "t1", steer: Bool = false) -> TerminalChatEntry {
        row(id, .message, .user, turn: turn, steer: steer)
    }

    // MARK: - Boşluk

    func testGapsBetweenRows() {
        typealias Rhythm = TerminalChatRhythm
        let cases: [(TerminalChatEntry, TerminalChatEntry, CGFloat, String)] = [
            (user("u"), row("b", .turnBar), Rhythm.block, "mesaj → çubuk"),
            (row("b", .turnBar), row("a"), Rhythm.block, "çubuk → cevap"),
            (row("b", .turnBar), row("w", .tools), Rhythm.step, "çubuk → ilk iş"),
            (row("b", .turnBar), row("c", .compaction), Rhythm.step, "çubuk → sıkıştırma"),
            (row("p"), row("w", .tools), Rhythm.step, "düzyazı → altındaki iş"),
            (row("w", .tools), row("r", .reasoning), Rhythm.step, "iş → iş"),
            (row("p"), row("q"), Rhythm.step, "düzyazı → düzyazı"),
            (row("w", .tools), row("a"), Rhythm.block, "iş → cevap"),
            (row("g", .agent), row("h", .agent), Rhythm.event, "iki tek satır"),
            (row("a"), row("f", .changedFiles), Rhythm.block, "cevap → değişen dosyalar"),
            (row("a"), user("v", turn: "t2"), Rhythm.block, "cevap → sonraki mesaj"),
            (row("a"), row("z", turn: "t2"), Rhythm.block, "tur sınırı"),
            (row("c", .command, .user), row("n", .notice), Rhythm.step, "komut → çıktısı"),
        ]
        for (above, below, gap, label) in cases {
            XCTAssertEqual(TerminalChatRhythm.gap(above: above, below: below), gap, label)
        }
        XCTAssertEqual(TerminalChatRhythm.gap(above: nil, below: row("a")), 0, "ilk satır")
        XCTAssertEqual(TerminalChatRhythm.gapAboveActivity(after: user("u")), Rhythm.block)
        XCTAssertEqual(TerminalChatRhythm.gapAboveActivity(after: row("w", .tools)), Rhythm.step)
    }

    // MARK: - Rol

    private func roles(_ entries: [TerminalChatEntry], isWorking: Bool, reachesEnd: Bool = true) -> [TerminalChatRowRole] {
        TerminalChatRowRole.roles(for: entries[...], isWorking: isWorking, reachesEnd: reachesEnd)
    }

    func testActionsSitUnderTheLastAnswerOfEachSettledTurn() {
        let entries = [
            user("u1"), row("b1", .turnBar), row("p"), row("w", .tools), row("a1"),
            user("u2", turn: "t2"), row("b2", .turnBar, turn: "t2"), row("a2", turn: "t2"), row("f", .changedFiles, turn: "t2"),
        ]
        XCTAssertEqual(roles(entries, isWorking: false).map(\.answer), [.none, .none, .none, .none, .older, .none, .none, .newest, .none])
        XCTAssertEqual(
            roles(entries, isWorking: true).map(\.answer), [.none, .none, .none, .none, .newest, .none, .none, .none, .none],
            "yürüyen turda eylem yok; son biten cevabınkiler görünür kalır"
        )
        XCTAssertEqual(
            roles(entries, isWorking: false, reachesEnd: false).map(\.answer).filter { $0 == .newest }, [],
            "sohbetin sonu pencerede değil"
        )
    }

    /// İzin beklerken ajan çalışmıyordur ama tur sürer: son sözü çubuk söyler.
    func testTheTurnBarDecidesWhetherTheLastTurnRuns() {
        func bar(_ outcome: TerminalChatTurn.Outcome) -> TerminalChatEntry {
            TerminalChatEntry(
                id: "b", author: .assistant, text: "", timestamp: nil, kind: .turnBar,
                turn: TerminalChatTurn(id: "t1", outcome: outcome), turnID: "t1"
            )
        }
        XCTAssertEqual(roles([bar(.running), row("w", .tools)], isWorking: false).last?.isLive, true)
        XCTAssertEqual(roles([bar(.completed), row("a")], isWorking: true).last?.answer, .newest)
    }

    /// Anlatım cevap değildir ve eylem satırı taşımaz.
    func testNarrationIsNeverTheAnswer() {
        let narration = TerminalChatEntry(id: "n", author: .assistant, text: "x", timestamp: nil, turnID: "t1", isNarration: true)
        XCTAssertEqual(roles([user("u"), row("a"), narration], isWorking: false).map(\.answer), [.none, .newest, .none])
    }

    func testOnlyTheTrailingRunOfTheRunningTurnIsLive() {
        let entries = [row("w1", .tools), row("p"), row("w2", .tools)]
        XCTAssertEqual(roles(entries, isWorking: true).map(\.isLive), [false, false, true])
        XCTAssertEqual(roles(entries, isWorking: true).map(\.isTurnRunning), [true, true, true])
        XCTAssertEqual(roles(entries, isWorking: false).map(\.isLive), [false, false, false])
        XCTAssertEqual(roles(entries + [row("p2")], isWorking: true).map(\.isLive), [false, false, false, false], "düzyazı işi kapatır")
    }

    /// Turu bilinmeyen satırlarda sınır kullanıcının mesajıdır; yönlendirme değildir.
    func testTurnsWithoutIDsStartAtUserMessages() {
        let entries = [
            user("u1", turn: nil), row("a1", turn: nil), user("s", turn: nil, steer: true), row("a2", turn: nil),
            user("u2", turn: nil), row("a3", turn: nil),
        ]
        XCTAssertEqual(roles(entries, isWorking: false).map(\.answer), [.none, .none, .none, .older, .none, .newest])
    }

    // MARK: - Biçimler

    func testTurnTitles() {
        func title(_ outcome: TerminalChatTurn.Outcome, _ ms: Int?) -> String {
            TerminalChatFormat.turnTitle(TerminalChatTurn(id: "t", durationMs: ms, outcome: outcome))
        }
        XCTAssertEqual(title(.completed, 251_000), "Worked for 4m 11s")
        XCTAssertEqual(title(.completed, 29), "Worked for 1s", "saniyeden kısa tur \"0s\" yazmaz")
        XCTAssertEqual(title(.interrupted, 12_000), "Interrupted after 12s")
        XCTAssertEqual(title(.failed, 3_723_000), "Failed after 1h 2m 3s")
        XCTAssertEqual(title(.completed, nil), "Worked", "süre tahmin edilmez")
    }

    func testThoughtAndCallFormats() {
        let start = Date(timeIntervalSince1970: 0)
        func thought(_ seconds: TimeInterval?) -> String {
            TerminalChatFormat.thoughtTitle(TerminalChatReasoning(
                id: "t", text: "x", startedAt: start, endedAt: seconds.map { start.addingTimeInterval($0) }
            ))
        }
        XCTAssertEqual(thought(12), "Thought for 12s")
        XCTAssertEqual(thought(0.2), "Thought for 1s")
        XCTAssertEqual(thought(nil), "Thought")
        XCTAssertEqual(TerminalChatFormat.callDuration(milliseconds: 850), "850ms")
        XCTAssertEqual(TerminalChatFormat.callDuration(milliseconds: 63_000), "1m 3s")
        let call = TerminalChatToolCall(id: "c", name: "Bash", label: "x", exitCode: 1, durationMs: 4_200)
        XCTAssertEqual(TerminalChatFormat.callMetadata(call).exit, "exit 1")
        XCTAssertEqual(TerminalChatFormat.callMetadata(call).duration, "4s")
        XCTAssertNil(TerminalChatFormat.callMetadata(TerminalChatToolCall(id: "c", name: "Bash", label: "x", exitCode: 0)).exit)
    }

    func testCompactionTitlesUseWhatIsKnown() {
        XCTAssertEqual(TerminalChatFormat.compactionTitle(.init(preTokens: 152_000)), "Context compacted · from 152k tokens")
        XCTAssertEqual(TerminalChatFormat.compactionTitle(.init(postTokens: 9_800)), "Context compacted · now 9.8k tokens")
        XCTAssertEqual(TerminalChatFormat.compactionTitle(.init()), "Context compacted")
    }

    func testOnlyLongMessagesAreFoldCandidates() {
        XCTAssertFalse(TerminalChatMessageFold.isCandidate(String(repeating: "a", count: 600)))
        XCTAssertTrue(TerminalChatMessageFold.isCandidate(String(repeating: "a", count: 601)))
        XCTAssertFalse(TerminalChatMessageFold.isCandidate("1\n2\n3\n4\n5\n6\n7\n8"))
        XCTAssertTrue(TerminalChatMessageFold.isCandidate("1\n2\n3\n4\n5\n6\n7\n8\n9"))
    }

    // MARK: - Fark vurgusu

    private func hunk(_ lines: [(DiffLine.Kind, String)]) -> DiffHunk {
        DiffHunk(header: "", lines: lines.map { DiffLine(kind: $0.0, oldLineNumber: nil, newLineNumber: nil, text: $0.1) })
    }

    func testChangedCharactersOfPairedLinesAreMarked() {
        let ranges = TerminalChatDiffEmphasis.ranges(in: hunk([
            (.context, "a"), (.deletion, "let limit = 300"), (.addition, "let limit = 450"),
        ]))
        XCTAssertEqual(ranges, [1: 12..<14, 2: 12..<14])
    }

    func testRewrittenOrUnpairedLinesAreNotMarked() {
        XCTAssertEqual(TerminalChatDiffEmphasis.ranges(in: hunk([(.deletion, "abc"), (.addition, "xyz")])), [:])
        XCTAssertEqual(TerminalChatDiffEmphasis.ranges(in: hunk([(.deletion, "abcd"), (.addition, "abce"), (.addition, "f")])), [:])
        XCTAssertEqual(TerminalChatDiffEmphasis.ranges(in: hunk([(.addition, "abc")])), [:])
    }

    // MARK: - Bildirim alıntısı

    func testCalloutsAreRecognizedByTheirFirstLine() throws {
        let quote: [MarkdownBlock] = [.paragraph([.text("[!WARNING]"), .softBreak, .text("Dikkat")]), .paragraph([.text("ek")])]
        let callout = try XCTUnwrap(MarkdownCallout(quote: quote))
        XCTAssertEqual(callout.kind, .warning)
        XCTAssertEqual(callout.blocks, [.paragraph([.text("Dikkat")]), .paragraph([.text("ek")])])
        XCTAssertNil(MarkdownCallout(quote: [.paragraph([.text("düz alıntı")])]))
        XCTAssertNil(MarkdownCallout(quote: [.paragraph([.text("[!OTHER]")])]))
    }

    func testCodeLanguageTitles() {
        XCTAssertEqual(MarkdownCodeLanguage.title(for: "ts"), "TypeScript")
        XCTAssertEqual(MarkdownCodeLanguage.title(for: "zsh"), "Shell")
        XCTAssertEqual(MarkdownCodeLanguage.title(for: "zig"), "zig")
        XCTAssertNil(MarkdownCodeLanguage.title(for: nil))
    }
}
