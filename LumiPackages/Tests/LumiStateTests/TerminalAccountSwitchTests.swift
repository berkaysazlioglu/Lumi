import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 191 — terminal başına Claude hesabı: görünürlük kuralları, geçiş,
/// global seçimin değişmemesi, hazır olmayan hedefte reddedip terminali
/// eski hesabıyla bırakmak.
@MainActor
final class TerminalAccountSwitchTests: XCTestCase {
    private var service: FakeTerminalService!
    private var accountService: FakeClaudeAccountService!
    private var toasts: ToastStore!
    private var terminals: TerminalListStore!
    private var accounts: ClaudeAccountStore!

    private static let work = ClaudeAccount(
        id: "work", email: "me@company.dev",
        createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast
    )
    private static let stale = ClaudeAccount(
        id: "stale", email: "old@company.dev",
        createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast
    )

    override func setUp() async throws {
        toasts = ToastStore(autoDismissAfter: 60)
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: toasts)
        terminals.start()
        accountService = FakeClaudeAccountService(snapshot: ClaudeAccountsSnapshot(
            accounts: [Self.work, Self.stale], selection: .systemDefault, systemDefaultEmail: "me@personal.dev",
            statuses: ["stale": .needsReauthentication],
            configDirectories: ["work": "/w/home", "stale": "/s/home"]
        ))
        accounts = ClaudeAccountStore(service: accountService, toasts: toasts)
        await accounts.load()
    }

    private func spawn(_ command: String?) throws -> TerminalMeta {
        try XCTUnwrap(terminals.spawn(in: "/repo", command: command))
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 200 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    // MARK: - Görünürlük

    func testControlAppearsOnlyForLumiStartedClaudeWithManagedAccounts() throws {
        let claude = try spawn("claude --model opus")
        let bash = try spawn(nil)
        let codex = try spawn("codex")
        let customModel = try spawn("source \"/u/.claude/lumi-models/qwen.env\" && claude")
        var adopted = claude
        adopted.isClaudeSessionAdopted = true

        XCTAssertTrue(accounts.canSwitchAccount(of: claude))
        XCTAssertFalse(accounts.canSwitchAccount(of: bash), "düz shell'in ortamı Lumi'nin değil")
        XCTAssertFalse(accounts.canSwitchAccount(of: codex))
        XCTAssertFalse(accounts.canSwitchAccount(of: customModel), "özel model OAuth kullanmaz")
        XCTAssertFalse(accounts.canSwitchAccount(of: adopted), "elle başlatılmış claude")
    }

    func testSingleAccountChangesNothing() async throws {
        await accountService.seed(ClaudeAccountsSnapshot(accounts: [], selection: .systemDefault))
        await accounts.load()
        XCTAssertFalse(accounts.canSwitchAccount(of: try spawn("claude")))
    }

    // MARK: - Geçiş

    func testSwitchRestartsOnlyThatTerminalAndKeepsTheGlobalSelection() async throws {
        let meta = try spawn("claude")
        let other = try spawn("claude")

        let switched = await accounts.switchTerminal(meta.id, to: .account("work"), in: terminals)

        XCTAssertTrue(switched)
        XCTAssertEqual(service.claudeRestarts.map(\.id), [meta.id])
        XCTAssertEqual(service.claudeRestarts.first?.configDirectory, "/w/home")
        let selections = await accountService.selections
        XCTAssertTrue(selections.isEmpty, "global seçim değişmez")
        XCTAssertEqual(accounts.selection, .systemDefault)
        await waitUntil { terminals.terminals.first { $0.id == meta.id }?.claudeConfigDir == "/w/home" }
        XCTAssertEqual(terminals.terminals.first { $0.id == meta.id }?.claudeConfigDir, "/w/home",
                       "kart yerinde kalır, yalnız hesabı değişir")
        XCTAssertNil(terminals.terminals.first { $0.id == other.id }?.claudeConfigDir)
        XCTAssertEqual(terminals.terminals.map(\.id), [meta.id, other.id], "sıra korunur")
        XCTAssertEqual(accounts.terminalSelection(of: terminals.liveMeta(meta.id)!), .account("work"))
    }

    func testSwitchingBackToSystemDefaultPassesNoDirectory() async throws {
        let meta = try spawn("claude")
        _ = await accounts.switchTerminal(meta.id, to: .account("work"), in: terminals)
        _ = await accounts.switchTerminal(meta.id, to: .systemDefault, in: terminals)
        XCTAssertEqual(service.claudeRestarts.map(\.configDirectory), ["/w/home", nil])
    }

    func testANotReadyAccountIsRefusedAndTheTerminalKeepsItsAccount() async throws {
        let meta = try spawn("claude")
        XCTAssertEqual(accounts.switchUnavailableReason(.account("stale")), "Sign in again in Settings ▸ Accounts")

        let switched = await accounts.switchTerminal(meta.id, to: .account("stale"), in: terminals)

        XCTAssertFalse(switched)
        XCTAssertTrue(service.claudeRestarts.isEmpty, "claude'a dokunulmaz")
        XCTAssertNil(terminals.liveMeta(meta.id)?.claudeConfigDir)
        XCTAssertEqual(toasts.toasts.last?.kind, .error)
    }

    func testAFailedRestartLeavesTheTerminalOnItsOldAccount() async throws {
        let meta = try spawn("claude")
        service.failClaudeRestarts = true

        let switched = await accounts.switchTerminal(meta.id, to: .account("work"), in: terminals)

        XCTAssertFalse(switched)
        XCTAssertNil(terminals.liveMeta(meta.id)?.claudeConfigDir)
        XCTAssertEqual(toasts.toasts.last?.kind, .error)
    }

    func testSwitchingToTheCurrentAccountIsANoOp() async throws {
        let meta = try spawn("claude")
        let switched = await accounts.switchTerminal(meta.id, to: .systemDefault, in: terminals)
        XCTAssertTrue(switched)
        XCTAssertTrue(service.claudeRestarts.isEmpty)
    }

    func testWorkingOrDecidingTerminalsNeedConfirmation() throws {
        let meta = try spawn("claude")
        XCTAssertFalse(terminals.isBusyForRestart(meta.id))
        var working = meta
        working.status = .working
        service.replaceSpawnedMeta(working)
        XCTAssertTrue(terminals.isBusyForRestart(meta.id))
    }

    // MARK: - Karar 191 eki: devam / yeni oturum

    func testContinueKeepsTheConversationAndNewSessionGetsALumiOwnedID() async throws {
        let meta = try spawn("claude")
        let original = try XCTUnwrap(meta.claudeSessionID)

        _ = await accounts.switchTerminal(meta.id, to: .account("work"), continuesSession: true, in: terminals)
        XCTAssertEqual(service.claudeRestarts.last?.continuesSession, true)
        XCTAssertEqual(terminals.liveMeta(meta.id)?.claudeSessionID, original, "aynı konuşma")

        _ = await accounts.switchTerminal(meta.id, to: .systemDefault, continuesSession: false, in: terminals)
        XCTAssertEqual(service.claudeRestarts.last?.continuesSession, false)
        let fresh = try XCTUnwrap(terminals.liveMeta(meta.id)?.claudeSessionID)
        XCTAssertNotEqual(fresh, original, "yeni oturumun kimliği Lumi'nin")
        await waitUntil { terminals.terminals.first { $0.id == meta.id }?.claudeSessionID == fresh }
        XCTAssertEqual(terminals.terminals.first { $0.id == meta.id }?.claudeSessionID, fresh,
                       "store kopyası (chat görünümü, telefon köprüsü) yeni oturuma geçer")
    }

    func testAFailedNewSessionChangesNeitherAccountNorConversation() async throws {
        let meta = try spawn("claude")
        service.failClaudeRestarts = true

        _ = await accounts.switchTerminal(meta.id, to: .account("work"), continuesSession: false, in: terminals)

        XCTAssertEqual(terminals.liveMeta(meta.id)?.claudeSessionID, meta.claudeSessionID)
        XCTAssertNil(terminals.liveMeta(meta.id)?.claudeConfigDir)
    }

    func testDialogStateReflectsConversationTaskAndBusyState() throws {
        let meta = try spawn("claude")
        let dialog = try XCTUnwrap(accounts.switchDialog(for: meta.id, to: .account("work"), in: terminals))
        XCTAssertTrue(dialog.canContinue)
        XCTAssertTrue(dialog.offersNewSession)
        XCTAssertFalse(dialog.isBusy)
        XCTAssertNil(accounts.switchDialog(for: meta.id, to: .systemDefault, in: terminals), "aynı hesap no-op")

        terminals.setCardBadge("DEMO-1", for: meta.id)
        let taskDialog = try XCTUnwrap(accounts.switchDialog(for: meta.id, to: .account("work"), in: terminals))
        XCTAssertFalse(taskDialog.offersNewSession, "yeni oturum task bağlamını koparır")
    }
}
