import CryptoKit
import Foundation
import LumiKit

/// Claude Code'un kimlik bilgisini aradığı yerler (karar 190; karar 56'nın
/// yönetilen depo adları yalnız tek seferlik geçiş için durur). Saf hesaplama.
///
/// **Kanıt (2026-12-16, Claude Code 2.1.348):** `CLAUDE_CONFIG_DIR` verilmeyen
/// CLI düz `Claude Code-credentials` servisini kullanır — kullanıcının
/// makinesinde bu kayıt CLI tarafından aynı gün tazelenmişti, `~/.claude`'un
/// özetli servisi ise yalnız karar 56'nın son yazımını taşıyordu. Özel bir
/// `CLAUDE_CONFIG_DIR` ile (`mktemp -d`) `claude auth status` kullanıcı
/// oturumdayken `loggedIn: false` döndü — CLI özel dizinde düz servise ya da
/// varsayılan home'a DÜŞMEZ; aynı dizine konan `.credentials.json` ise
/// okundu (`loggedIn: true`). Orca `runtime-auth/keychain.ts` aynı kuralı
/// uygular ve özeti dizinin NFC yazımından alır.
public enum ClaudeAuthLocations {
    /// `CLAUDE_CONFIG_DIR` yokken (System default) Claude Code'un servisi;
    /// 2.1 öncesi sürümler her zaman bunu kullanırdı.
    public static let legacyKeychainService = "Claude Code-credentials"
    /// Karar 56'nın yönetilen kopyaları — yalnız tek seferlik geçiş okur/siler.
    public static let managedKeychainService = "Lumi Claude Managed Credentials"
    public static let credentialsFileName = ".credentials.json"
    public static let oauthAccountFileName = "oauth-account.json"
    /// Kapsanmış Keychain servisini bilen ilk Claude Code sürümü.
    public static let minimumScopedVersion = (major: 2, minor: 1)

    /// Claude Code 2.1+ keychain servisini config dizinine göre kapsar:
    /// `Claude Code-credentials-<sha256(NFC(configDir))[0..8]>`. Özet dizinin
    /// LİTERAL yazımından alınır (sondaki `/` dahil) — login ve launch aynı
    /// dizeyi vermek zorundadır.
    public static func scopedKeychainService(configDir: String) -> String {
        let digest = SHA256.hash(data: Data(configDir.precomposedStringWithCanonicalMapping.utf8))
        let suffix = digest.map { String(format: "%02x", $0) }.joined().prefix(8)
        return "\(legacyKeychainService)-\(suffix)"
    }

    /// Verilen config dizininin servisi: `nil` (System default, değişken yok) →
    /// düz servis; dizin → kapsanmış servis. Kapsanmış dizin ASLA düz servise
    /// düşmez — o kullanıcının kendi oturumudur.
    public static func keychainService(configDir: String?) -> String {
        configDir.map(scopedKeychainService(configDir:)) ?? legacyKeychainService
    }

    /// Keychain kayıtlarının hesap adı — Claude Code 2.1+ `$USER` kullanır,
    /// geçersiz kullanıcı adlarında (SSO e-postası gibi) `claude-code-user`'a
    /// düşer (Orca `getKeychainUser` paritesi).
    public static func keychainUser(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        let user = environment["USER"] ?? environment["USERNAME"] ?? NSUserName()
        let isValid = !user.isEmpty && user.range(of: "^[a-zA-Z0-9._-]+$", options: .regularExpression) != nil
        return isValid ? user : "claude-code-user"
    }

    /// Bir config dizininin kimlik bilgisi dosyası (`nil` → `~/.claude`).
    public static func credentialsFile(configDir: String?, userHome: URL) -> URL {
        let directory = configDir.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? userHome.appendingPathComponent(".claude")
        return directory.appendingPathComponent(credentialsFileName)
    }

    /// **Yalnız karar 56 geçişi.** Eski yüzeyin dosya yolları; eski kodun
    /// yazdığı yerleri BİREBİR geri alabilmek için eski çözümleme korunur:
    /// `CLAUDE_CONFIG_DIR` miras alınmışsa ona, yoksa `~/.claude`'a bakılır ve
    /// `~/.claude/.claude.json` VARSA o seçilir. Bu karar 56'nın kusuruydu:
    /// CLI `CLAUDE_CONFIG_DIR` yokken her zaman `~/.claude.json`'u okur, yani
    /// o dosya bulunan makinelerde `oauthAccount` yanlış dosyaya yazılıyordu.
    /// Yeni kod doğru çözümlemeyi kullanır (`ClaudeProfileLocations.defaultStateFile`).
    public static func runtime(
        homeDirectory: String = NSHomeDirectory(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> ClaudeRuntimeAuthPaths {
        let inherited = environment["CLAUDE_CONFIG_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let configDir = (inherited?.isEmpty == false)
            ? inherited!
            : (homeDirectory as NSString).appendingPathComponent(".claude")
        let colocated = (configDir as NSString).appendingPathComponent(".claude.json")
        let configFile = (inherited?.isEmpty == false) || fileExists(colocated)
            ? colocated
            : (homeDirectory as NSString).appendingPathComponent(".claude.json")
        return ClaudeRuntimeAuthPaths(
            configDir: configDir,
            credentialsFile: (configDir as NSString).appendingPathComponent(credentialsFileName),
            configFile: configFile
        )
    }
}

public struct ClaudeRuntimeAuthPaths: Sendable, Equatable {
    public let configDir: String
    public let credentialsFile: String
    public let configFile: String

    public init(configDir: String, credentialsFile: String, configFile: String) {
        self.configDir = configDir
        self.credentialsFile = credentialsFile
        self.configFile = configFile
    }
}
