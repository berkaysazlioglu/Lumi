import AppKit
import LumiKit
import LumiTestSupport
import SwiftUI
import XCTest
@testable import LumiState
@testable import LumiUI

/// Karar 214: sohbet satırlarının yerleşimi ve açık/kapalı hafızası.
@MainActor
final class TerminalChatRowTests: XCTestCase {
    private static let width: CGFloat = 736
    private let terminalID = TerminalID()
    private var fixture: ShellContextFixture!

    override func setUp() async throws {
        _ = NSApplication.shared
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
        Theme.Chat.apply(TerminalChatPreferences())
    }

    private var disclosures: TerminalChatDisclosures { fixture.context.terminalChat.disclosures(for: terminalID) }

    private func host(_ view: some View) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(
            view.frame(width: Self.width).environment(\.chatTerminalID, terminalID).environment(\.shell, fixture.context)
        ))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func height(_ entry: TerminalChatEntry, role: TerminalChatRowRole = .init()) -> CGFloat {
        host(TerminalChatRow(
            entry: entry, role: role, highlight: nil, isCurrentMatch: false,
            documents: TerminalChatDocumentCache(), columnWidth: Self.width
        )).fittingSize.height
    }

    // MARK: - Yığın

    /// Boşluk satırın değeridir; `ChatRowPositions` onu dışarıda bırakarak yazar.
    func testStackUsesEachRowsOwnGapAndReportsExactPositions() {
        let positions = ChatRowPositions()
        let gaps: [CGFloat] = [99, 6, 16]
        let view = host(ChatRowStack(positions: positions) {
            ForEach(0..<3, id: \.self) { index in
                Color.red.frame(height: 10)
                    .layoutValue(key: ChatRowStack.RowID.self, value: "r\(index)")
                    .layoutValue(key: ChatRowStack.GapAbove.self, value: gaps[index])
            }
            Color.red.frame(height: 10)
        })
        XCTAssertEqual(view.fittingSize.height, 40 + 6 + 16 + Theme.Chat.gap(TerminalChatRhythm.block), "ilk satırın üstünde boşluk yok")
        XCTAssertEqual(positions.snapshot.rows, [
            .init(id: "r0", minY: 0, maxY: 10), .init(id: "r1", minY: 16, maxY: 26), .init(id: "r2", minY: 42, maxY: 52),
        ])
    }

    // MARK: - Uzun mesaj

    private func user(_ text: String) -> TerminalChatEntry {
        TerminalChatEntry(id: "u", author: .user, text: text, timestamp: nil, turnID: "t")
    }

    func testLongMessageFoldsAndRemembersBeingOpened() {
        let long = user((0..<40).map { "Line \($0)" }.joined(separator: "\n"))
        let folded = height(long)
        let chrome = Theme.Chat.bubblePaddingY * 2 + Theme.Chat.rowHeight + Theme.Spacing.xs
        XCTAssertEqual(folded, Theme.Chat.bubbleFoldHeight + chrome, accuracy: 1)

        disclosures.set("t/u/full", isOpen: true)
        XCTAssertGreaterThan(height(long), folded * 3)
    }

    /// Kurala uyan ama yerleşince sığan mesaj katlanmaz.
    func testCandidateThatFitsIsNotFolded() {
        let text = String(repeating: "word ", count: 125)
        XCTAssertTrue(TerminalChatMessageFold.isCandidate(text))
        let candidate = height(user(text))
        disclosures.set("t/u/full", isOpen: true)
        XCTAssertLessThan(candidate, height(user(text)), "`Show less` düğmesi yalnız açılmış mesajdadır")
    }

    // MARK: - Araç satırı

    private func call(_ id: String, output: String) -> TerminalChatToolCall {
        TerminalChatToolCall(id: id, name: "Bash", label: "ls", detail: "ls", output: output, category: .command, isFinished: true)
    }

    func testRunRowOpensFromTheStoreAndShowsItsMembers() {
        let entry = TerminalChatEntry(
            id: "r", author: .assistant, text: "", timestamp: nil, kind: .tools,
            tools: [call("a", output: "1"), call("b", output: "2")], turnID: "t"
        )
        let closed = height(entry)
        XCTAssertEqual(closed, Theme.Chat.rowHeight, "kapalı satır tek satırdır")
        disclosures.set("t/r", isOpen: true)
        XCTAssertEqual(height(entry), closed + Theme.Spacing.xxs + Theme.Chat.lineRowHeight * 2)
        disclosures.set("t/r/call:a", isOpen: true)
        XCTAssertGreaterThan(height(entry), closed + Theme.Chat.lineRowHeight * 3)
        XCTAssertTrue(disclosures.hasOpen(prefix: "t/"), "okurun açtığı satır turun katlanmasını durdurur")
    }

    /// Tek komutluk satır açılınca komutun çıktısı da görünür.
    func testLoneCommandOpensWithItsOutput() {
        let entry = TerminalChatEntry(
            id: "r", author: .assistant, text: "", timestamp: nil, kind: .tools, tools: [call("a", output: "1")], turnID: "t"
        )
        disclosures.set("t/r", isOpen: true)
        XCTAssertGreaterThan(height(entry), Theme.Chat.rowHeight + Theme.Chat.lineRowHeight + Theme.Spacing.xl)
    }

    /// Uygulanan düzenleme dosya başına karttır; hatalı çağrı düz satır kalır.
    func testOnlyAppliedEditsBecomeCards() throws {
        let diff = try XCTUnwrap(TerminalChatDiff.result(["type": "create", "content": "a"]))
        var edit = TerminalChatToolCall(id: "e", name: "Edit", label: "a.swift", filePath: "/a.swift", diff: diff, category: .fileChange)
        XCTAssertEqual(TerminalChatRunMembers.changes(of: edit).map(\.path), ["/a.swift"])
        edit.changes = ["/a", "/b"].map { TerminalChatFileChange(path: $0, kind: .edited, diff: diff) }
        XCTAssertEqual(TerminalChatRunMembers.changes(of: edit).map(\.path), ["/a", "/b"])
        edit.isError = true
        XCTAssertEqual(TerminalChatRunMembers.changes(of: edit), [])
        edit.category = .command
        XCTAssertEqual(TerminalChatRunMembers.changes(of: edit).count, 2, "dosya değiştiren komut")
        XCTAssertEqual(TerminalChatEditCard.patchText(diff), "+a")
    }

    /// Soru kendi satırındadır; cevabı gelince beklemeyi bırakır.
    func testQuestionsHaveTheirOwnRow() throws {
        let call = TerminalChatToolCall(id: "q", name: "AskUserQuestion", label: "Which one?", detail: "Which one?\nWhy?")
        let entry = TerminalChatEntry(id: "q", author: .assistant, text: "", timestamp: nil, kind: .tools, tools: [call], turnID: "t")
        XCTAssertEqual(TerminalChatQuestionRow.question(in: entry)?.id, "q")
        XCTAssertNil(TerminalChatQuestionRow.question(in: user("x")))
        XCTAssertEqual(TerminalChatQuestionRow.title(isPending: true, hasQuestion: true), "Awaiting user input:")
        XCTAssertEqual(TerminalChatQuestionRow.title(isPending: false, hasQuestion: true), "Asked:")
        let closed = height(entry)
        disclosures.set("t/q", isOpen: true)
        XCTAssertGreaterThan(height(entry), closed + Theme.Chat.actionRowHeight * 2)
    }

    // MARK: - Cevap

    /// Eylemlerin yeri yalnız biten turun cevabında ayrılır.
    func testActionRowTakesSpaceOnlyUnderAnAnswer() {
        let entry = TerminalChatEntry(id: "a", author: .assistant, text: "Done.", timestamp: nil)
        let actions = Theme.Chat.actionRowTop + Theme.Chat.actionRowHeight
        XCTAssertEqual(height(entry, role: .init(answer: .newest)), height(entry) + actions)
        XCTAssertEqual(height(entry, role: .init(answer: .older)), height(entry) + actions)
    }

    // MARK: - Yazı ayarları

    func testAppearanceDrivesTheTextTokens() {
        XCTAssertEqual(Theme.Chat.bodySize.points, 13)
        XCTAssertEqual(Theme.Chat.metaSize.points, 12)
        XCTAssertEqual(Theme.Chat.columnWidth, Theme.scaled(736))
        XCTAssertEqual(Theme.Chat.lineSpacing, 4, "13 × 1,5 → 20pt satır")

        var preferences = TerminalChatPreferences()
        preferences.textSize = 28
        preferences.codeSize = 20
        preferences.width = .full
        Theme.Chat.apply(preferences)
        XCTAssertEqual(Theme.Chat.bodySize.points, 28)
        XCTAssertEqual(Theme.Chat.codeSize.points, 20)
        XCTAssertLessThan(Theme.Chat.metaSize.points, 20, "etiketler 12–20 tabanında kalır")
        XCTAssertEqual(Theme.Chat.columnWidth, .infinity)
    }

    // MARK: - Saat

    /// Saniye geçince kutu değişmez: liste yeniden yerleşmez.
    func testClockKeepsItsBoxWhileTheTextChanges() {
        let start = Date(timeIntervalSince1970: 0)
        let clock = ClockLabelView()
        clock.configure(prefix: "Working for", startedAt: start, font: .systemFont(ofSize: 13), color: .white)
        XCTAssertEqual(clock.text(at: start.addingTimeInterval(59)), "Working for 59s")
        XCTAssertEqual(clock.text(at: start.addingTimeInterval(61)), "Working for 1m 1s")
        let bar = TerminalChatTurnBar(turn: TerminalChatTurn(id: "t", startedAt: start))
        XCTAssertEqual(host(bar).fittingSize.height, Theme.Chat.rowHeight)
    }

    func testTimestampsNameTheDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 15)))
        func text(_ daysAgo: Int) throws -> String {
            TerminalChatTimestamp.text(try XCTUnwrap(calendar.date(byAdding: .day, value: -daysAgo, to: now)), now: now, calendar: calendar)
        }
        let time = now.formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(try text(0), time)
        XCTAssertEqual(try text(1), "Yesterday \(time)")
        XCTAssertTrue(try text(20).hasSuffix(", \(time)"))
        XCTAssertFalse(try text(20).contains("2026"))
        XCTAssertTrue(try text(400).contains("2025"))
    }
}
