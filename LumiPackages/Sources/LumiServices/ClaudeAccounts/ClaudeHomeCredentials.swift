import Foundation
import LumiKit

/// Bir Claude config dizininin KENDİ kimlik bilgisi kanalları (karar 190):
/// kapsanmış Keychain servisi + `<dir>/.credentials.json`. Claude Code özel
/// bir dizinde önce Keychain'i, yoksa dosyayı okur.
///
/// Bu tip yalnız VERİLEN dizinin kanallarına dokunur; düz servise
/// (`Claude Code-credentials` = kullanıcının kendi System default oturumu)
/// hiçbir yolda yazmaz/silmez. Lumi'nin bunu çağırdığı yerler dar: tek
/// seferlik geçişte tohumlama, yeniden doğrulamada geri alma, silmede temizlik
/// ve durum için okuma. Token taşıma modeli (karar 56) yoktur.
struct ClaudeHomeCredentials: Sendable {
    private let keychain: any KeychainAccessing
    private let user: String

    init(keychain: any KeychainAccessing, user: String = ClaudeAuthLocations.keychainUser()) {
        self.keychain = keychain
        self.user = user
    }

    private func credentialsFile(_ configDir: String) -> URL {
        URL(fileURLWithPath: configDir).appendingPathComponent(ClaudeAuthLocations.credentialsFileName)
    }

    /// Keychain → dosya. Keychain okunamazsa dosyaya DÜŞÜLMEZ (eksik resim,
    /// yokluktan tehlikelidir).
    func read(configDir: String) async -> KeychainReadResult {
        let keychainResult = await keychain.password(
            service: ClaudeAuthLocations.scopedKeychainService(configDir: configDir), account: user
        )
        guard case .missing = keychainResult else { return keychainResult }
        guard let data = FileManager.default.contents(atPath: credentialsFile(configDir).path),
              !data.isEmpty else { return .missing }
        return .found(String(decoding: data, as: UTF8.self))
    }

    /// Tohumlama: Keychain'e (CLI'ın login'de yazdığı yer); yazılamazsa
    /// CLI'ın kendi yedeği olan 0600 dosyaya.
    func write(_ credentialsJSON: String, configDir: String) async throws {
        do {
            try await keychain.setPassword(
                credentialsJSON,
                service: ClaudeAuthLocations.scopedKeychainService(configDir: configDir),
                account: user
            )
        } catch {
            try ClaudeProfileFiles.writeAtomically(
                Data(credentialsJSON.utf8), to: credentialsFile(configDir), mode: 0o600
            )
        }
    }

    /// Dizinin iki kanalını da temizler (hesap silme / geri alma).
    func delete(configDir: String) async throws {
        try await keychain.deletePassword(
            service: ClaudeAuthLocations.scopedKeychainService(configDir: configDir), account: user
        )
        let file = credentialsFile(configDir)
        if ClaudeProfileFiles.exists(file), !ClaudeProfileFiles.isSymbolicLink(file) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// Yeniden doğrulamanın geri alınabilmesi için dizinin o anki hâli.
    struct Snapshot: Sendable, Equatable {
        let keychain: String?
        let file: Data?
    }

    func snapshot(configDir: String) async throws -> Snapshot {
        let result = await keychain.password(
            service: ClaudeAuthLocations.scopedKeychainService(configDir: configDir), account: user
        )
        if case let .failed(detail) = result {
            throw LumiError.claudeAccountFailed(operation: "read", detail: detail)
        }
        return Snapshot(keychain: result.value, file: FileManager.default.contents(atPath: credentialsFile(configDir).path))
    }

    func restore(_ snapshot: Snapshot, configDir: String) async throws {
        let service = ClaudeAuthLocations.scopedKeychainService(configDir: configDir)
        if let value = snapshot.keychain {
            try await keychain.setPassword(value, service: service, account: user)
        } else {
            try await keychain.deletePassword(service: service, account: user)
        }
        let file = credentialsFile(configDir)
        if let data = snapshot.file {
            try ClaudeProfileFiles.writeAtomically(data, to: file, mode: 0o600)
        } else if ClaudeProfileFiles.exists(file), !ClaudeProfileFiles.isSymbolicLink(file) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
