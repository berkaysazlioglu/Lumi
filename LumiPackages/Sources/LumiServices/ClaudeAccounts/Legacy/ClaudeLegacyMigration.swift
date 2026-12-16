import Foundation
import LumiKit

/// Karar 56 verisinden hesap başına profil home'larına tek seferlik geçiş
/// (karar 190). İdempotent ve çökmeye dayanıklıdır: her adım kendi
/// "zaten yapıldı mı" kontrolünü taşır, işaret (`profiles-migration.json`)
/// yalnız geçici bir hata (okunamayan Keychain, yazılamayan kayıt) olmadan
/// biten turda yazılır; aksi hâlde bir sonraki açılış kaldığı yerden sürer.
///
/// 1. **Yüzey:** yönetilen bir hesap kullanıcının kendi yüzeyine materialize
///    edilmişse önce CLI'ın tazelediği token o hesabın deposuna alınır, sonra
///    System default snapshot'ı geri yüklenir — karar 56'nın bütün kuralları:
///    Keychain okunamıyorsa REDDET, yüzeyde o hesaba ait olmayan (dışarıdan
///    girilmiş) bir oturum varsa EZME, snapshot yoksa BOŞALTMA.
/// 2. **Tohumlama:** her hesabın kimlik bilgisi kendi home'unun kapsanmış
///    Keychain kaydına, `oauthAccount`'u `<home>/.claude.json`'a yazılır ve
///    profil kurulur. Kimlik bilgisi yoksa hesap SİLİNMEZ; "yeniden doğrulama
///    gerekli" olur ve eski verisi yerinde kalır.
/// 3. **Temizlik:** başarıyla tohumlanan (geri okunarak doğrulanan) hesabın
///    eski Keychain kaydı + `auth/` dizini silinir; başarısız olanlarınki durur.
struct ClaudeLegacyMigration: Sendable {
    static let markerFileName = "profiles-migration.json"

    enum AccountOutcome: Equatable, Sendable {
        case migrated
        case noCredentials
        /// Geçici hata — işaret yazılmaz, sonraki açılışta yeniden denenir.
        case retryLater(String)
    }

    let store: ClaudeLegacyAuthStore
    let surface: ClaudeLegacyAuthSurface
    let credentials: ClaudeHomeCredentials
    let locations: ClaudeProfileLocations
    let setup: ClaudeProfileSetupRunner

    var markerURL: URL { locations.root.appendingPathComponent(Self.markerFileName) }
    var isCompleted: Bool { ClaudeProfileFiles.exists(markerURL) }

    /// Bitti mi? (`false` = sonraki açılışta yeniden dene.)
    @discardableResult
    func run(accounts: [ClaudeAccount], selection: ClaudeAccountSelection) async -> [String: AccountOutcome] {
        guard !isCompleted else { return [:] }
        var isRetryNeeded = false
        if case let .account(id) = selection, let active = accounts.first(where: { $0.id == id }) {
            do {
                try await restoreSystemDefault(leaving: active)
            } catch {
                return [id: .retryLater(error.localizedDescription)]
            }
        }
        var outcomes: [String: AccountOutcome] = [:]
        for account in accounts {
            let outcome = await migrate(account)
            outcomes[account.id] = outcome
            if case .retryLater = outcome { isRetryNeeded = true }
        }
        if !isRetryNeeded { writeMarker() }
        return outcomes
    }

    // MARK: - 1. Yüzey

    func restoreSystemDefault(leaving account: ClaudeAccount) async throws {
        let managed = try await store.readSnapshot(accountID: account.id)
        // Bu hesap zaten taşınmışsa (eski depo boş) yüzeyde onun izi yoktur.
        guard managed.credentialsJSON != nil else { return }
        guard case let .available(live) = await surface.read() else {
            throw LumiError.claudeAccountFailed(operation: "migrate", detail: "the macOS Keychain could not be read")
        }
        let latest = try await readBack(live: live, managed: managed, account: account)
        guard let snapshot = try await store.systemDefaultSnapshot() else { return }
        // Yüzey bu hesabın mı (Lumi'nin yazdığı ya da CLI'ın tazelediği)? Değilse
        // araya kullanıcının kendi login'i girmiştir: EZİLMEZ, snapshot tüketilir.
        let isAccountsLogin = live.credentialsJSON == nil || live.credentialsJSON == latest
            || Self.credentialsBelong(to: account, credentials: live.credentialsJSON, managed: managed, live: live)
        if isAccountsLogin { try await restore(snapshot) }
        try await store.clearSystemDefaultSnapshot()
    }

