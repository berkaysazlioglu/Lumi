import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiServices

/// Karar 190 — hesap başına profil home'u: login hesabın KENDİ dizininde koşar,
/// seçim hiçbir kimlik bilgisi dosyasına yazmaz, silme yalnız yönetilen
/// klasöre dokunur. Fake Keychain + fake `claude` + geçici dizinler.
final class ClaudeAccountServiceTests: XCTestCase {
    private var sandbox: ClaudeProfileSandbox!
    private var keychain: FakeKeychain!
    private var runner: FakeEnvironmentProcessRunner!
    private var config: FakeConfigService!
    private let user = "tester"
    private let plain = ClaudeAuthLocations.legacyKeychainService

    override func setUp() async throws {
        sandbox = try ClaudeProfileSandbox()
        keychain = FakeKeychain()
        runner = FakeEnvironmentProcessRunner()
        config = FakeConfigService()
        await keychain.seed(ClaudeProfileSandbox.credentials("mine"), service: plain, account: user)
    }

    override func tearDown() async throws {
        sandbox.cleanUp()
    }

    private func makeService(locator: FakeBinaryLocator = FakeBinaryLocator(paths: ["claude": "/bin/claude"]))
        -> ClaudeAccountService {
        ClaudeAccountService(
            config: config, paths: sandbox.paths, keychain: keychain, runner: runner, locator: locator,
            environment: ["USER": user, "HOME": sandbox.userHome.path], userHome: sandbox.userHome,
            now: { Date(timeIntervalSince1970: 1_700_000_000) }
        )
    }

    /// `claude auth login`'in yan etkisi: hesabın dizinine ait kapsanmış kayıt + `.claude.json`.
    /// - Parameter plainValue: login sırasında kullanıcının düz kaydına yazılan değer
    ///   (sızıntı ya da kullanıcının kendi CLI'ının tazelemesi taklidi).
    private func scriptLogin(email: String, token: String, org: String? = nil, plainValue: String? = nil) async {
        let status = org.map { #"{"email":"\#(email)","orgId":"\#($0)","organizationUuid":"\#($0)"}"# }
            ?? #"{"email":"\#(email)"}"#
        await runner.setResult(ProcessOutput(exitCode: 0, stdout: status, stderr: ""), for: "auth status")
        let keychain = keychain!, user = user, plain = plain
        await runner.setSideEffect(for: "auth login") { invocation in
            guard let dir = invocation.configDir else { return }
            let credentials = ClaudeProfileSandbox.credentials(token)
            try? await keychain.setPassword(
                credentials, service: ClaudeAuthLocations.scopedKeychainService(configDir: dir), account: user
            )
            if let plainValue { try? await keychain.setPassword(plainValue, service: plain, account: user) }
            let object = ["oauthAccount": ["emailAddress": email]]
            try? JSONSerialization.data(withJSONObject: object)
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent(".claude.json"))
        }
    }

    private func add(_ email: String, token: String, org: String? = nil) async throws -> ClaudeAccount {
        await scriptLogin(email: email, token: token, org: org)
        let snapshot = try await makeService().addAccount()
        return try XCTUnwrap(snapshot.accounts.first { $0.email == email })
    }

    private func scoped(_ account: ClaudeAccount) -> String {
        ClaudeAuthLocations.scopedKeychainService(configDir: sandbox.locations.configDirectory(account.id)!)
    }

    // MARK: - Ekleme

    func testLoginRunsInTheAccountsOwnHomeAndTheLoginStaysThere() async throws {
        let account = try await add("me@company.dev", token: "work")

        let invocations = await runner.invocations
        let login = try XCTUnwrap(invocations.first { $0.arguments.starts(with: ["auth", "login"]) })
        let home = try XCTUnwrap(sandbox.locations.configDirectory(account.id))
        XCTAssertEqual(login.configDir, home, "login ve launch aynı literal dizini kullanır")
        XCTAssertEqual(login.environment[ClaudeConfigDirectoryEnvironment.injectedMarker], home)
        let stored = await keychain.stored(service: scoped(account), account: user)
        XCTAssertEqual(stored, ClaudeProfileSandbox.credentials("work"))
        let mine = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(mine, ClaudeProfileSandbox.credentials("mine"), "kullanıcının kendi oturumu değişmez")
        XCTAssertTrue(sandbox.locations.isPrepared(account.id))
        let writes = await keychain.writes
        XCTAssertFalse(writes.contains { $0.hasPrefix(ClaudeAuthLocations.managedKeychainService) },
                       "token taşıma (karar 56 deposu) yok")
    }

    func testAddingDoesNotChangeTheSelection() async throws {
        _ = try await add("me@company.dev", token: "work")
        let selection = await config.config().claudeAccountSelection
        XCTAssertEqual(selection, .systemDefault)
    }

