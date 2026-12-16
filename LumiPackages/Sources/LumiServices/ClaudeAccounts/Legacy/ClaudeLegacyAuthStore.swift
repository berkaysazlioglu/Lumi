import Foundation
import LumiKit

/// **Yalnız tek seferlik geçiş (karar 190).** Karar 56'nın yönetilen depo
/// yerleşimi: token'lar Keychain `Lumi Claude Managed Credentials / <id>`,
/// token taşımayan `oauthAccount` `<root>/<id>/auth/oauth-account.json`;
/// System default snapshot'ı Keychain `__lumi-system-default__` +
/// `<root>/system-default/snapshot.json`.
///
/// Geçiş bu verileri okur, hesabın yeni home'unu tohumladıktan sonra siler.
/// Silme yalnız eski parçalara dokunur — aynı `<root>/<id>/` altındaki yeni
/// `home/` dizinine ASLA.
struct ClaudeLegacyAuthStore: Sendable {
    static let systemDefaultKey = "__lumi-system-default__"
    static let systemDefaultDirectoryName = "system-default"
    static let systemDefaultMarkerName = "snapshot.json"
    static let authDirectoryName = "auth"

    private let keychain: any KeychainAccessing
    private let root: URL

    init(keychain: any KeychainAccessing, root: URL) {
        self.keychain = keychain
        self.root = root
    }

    // MARK: - Hesap başına

    /// Okuma hatası (kilitli keychain) "kimlik bilgisi yok" ile karışmasın
    /// diye fırlatır.
    func readSnapshot(accountID: String) async throws -> ClaudeLegacyAuthSurface.Snapshot {
        let credentials = await keychain.password(
            service: ClaudeAuthLocations.managedKeychainService, account: accountID
        )
        if case let .failed(detail) = credentials {
            throw LumiError.claudeAccountFailed(operation: "read", detail: detail)
        }
        return ClaudeLegacyAuthSurface.Snapshot(
            credentialsJSON: credentials.value, oauthAccountJSON: readOauthAccount(accountID: accountID)
        )
    }

    /// Geri okuma (CLI'ın yüzeyde tazelediği token) için.
    func writeCredentials(_ credentialsJSON: String, accountID: String) async throws {
        try await keychain.setPassword(
            credentialsJSON, service: ClaudeAuthLocations.managedKeychainService, account: accountID
        )
    }

    /// Eski Keychain kaydı + `auth/` dizini. `home/`'a dokunulmaz.
    func removeLegacy(accountID: String) async throws {
        guard let authDirectory = authDirectory(accountID: accountID) else { return }
        try await keychain.deletePassword(service: ClaudeAuthLocations.managedKeychainService, account: accountID)
        if ClaudeProfileFiles.exists(authDirectory), !ClaudeProfileFiles.isSymbolicLink(authDirectory) {
            try FileManager.default.removeItem(at: authDirectory)
        }
    }

    // MARK: - Sistem varsayılanı

    /// Yakalanmış ve TAMAMLANMIŞ sistem varsayılanı; yoksa `nil`. Kimlik
    /// bilgisi beklenip de OKUNAMIYORSA fırlatır — `nil` dönmek, geri
    /// yüklemede yüzeyi boşaltmaya (kullanıcının oturumunu silmeye) yol açardı.
    func systemDefaultSnapshot() async throws -> ClaudeLegacyAuthSurface.Snapshot? {
        guard let marker = readSystemDefaultMarker(), marker.isComplete else { return nil }
        guard marker.hasCredentials else {
            return ClaudeLegacyAuthSurface.Snapshot(credentialsJSON: nil, oauthAccountJSON: marker.oauthAccountJSON)
        }
        switch await keychain.password(service: ClaudeAuthLocations.managedKeychainService, account: Self.systemDefaultKey) {
        case let .found(credentials):
            return ClaudeLegacyAuthSurface.Snapshot(credentialsJSON: credentials, oauthAccountJSON: marker.oauthAccountJSON)
        case .missing:
            throw LumiError.claudeAccountFailed(
                operation: "restore", detail: "the saved system login is missing from the Keychain"
            )
        case let .failed(detail):
            throw LumiError.claudeAccountFailed(operation: "restore", detail: detail)
        }
    }

    /// Yarıda kalmış (tamamlanmamış) bir yakalama var mı — geçiş bunu siler.
    var hasSystemDefaultMarker: Bool { ClaudeProfileFiles.exists(systemDefaultMarkerURL) }

    func clearSystemDefaultSnapshot() async throws {
        try await keychain.deletePassword(
            service: ClaudeAuthLocations.managedKeychainService, account: Self.systemDefaultKey
        )
        let url = systemDefaultMarkerURL
        if ClaudeProfileFiles.exists(url) { try FileManager.default.removeItem(at: url) }
        let directory = url.deletingLastPathComponent()
        if (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - Dosya tarafı

    private struct SystemDefaultMarker {
        let hasCredentials: Bool
        let oauthAccountJSON: String?
        let isComplete: Bool
    }

    private func readSystemDefaultMarker() -> SystemDefaultMarker? {
        guard let object = ClaudeProfileFiles.readObject(systemDefaultMarkerURL).value else { return nil }
        return SystemDefaultMarker(
            hasCredentials: (object["hasCredentials"] as? NSNumber)?.boolValue ?? false,
            oauthAccountJSON: object["oauthAccount"] as? String,
            // Sertleştirme öncesi marker'da bayrak yoktur; o dosyalar tamamlanmış sayılır.
            isComplete: (object["complete"] as? NSNumber)?.boolValue ?? true
        )
    }

    private var systemDefaultMarkerURL: URL {
        root.appendingPathComponent(Self.systemDefaultDirectoryName)
            .appendingPathComponent(Self.systemDefaultMarkerName)
    }

    private func authDirectory(accountID: String) -> URL? {
        guard UUID(uuidString: accountID) != nil else { return nil }
        return root.appendingPathComponent(accountID).appendingPathComponent(Self.authDirectoryName)
    }

    private func readOauthAccount(accountID: String) -> String? {
        guard let url = authDirectory(accountID: accountID)?
            .appendingPathComponent(ClaudeAuthLocations.oauthAccountFileName),
              let data = FileManager.default.contents(atPath: url.path) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return text.isEmpty ? nil : text
    }
}
