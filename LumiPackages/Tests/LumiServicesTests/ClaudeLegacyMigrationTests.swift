import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiServices

/// Karar 190 — karar 56 verisinden hesap başına home'lara tek seferlik geçiş:
/// her dal (yüzeyde hesap var/yok, snapshot var/yok, Keychain okunamıyor,
/// dışarıdan login, tohumlama başarısız, yeniden çalıştırma).
final class ClaudeLegacyMigrationTests: XCTestCase {
    private var sandbox: ClaudeProfileSandbox!
    private var keychain: FakeKeychain!
    private var config: FakeConfigService!
    private let user = "tester"
    private let plain = ClaudeAuthLocations.legacyKeychainService
    private let managed = ClaudeAuthLocations.managedKeychainService
    private let workID = "AAAAAAAA-1111-2222-3333-444444444444"
    private var workAccount: ClaudeAccount {
        ClaudeAccount(id: workID, email: "me@company.dev", organizationUUID: "org-work",
                      createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast)
    }

    override func setUp() async throws {
        sandbox = try ClaudeProfileSandbox()
        keychain = FakeKeychain()
        config = FakeConfigService()
    }

    override func tearDown() async throws {
        sandbox.cleanUp()
    }

    private func makeService() -> ClaudeAccountService {
        ClaudeAccountService(
            config: config, paths: sandbox.paths, keychain: keychain, runner: FakeEnvironmentProcessRunner(),
            locator: FakeBinaryLocator(), environment: ["USER": user], userHome: sandbox.userHome
        )
    }

    private var userScoped: String {
        ClaudeAuthLocations.scopedKeychainService(configDir: sandbox.defaultHome.path)
    }

    private var workScoped: String {
        ClaudeAuthLocations.scopedKeychainService(configDir: sandbox.locations.configDirectory(workID)!)
    }

    /// Karar 56 sahası: hesap kaydı + Keychain deposu + `auth/oauth-account.json`.
    private func seedLegacyAccount(token: String?, selected: Bool) async throws {
        let account = workAccount
        try await config.updateConfig {
            $0.claudeAccounts = [account]
            $0.claudeAccountSelection = selected ? .account(account.id) : .systemDefault
        }
        if let token {
            await keychain.seed(ClaudeProfileSandbox.credentials(token, email: "me@company.dev"),
                                service: managed, account: workID)
        }
        try sandbox.write(#"{"emailAddress":"me@company.dev"}"#, to: "\(workID)/auth/oauth-account.json",
                          in: sandbox.accountsRoot)
    }

    /// Kullanıcının kendi oturumunun yakalanmış hâli (karar 56 snapshot'ı).
    private func seedSnapshot(complete: Bool = true) async throws {
        await keychain.seed(ClaudeProfileSandbox.credentials("mine"), service: managed, account: "__lumi-system-default__")
        try sandbox.write(
            #"{"hasCredentials":true,"oauthAccount":"{\"emailAddress\":\"me@personal.dev\"}","complete":\#(complete)}"#,
            to: "system-default/snapshot.json", in: sandbox.accountsRoot
        )
    }

    /// Yönetilen hesabın yüzeye materialize edilmiş hâli (üç kanal).
    private func materialize(_ token: String, email: String = "me@company.dev") async {
        let credentials = ClaudeProfileSandbox.credentials(token, email: email)
        await keychain.seed(credentials, service: plain, account: user)
        await keychain.seed(credentials, service: userScoped, account: user)
    }

    private var markerExists: Bool {
        ClaudeProfileFiles.exists(sandbox.accountsRoot.appendingPathComponent(ClaudeLegacyMigration.markerFileName))
    }

    // MARK: - Yüzeyde hesap + snapshot

    func testMaterializedAccountIsMovedHomeAndTheUsersLoginIsRestored() async throws {
        try await seedLegacyAccount(token: "work", selected: true)
        try await seedSnapshot()
        await materialize("work-refreshed")

        let service = makeService()
        await service.prepareAtLaunch()

        let homeToken = await keychain.stored(service: workScoped, account: user)
        XCTAssertEqual(homeToken, ClaudeProfileSandbox.credentials("work-refreshed", email: "me@company.dev"),
                       "CLI'ın tazelediği token geri okunup home'a taşınır")
        let mine = await keychain.stored(service: plain, account: user)
        let mineScoped = await keychain.stored(service: userScoped, account: user)
        XCTAssertEqual(mine, ClaudeProfileSandbox.credentials("mine"), "kullanıcının oturumu geri gelir")
        XCTAssertEqual(mineScoped, ClaudeProfileSandbox.credentials("mine"), "karar 56'nın yazdığı her kanal geri alınır")
        let legacy = await keychain.stored(service: managed, account: workID)
        let snapshot = await keychain.stored(service: managed, account: "__lumi-system-default__")
        XCTAssertNil(legacy)
        XCTAssertNil(snapshot)
        XCTAssertTrue(sandbox.locations.isPrepared(workID))
        XCTAssertTrue(markerExists)
        let selected = await service.selectedConfigDirectory()
        XCTAssertEqual(selected, sandbox.locations.configDirectory(workID), "seçim yeni terminallerin hesabı olarak kalır")
        let state = sandbox.json(sandbox.locations.home(workID)!.appendingPathComponent(".claude.json"))
        XCTAssertEqual((state?["oauthAccount"] as? [String: Any])?["emailAddress"] as? String, "me@company.dev")
    }