    /// Önce kimlik bilgisi (asıl önemli olan), sonra `oauthAccount`. İkincisi
    /// başarısız olsa da geçiş sürer: yarım kalırsa bir sonraki tur yüzeydeki
    /// kullanıcı token'ını eski `oauthAccount` yüzünden hesaba ait sanıp
    /// geri okuyabilirdi.
    private func restore(_ snapshot: ClaudeLegacyAuthSurface.Snapshot) async throws {
        if let credentials = snapshot.credentialsJSON {
            try await surface.writeCredentials(credentials)
        } else {
            try await surface.clearCredentials()
        }
        do {
            try surface.writeOauthAccount(snapshot.oauthAccountJSON)
        } catch {
            LumiLog.logger("claudeAccounts").error(
                "migration: oauthAccount not restored: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    /// CLI'ın yüzeyde tazelediği token o hesabınsa ve daha yeniyse depoya
    /// alınır. Hesabın en güncel kimlik bilgisini döndürür.
    private func readBack(
        live: ClaudeLegacyAuthSurface.Snapshot, managed: ClaudeLegacyAuthSurface.Snapshot, account: ClaudeAccount
    ) async throws -> String? {
        guard let credentials = live.credentialsJSON, credentials != managed.credentialsJSON,
              ClaudeIdentity.isValidCredentials(credentials),
              Self.credentialsBelong(to: account, credentials: credentials, managed: managed, live: live)
        else { return managed.credentialsJSON }
        if let old = ClaudeIdentity.expiresAt(managed.credentialsJSON),
           let new = ClaudeIdentity.expiresAt(credentials), new < old { return managed.credentialsJSON }
        try await store.writeCredentials(credentials, accountID: account.id)
        return credentials
    }

    /// Geri okuma kimlik kapısı (karar 56): önce blob'un kendi kimliği, yoksa
    /// `oauthAccount` karşılaştırması; kanıt yoksa "ait değil".
    static func credentialsBelong(
        to account: ClaudeAccount,
        credentials: String?,
        managed: ClaudeLegacyAuthSurface.Snapshot,
        live: ClaudeLegacyAuthSurface.Snapshot
    ) -> Bool {
        guard let credentials else { return false }
        let identity = ClaudeIdentity.credentialIdentity(credentials)
        if let email = identity.email {
            guard email.caseInsensitiveCompare(account.email) == .orderedSame else { return false }
            guard let organization = account.organizationUUID else { return true }
            return identity.organizationUUID == nil || identity.organizationUUID == organization
        }
        guard let managedOauth = managed.oauthAccountJSON else { return false }
        return managedOauth == live.oauthAccountJSON
    }

    // MARK: - 2–3. Tohumlama + temizlik

    func migrate(_ account: ClaudeAccount) async -> AccountOutcome {
        guard let configDir = locations.configDirectory(account.id) else { return .noCredentials }
        if locations.isPrepared(account.id),
           ClaudeIdentity.isValidCredentials(await credentials.read(configDir: configDir).value) {
            try? await store.removeLegacy(accountID: account.id)
            return .migrated
        }
        let legacy: ClaudeLegacyAuthSurface.Snapshot
        do {
            legacy = try await store.readSnapshot(accountID: account.id)
            _ = try await setup.prepareDirectory(accountID: account.id)
        } catch {
            return .retryLater(error.localizedDescription)
        }
        guard let token = legacy.credentialsJSON, ClaudeIdentity.isValidCredentials(token) else {
            _ = try? await setup.run(accountID: account.id)
            return .noCredentials
        }
        do {
            try await seed(token: token, oauthAccountJSON: legacy.oauthAccountJSON, configDir: configDir)
            _ = try await setup.run(accountID: account.id)
            try await store.removeLegacy(accountID: account.id)
            return .migrated
        } catch {
            return .retryLater(error.localizedDescription)
        }
    }

    /// Kimlik bilgisi yazılır ve GERİ OKUNARAK doğrulanır; doğrulanmayan
    /// tohum eski verinin silinmesine izin vermez.
    private func seed(token: String, oauthAccountJSON: String?, configDir: String) async throws {
        try await credentials.write(token, configDir: configDir)
        guard await credentials.read(configDir: configDir).value == token else {
            throw LumiError.claudeAccountFailed(operation: "migrate", detail: "the seeded login could not be read back")
        }
        guard let oauthAccountJSON, let oauth = ClaudeJSON.decode(oauthAccountJSON) else { return }
        let stateFile = URL(fileURLWithPath: configDir).appendingPathComponent(ClaudeProfileLocations.stateFileName)
        var state = ClaudeProfileFiles.readObject(stateFile).value ?? [:]
        guard !ClaudeProfileFiles.isEqual(state["oauthAccount"], oauth) else { return }
        state["oauthAccount"] = oauth
        try ClaudeProfileFiles.writeAtomically(try ClaudeProfileFiles.encode(state), to: stateFile, mode: 0o600)
    }

    private func writeMarker() {
        let object: [String: Any] = ["version": 1, "completedAt": Date().timeIntervalSince1970]
        guard let data = try? ClaudeProfileFiles.encode(object) else { return }
        try? FileManager.default.createDirectory(at: locations.root, withIntermediateDirectories: true)
        try? ClaudeProfileFiles.writeAtomically(data, to: markerURL, mode: 0o600)
    }
}
