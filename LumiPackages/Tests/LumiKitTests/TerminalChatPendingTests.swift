import Foundation
import XCTest
@testable import LumiKit

/// Karar 192: pending echo emekliliği ve composer güvenlik kapısı.
final class TerminalChatPendingTests: XCTestCase {
    private func user(_ id: String, _ text: String, images: Int = 0) -> TerminalChatEntry {
        TerminalChatEntry(
            id: id, author: .user, text: text, timestamp: nil,
            images: (0..<images).map { TerminalChatImage(id: "\(id)#\($0)") }
        )
    }

    private func assistant(_ id: String) -> TerminalChatEntry {
        TerminalChatEntry(id: id, author: .assistant, text: "ok", timestamp: nil)
    }

    private func pending(_ text: String, after baseline: String?, images: [String] = [],
                         current: [TerminalChatPending] = []) -> [TerminalChatPending] {
        TerminalChatPendingEchoes.appending(
            current, id: "p\(current.count)", text: text, imagePaths: images, sessionID: "s", baselineEntryID: baseline
        )
    }

    func testPendingRetiresWhenItsTextLandsAfterTheBaseline() {
        let echoes = pending("selam  dünya", after: "a1")
        XCTAssertEqual(TerminalChatPendingEchoes.retiring(echoes, entries: [user("u0", "selam dünya"), assistant("a1")]).count, 1,
                       "tabandan ÖNCEKİ aynı metin sayılmaz")
        XCTAssertEqual(TerminalChatPendingEchoes.retiring(echoes, entries: [assistant("a1"), user("u1", "selam\ndünya")]), [])
    }

    func testQueuedMessagesMergedIntoOneTurnRetireTogether() {
        var echoes = pending("birinci", after: "a1")
        echoes = pending("ikinci", after: "a1", current: echoes)
        let merged = user("u1", "birinci\nikinci")
        XCTAssertEqual(TerminalChatPendingEchoes.retiring(echoes, entries: [assistant("a1"), merged]), [])
    }

    func testSameTextTwiceNeedsTwoLandings() {
        var echoes = pending("evet", after: "a1")
        echoes = pending("evet", after: "a1", current: echoes)
        let once = TerminalChatPendingEchoes.retiring(echoes, entries: [assistant("a1"), user("u1", "evet")])
        XCTAssertEqual(once.map(\.id), ["p1"])
    }

    func testImageOnlyMessageRetiresOnTheFirstImageTurnAndPlaceholderTextStillMatches() {
        let imageOnly = pending("", after: nil, images: ["/tmp/a.png"])
        XCTAssertEqual(TerminalChatPendingEchoes.retiring(imageOnly, entries: [user("u1", "")]).count, 1)
        XCTAssertEqual(TerminalChatPendingEchoes.retiring(imageOnly, entries: [user("u1", "", images: 1)]), [])
        let withText = pending("bu ne", after: nil, images: ["/tmp/a.png"])
        let landed = TerminalChatEntry(id: "u2", author: .user, text: "bu ne", timestamp: nil, copyText: "[Image #1] bu ne")
        XCTAssertEqual(TerminalChatPendingEchoes.retiring(withText, entries: [landed]), [])
    }

    func testMissingBaselineCountsTheWholeList() {
        let echoes = pending("merhaba", after: "gone")
        XCTAssertEqual(TerminalChatPendingEchoes.retiring(echoes, entries: [user("u1", "merhaba")]), [])
    }

    func testSlashCommandsAndEmptyMessagesAreNotEchoed() {
        XCTAssertFalse(TerminalChatPendingEchoes.shouldEcho(text: "/clear", imageCount: 0))
        XCTAssertFalse(TerminalChatPendingEchoes.shouldEcho(text: "  ", imageCount: 0))
        XCTAssertTrue(TerminalChatPendingEchoes.shouldEcho(text: "", imageCount: 1))
        XCTAssertTrue(TerminalChatPendingEchoes.shouldEcho(text: "selam", imageCount: 0))
    }

    func testPendingEntriesAreDimmedUserBubblesWithTheirImages() {
        let entries = TerminalChatPendingEchoes.entries(for: pending("selam", after: nil, images: ["/tmp/a.png"]))
        XCTAssertEqual(entries.first?.isPending, true)
        XCTAssertEqual(entries.first?.author, .user)
        XCTAssertEqual(entries.first?.images.first?.candidatePaths, ["/tmp/a.png"])
    }

    // MARK: - Güvenlik kapısı

    private func meta(provider: AgentProvider?, session: String?, status: TerminalStatus = .idle) -> TerminalMeta {
        TerminalMeta(id: TerminalID(), name: "t", repoPath: "/r", createdAt: Date(), status: status,
                     claudeSessionID: session, provider: provider)
    }

    func testComposerGate() {
        typealias Gate = TerminalChatComposerAvailability
        XCTAssertEqual(Gate.evaluate(meta: nil, isAwaitingDecision: false), .agentNotRunning)
        XCTAssertEqual(Gate.evaluate(meta: meta(provider: nil, session: "s"), isAwaitingDecision: false), .agentNotRunning)
        XCTAssertEqual(Gate.evaluate(meta: meta(provider: .codex, session: nil), isAwaitingDecision: false), .ready(isWorking: false), "Codex kimliği ilk turn'de gelir")
        XCTAssertEqual(Gate.evaluate(meta: meta(provider: .claude, session: nil), isAwaitingDecision: false), .agentNotRunning)
        XCTAssertEqual(Gate.evaluate(meta: meta(provider: .claude, session: "s"), isAwaitingDecision: true), .awaitingDecision)
        XCTAssertEqual(Gate.evaluate(meta: meta(provider: .claude, session: "s", status: .working), isAwaitingDecision: false),
                       .ready(isWorking: true))
        XCTAssertTrue(Gate.ready(isWorking: false).acceptsInput)
        XCTAssertFalse(Gate.awaitingDecision.acceptsInput)
    }
}