    func testWithoutASnapshotTheSurfaceIsNotEmptied() async throws {
        try await seedLegacyAccount(token: "work", selected: true)
        await materialize("work")
        await makeService().prepareAtLaunch()
        let surface = await keychain.stored(service: plain, account: user)
        XCTAssertNotNil(surface, "snapshot yokken yüzey boşaltılmaz (istenmeyen logout olurdu)")
        XCTAssertTrue(markerExists)
    }

    func testAnIncompleteSnapshotIsNotRestored() async throws {
        try await seedLegacyAccount(token: "work", selected: true)
        try await seedSnapshot(complete: false)
        await materialize("work")
        await makeService().prepareAtLaunch()
        let surface = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(surface, ClaudeProfileSandbox.credentials("work", email: "me@company.dev"))
    }

    func testAnExternalLoginOnTheSurfaceIsNeverOverwritten() async throws {
        try await seedLegacyAccount(token: "work", selected: true)
        try await seedSnapshot()
        await materialize("fresh-own-login", email: "me@personal.dev")

        await makeService().prepareAtLaunch()

        let surface = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(surface, ClaudeProfileSandbox.credentials("fresh-own-login", email: "me@personal.dev"))
        let homeToken = await keychain.stored(service: workScoped, account: user)
        XCTAssertEqual(homeToken, ClaudeProfileSandbox.credentials("work", email: "me@company.dev"),
                       "başka kimliğin token'ı hesabın deposuna sızmaz")
        let snapshot = await keychain.stored(service: managed, account: "__lumi-system-default__")
        XCTAssertNil(snapshot, "tüketilen snapshot temizlenir")
    }

    // MARK: - Geçici hatalar ve yeniden çalıştırma

    func testUnreadableKeychainChangesNothingAndIsRetriedLater() async throws {
        try await seedLegacyAccount(token: "work", selected: true)
        try await seedSnapshot()
        await materialize("work")
        await keychain.failReads(service: managed)

        await makeService().prepareAtLaunch()

        let surface = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(surface, ClaudeProfileSandbox.credentials("work", email: "me@company.dev"))
        XCTAssertFalse(markerExists, "işaret yazılmaz — sonraki açılış yeniden dener")
        XCTAssertFalse(sandbox.locations.isPrepared(workID))

        await keychain.allowReads(service: managed)
        await makeService().prepareAtLaunch()
        XCTAssertTrue(markerExists)
        let mine = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(mine, ClaudeProfileSandbox.credentials("mine"))
    }

    func testASeedThatCannotBeReadBackKeepsTheLegacyLogin() async throws {
        try await seedLegacyAccount(token: "work", selected: false)
        await keychain.failReads(service: workScoped)

        let service = makeService()
        await service.prepareAtLaunch()

        let legacy = await keychain.stored(service: managed, account: workID)
        XCTAssertNotNil(legacy, "doğrulanmayan tohum eski veriyi sildirmez")
        XCTAssertFalse(markerExists)
    }

    func testAKeychainThatRefusesTheSeedFallsBackToTheAccountsOwnFile() async throws {
        try await seedLegacyAccount(token: "work", selected: false)
        await keychain.failWrites(service: workScoped)

        await makeService().prepareAtLaunch()

        let file = sandbox.locations.home(workID)!.appendingPathComponent(".credentials.json")
        XCTAssertEqual(sandbox.read(file), ClaudeProfileSandbox.credentials("work", email: "me@company.dev"))
        XCTAssertEqual((ClaudeProfileFiles.posixMode(file) ?? 0) & 0o777, 0o600)
        XCTAssertTrue(markerExists)
    }

    func testAnAccountWithoutStoredCredentialsIsKeptAndNeedsSignIn() async throws {
        try await seedLegacyAccount(token: nil, selected: false)
        let service = makeService()
        await service.prepareAtLaunch()

        let snapshot = await service.accounts()
        XCTAssertEqual(snapshot.accounts.map(\.id), [workID], "hesap silinmez")
        XCTAssertEqual(snapshot.status(of: workID), .needsReauthentication)
        XCTAssertTrue(ClaudeProfileFiles.exists(
            sandbox.accountsRoot.appendingPathComponent("\(workID)/auth/oauth-account.json")
        ), "başarısız hesabın eski verisi durur")
        XCTAssertTrue(markerExists)
    }

    func testMigrationRunsOnceAndRerunsAreNoOps() async throws {
        try await seedLegacyAccount(token: "work", selected: true)
        try await seedSnapshot()
        await materialize("work")
        await makeService().prepareAtLaunch()
        let writes = await keychain.writes.count

        await makeService().prepareAtLaunch()

        let after = await keychain.writes.count
        XCTAssertEqual(after, writes, "ikinci açılış hiçbir şey yazmaz")
    }

    func testNoAccountsMeansNothingIsTouched() async throws {
        await keychain.seed(ClaudeProfileSandbox.credentials("mine"), service: plain, account: user)
        await makeService().prepareAtLaunch()
        let writes = await keychain.writes
        let deletes = await keychain.deletes
        XCTAssertTrue(writes.isEmpty)
        XCTAssertTrue(deletes.isEmpty)
    }
}
