import AppKit
import Foundation
import LumiKit
import XCTest
@testable import LumiTerminal

/// Karar 217: `/branch` konuşmayı yeni bir oturuma taşır. Olay dizileri gerçek
/// claude 2.1.358'in hook günlüğünden alındı.
@MainActor
final class TerminalSessionClaudeBranchTests: XCTestCase {
    private let original = "11111111-1111-4111-8111-111111111111"
    private let branch = "22222222-2222-4222-8222-222222222222"
    private let second = "33333333-3333-4333-8333-333333333333"
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-branch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testBranchMovesTheTerminalToTheNewConversation() async throws {
        let (session, spy) = try makeSession()
        send(session, .sessionEnd, original, reason: "resume")
        send(session, .sessionStart, branch, source: "fork")
        send(session, .userPromptSubmit, branch)

        await settle(spy, changes: 1)
        XCTAssertEqual(session.meta.claudeSessionID, branch)
        XCTAssertEqual(spy.claudeSessionIDs, [branch])
    }

    /// Compact aynı oturumda sürer; dalın kimliği yerinde kalır.
    func testCompactAfterBranchKeepsTheBranch() async throws {
        let (session, spy) = try makeSession()
        send(session, .sessionEnd, original, reason: "resume")
        send(session, .sessionStart, branch, source: "fork")
        send(session, .sessionStart, branch, source: "compact")
        send(session, .postCompact, branch)
        send(session, .userPromptSubmit, branch)

        await settle(spy, changes: 1)
        XCTAssertEqual(spy.claudeSessionIDs, [branch])
    }

    /// `claude -p --resume <id> --fork-session` Bash aracında da `fork` bildirir,
    /// ama terminalin oturumu kapanmamıştır ve kayıtları `sdk-cli`'dir.
    func testNestedForkDoesNotTakeOverTheTerminal() async throws {
        let (session, spy) = try makeSession()
        try writeTranscript(branch, forkedFrom: original, entrypoint: "sdk-cli")
        for kind in [AgentHookEventKind.sessionStart, .userPromptSubmit, .stop] {
            send(session, kind, branch, source: kind == .sessionStart ? "fork" : nil)
        }
        send(session, .sessionEnd, branch, reason: "other")
        // İç içe `claude -p --resume <aynı oturum>` da oturumu kapatmış görünür.
        send(session, .sessionEnd, original, reason: "other")
        send(session, .sessionStart, branch, source: "fork")

        await settle(spy, changes: 0)
        XCTAssertEqual(session.meta.claudeSessionID, original)
        XCTAssertTrue(spy.claudeSessionIDs.isEmpty)
    }

    /// Dallanmayı kaçırmış terminal sonraki lider olayda toparlanır.
    func testMissedBranchIsRecoveredFromTheTranscript() async throws {
        let (session, spy) = try makeSession()
        try writeTranscript(branch, forkedFrom: original, entrypoint: "cli")
        try writeTranscript(second, forkedFrom: branch, entrypoint: "cli")
        send(session, .preToolUse, second)

        await settle(spy, changes: 1)
        XCTAssertEqual(session.meta.claudeSessionID, second, "dalın dalı da köke bağlanır")
        XCTAssertEqual(spy.claudeSessionIDs, [second])
    }

    func testUnrelatedOrUnreadableTranscriptIsIgnored() async throws {
        let (session, spy) = try makeSession()
        try writeTranscript(branch, forkedFrom: nil, entrypoint: "cli")
        try writeTranscript(second, forkedFrom: "44444444-4444-4444-8444-444444444444", entrypoint: "cli")
        send(session, .userPromptSubmit, branch)
        send(session, .userPromptSubmit, second)
        send(session, .userPromptSubmit, "55555555-5555-4555-8555-555555555555")

        await settle(spy, changes: 0)
        XCTAssertTrue(spy.claudeSessionIDs.isEmpty)
    }

    /// `/resume` ile özgün konuşmaya dönüldükten sonra dalın geç kalan olayı
    /// kimliği geri almaz.
    func testLateEventOfALeftBranchDoesNotReturnToIt() async throws {
        let (session, spy) = try makeSession()
        try writeTranscript(branch, forkedFrom: original, entrypoint: "cli")
        send(session, .sessionEnd, original, reason: "resume")
        send(session, .sessionStart, branch, source: "fork")
        send(session, .sessionEnd, branch, reason: "resume")
        send(session, .sessionStart, original, source: "resume")
        send(session, .stop, branch)

        await settle(spy, changes: 2)
        XCTAssertEqual(spy.claudeSessionIDs, [branch, original])
    }

    // MARK: - Yardımcılar

    private func makeSession() throws -> (TerminalSession, SpyDelegate) {
        let session = try TerminalSession(
            repoPath: directory.path, name: "claude", task: nil, claudeSessionID: original, provider: .claude,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular), ptySpawner: FakePTYSpawner(pty: FakePTY())
        )
        let spy = SpyDelegate()
        session.delegate = spy
        return (session, spy)
    }

    private func send(
        _ session: TerminalSession, _ kind: AgentHookEventKind, _ id: String,
        source: String? = nil, reason: String? = nil
    ) {
        session.applyHookEvent(AgentHookEvent(
            provider: .claude, terminalID: session.id, kind: kind, sessionID: id, source: source, reason: reason,
            transcriptPath: transcript(id).path
        ))
    }

    private func transcript(_ id: String) -> URL { directory.appendingPathComponent("\(id).jsonl") }

    /// Baştaki defter satırları (`uuid`'siz) gerçek dosyadaki gibidir.
    private func writeTranscript(_ id: String, forkedFrom origin: String?, entrypoint: String) throws {
        let fork = origin.map { #","forkedFrom":{"sessionId":"\#($0)","messageUuid":"m"}"# } ?? ""
        let text = """
        {"type":"api-request-route","sessionId":"\(id)"}
        {"type":"user","uuid":"m","sessionId":"\(id)","entrypoint":"\(entrypoint)"\(fork)}

        """
        try Data(text.utf8).write(to: transcript(id))
    }

    /// io kuyruğu + dosya okuması + main sıçraması: beklenen değişim sayısı
    /// görülene dek bekler, ardından fazladan değişime de pay bırakır.
    private func settle(_ spy: SpyDelegate, changes: Int) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while spy.claudeSessionIDs.count < changes, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        try? await Task.sleep(for: .milliseconds(150))
    }
}