    func testDuplicateIdentityIsRejectedAndItsFolderAndLoginAreDiscarded() async throws {
        _ = try await add("me@company.dev", token: "work")
        await scriptLogin(email: "ME@company.dev", token: "work-2")
        do {
            _ = try await makeService().addAccount()
            XCTFail("aynı kimlik ikinci kez eklenmemeli")
        } catch {}
        let accountDirectories = try FileManager.default.contentsOfDirectory(atPath: sandbox.accountsRoot.path)
            .filter { UUID(uuidString: $0) != nil }
        XCTAssertEqual(accountDirectories.count, 1, "yarım kalan klasör silinir")
        let count = await config.config().claudeAccounts.count
        XCTAssertEqual(count, 1)
    }

    func testFailedLoginLeavesNothingBehind() async throws {
        await runner.setResult(ProcessOutput(exitCode: 1, stdout: "", stderr: "boom"), for: "auth login")
        do {
            _ = try await makeService().addAccount()
            XCTFail("başarısız login hesap eklememeli")
        } catch {}
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: sandbox.accountsRoot.path)) ?? []
        XCTAssertTrue(entries.filter { UUID(uuidString: $0) != nil }.isEmpty)
        let accounts = await config.config().claudeAccounts
        XCTAssertTrue(accounts.isEmpty)
    }

    func testALoginWrittenOverTheUsersOwnLoginIsPutBackAndRejected() async throws {
        await scriptLogin(email: "me@company.dev", token: "work", plainValue: ClaudeProfileSandbox.credentials("work"))
        do {
            _ = try await makeService().addAccount()
            XCTFail("kullanıcının oturumuna yazan login kabul edilmemeli")
        } catch {}
        let mine = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(mine, ClaudeProfileSandbox.credentials("mine"))
    }

    func testTheUsersOwnTokenRefreshDuringLoginIsNotRolledBack() async throws {
        await scriptLogin(
            email: "me@company.dev", token: "work", plainValue: ClaudeProfileSandbox.credentials("mine-refreshed")
        )
        _ = try await makeService().addAccount()
        let mine = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(mine, ClaudeProfileSandbox.credentials("mine-refreshed"),
                       "tek kullanımlık refresh token'ı geri almak kullanıcının oturumunu düşürürdü")
    }

    func testAnOldCliThatCannotScopeLoginsIsRefused() async throws {
        await runner.setResult(ProcessOutput(exitCode: 0, stdout: "2.0.77 (Claude Code)", stderr: ""), for: "--version")
        await scriptLogin(email: "me@company.dev", token: "work")
        do {
            _ = try await makeService().addAccount()
            XCTFail("eski CLI ile hesap eklenmemeli")
        } catch let error as LumiError {
            XCTAssertTrue(error.localizedDescription.contains("Update Claude Code"), "\(error)")
        }
        let logins = await runner.invocations.filter { $0.arguments.starts(with: ["auth", "login"]) }
        XCTAssertTrue(logins.isEmpty)
    }

    // MARK: - Yeniden doğrulama

    func testReauthenticatingAsAnotherAccountRestoresThePreviousLogin() async throws {
        let account = try await add("me@company.dev", token: "work")
        await scriptLogin(email: "me@personal.dev", token: "personal")
        do {
            _ = try await makeService().reauthenticate(accountID: account.id)
            XCTFail("başka hesapla giriş reddedilmeli")
        } catch {}
        let stored = await keychain.stored(service: scoped(account), account: user)
        XCTAssertEqual(stored, ClaudeProfileSandbox.credentials("work"), "iki hesap aynı klasörde kalmaz")
        let state = sandbox.json(sandbox.locations.home(account.id)!.appendingPathComponent(".claude.json"))
        XCTAssertEqual((state?["oauthAccount"] as? [String: Any])?["emailAddress"] as? String, "me@company.dev")
    }

    func testReauthenticatingRefreshesTheSameAccount() async throws {
        let account = try await add("me@company.dev", token: "work")
        await scriptLogin(email: "me@company.dev", token: "work-2")
        _ = try await makeService().reauthenticate(accountID: account.id)
        let stored = await keychain.stored(service: scoped(account), account: user)
        XCTAssertEqual(stored, ClaudeProfileSandbox.credentials("work-2"))
    }

    // MARK: - Seçim

    func testSelectingAnAccountWritesNoCredentialsAnywhere() async throws {
        let account = try await add("me@company.dev", token: "work")
        let service = makeService()
        await service.prepareAtLaunch()
        let writesBefore = await keychain.writes.count
        let deletesBefore = await keychain.deletes.count

        let snapshot = try await service.select(.account(account.id))

        XCTAssertEqual(snapshot.selection, .account(account.id))
        let writesAfter = await keychain.writes.count
        let deletesAfter = await keychain.deletes.count
        XCTAssertEqual(writesAfter, writesBefore)
        XCTAssertEqual(deletesAfter, deletesBefore)
        let selected = await service.selectedConfigDirectory()
        XCTAssertEqual(selected, sandbox.locations.configDirectory(account.id))
    }

    func testAnAccountWithoutCredentialsCannotBeSelected() async throws {
        let account = try await add("me@company.dev", token: "work")
        await keychain.seed(nil, service: scoped(account), account: user)
        let service = makeService()
        await service.prepareAtLaunch()
        do {
            _ = try await service.select(.account(account.id))
            XCTFail("kimlik bilgisi olmayan hesap seçilmemeli")
        } catch {}
        let status = await service.accounts().status(of: account.id)
        XCTAssertEqual(status, .needsReauthentication)
    }

    /// Seçili hesap sonradan kimlik bilgisini kaybetse de yeni süreçler
    /// System default'a (kişisel hesaba) sessizce düşmez.
    func testASelectedAccountThatLosesItsLoginStaysPinned() async throws {
        let account = try await add("me@company.dev", token: "work")
        let service = makeService()
        await service.prepareAtLaunch()
        _ = try await service.select(.account(account.id))
        await keychain.seed(nil, service: scoped(account), account: user)

        let fresh = makeService()
        await fresh.prepareAtLaunch()
        let selected = await fresh.selectedConfigDirectory()
        XCTAssertEqual(selected, sandbox.locations.configDirectory(account.id))
        let resumed = await fresh.resolvedResumeConfigDirectory(sandbox.locations.configDirectory(account.id))
        XCTAssertEqual(resumed, sandbox.locations.configDirectory(account.id))
    }

    func testSystemDefaultEmailComesFromTheFileTheCliActuallyReads() async throws {
        // `~/.claude/.claude.json` (karar 56'nın yanlış okuduğu dosya) CLI'ın değil.
        try sandbox.write(#"{"oauthAccount":{"emailAddress":"stale@old.dev"}}"#, to: ".claude.json")
        let email = await makeService().accounts().systemDefaultEmail
        XCTAssertEqual(email, "me@personal.dev")
    }

    // MARK: - Resume

    func testResumeHomeIsAcceptedOnlyForATrustedReadyAccount() async throws {
        let account = try await add("me@company.dev", token: "work")
        let service = makeService()
        await service.prepareAtLaunch()
        let home = try XCTUnwrap(sandbox.locations.configDirectory(account.id))

        let pinned = await service.resolvedResumeConfigDirectory(home)
        XCTAssertEqual(pinned, home)
        let systemDefault = await service.resolvedResumeConfigDirectory("")
        XCTAssertNil(systemDefault, "boş dize System default'tur")
        let foreign = await service.resolvedResumeConfigDirectory("/tmp/someone-else")
        XCTAssertNil(foreign, "tanınmayan dizin seçili hesaba (System default) düşer")

        _ = try await service.select(.account(account.id))
        let legacy = await service.resolvedResumeConfigDirectory(nil)
        XCTAssertEqual(legacy, home, "alansız eski kayıt seçili hesapla açılır")
    }

    // MARK: - Silme

    func testRemovingTheSelectedAccountDeletesOnlyItsFolderAndLogin() async throws {
        try sandbox.write("keep", to: "projects/-p/s.jsonl")
        let account = try await add("me@company.dev", token: "work")
        let service = makeService()
        await service.prepareAtLaunch()
        _ = try await service.select(.account(account.id))

        let snapshot = try await service.removeAccount(accountID: account.id)

        XCTAssertEqual(snapshot.selection, .systemDefault)
        XCTAssertTrue(snapshot.accounts.isEmpty)
        let stored = await keychain.stored(service: scoped(account), account: user)
        XCTAssertNil(stored)
        XCTAssertFalse(ClaudeProfileFiles.exists(sandbox.locations.accountDirectory(account.id)!))
        XCTAssertEqual(sandbox.read(sandbox.defaultHome.appendingPathComponent("projects/-p/s.jsonl")), "keep")
        let mine = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(mine, ClaudeProfileSandbox.credentials("mine"))
    }

    // MARK: - İzolasyon değişmezi

    /// İki hesap eklenir, seçilir, yeniden doğrulanır, silinir: hiçbir adımda
    /// bir hesabın token'ı diğerinin kaydına ya da kullanıcının kendi
    /// kaydına yazılmaz.
    func testCredentialsNeverCrossAccountsOrTheSystemDefault() async throws {
        let work = try await add("me@company.dev", token: "work")
        let personal = try await add("me@personal-extra.dev", token: "personal")
        let service = makeService()
        await service.prepareAtLaunch()
        _ = try await service.select(.account(work.id))
        _ = try await service.select(.account(personal.id))
        _ = try await service.select(.systemDefault)
        await scriptLogin(email: "me@company.dev", token: "work-2")
        _ = try await service.reauthenticate(accountID: work.id)
        await service.refreshProfiles(accountIDs: nil)

        let workStored = await keychain.stored(service: scoped(work), account: user)
        let personalStored = await keychain.stored(service: scoped(personal), account: user)
        let mine = await keychain.stored(service: plain, account: user)
        XCTAssertEqual(workStored, ClaudeProfileSandbox.credentials("work-2"))
        XCTAssertEqual(personalStored, ClaudeProfileSandbox.credentials("personal"))
        XCTAssertEqual(mine, ClaudeProfileSandbox.credentials("mine"))
        let plainWrites = await keychain.writes.filter { $0.hasPrefix("\(plain)|") }
        XCTAssertTrue(plainWrites.isEmpty, "Lumi kullanıcının kaydına hiç yazmadı")
        XCTAssertFalse(ClaudeProfileFiles.exists(sandbox.defaultHome.appendingPathComponent(".credentials.json")))
    }
}
