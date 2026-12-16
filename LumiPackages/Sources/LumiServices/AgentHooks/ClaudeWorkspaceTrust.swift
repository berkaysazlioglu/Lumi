import Foundation
import LumiKit

/// `~/.claude.json` (veya `CLAUDE_CONFIG_DIR/.claude.json`) içindeki proje
/// kaydının `hasTrustDialogAccepted` anahtarını `true` yapar; diğer tüm
/// anahtarlar/projeler korunur. Bkz. [[ClaudeWorkspaceTrusting]].
///
/// Karar 190: güven onayı hesaplar arasında paylaşılan yapılandırmadır —
/// yönetilen hesapların profil home'larındaki `.claude.json`'a da yazılır
/// (yoksa oluşturulmaz; profil kurulumu oluşturur). Hangi hesapla açılırsa
/// açılsın uzaktan başlatılan claude güven sorusunda takılmaz.
public struct ClaudeWorkspaceTrust: ClaudeWorkspaceTrusting {
    private let configFile: URL
    private let profileHomes: @Sendable () -> [URL]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                profileHomes: @escaping @Sendable () -> [URL] = { [] }) {
        // Claude config dosyası: CLAUDE_CONFIG_DIR set ise <dir>/.claude.json,
        // değilse ~/.claude.json (Claude CLI ile aynı çözümleme). Lumi'nin
        // enjekte ettiği değer kullanıcınınki sayılmaz (karar 190).
        if let dir = ClaudeConfigDirectoryEnvironment.userConfigDirectory(in: environment) {
            configFile = URL(fileURLWithPath: dir).appendingPathComponent(".claude.json")
        } else {
            configFile = home.appendingPathComponent(".claude.json")
        }
        self.profileHomes = profileHomes
    }

    /// Lumi'nin hesap profilleriyle birlikte.
    public static func live(paths: LumiPaths) -> ClaudeWorkspaceTrust {
        let locations = ClaudeProfileLocations(paths: paths)
        return ClaudeWorkspaceTrust(profileHomes: { locations.preparedHomesOnDisk() })
    }

    public func markTrusted(repoPath: String) {
        guard !repoPath.isEmpty else { return }
        markTrusted(repoPath: repoPath, in: configFile, createIfMissing: true)
        for home in profileHomes() {
            markTrusted(repoPath: repoPath, in: home.appendingPathComponent(".claude.json"), createIfMissing: false)
        }
    }

    private func markTrusted(repoPath: String, in configFile: URL, createIfMissing: Bool) {
        guard createIfMissing || FileManager.default.fileExists(atPath: configFile.path) else { return }
        // Oku → projects[repoPath].hasTrustDialogAccepted=true → atomik yaz.
        // Dosya yoksa boştan başla (claude eksik anahtarları açılışta ekler).
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: configFile) {
            // Ayrıştırılamayan dosya (Claude o an yazıyor olabilir) ASLA ezilmez.
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            root = obj
        }
        var projects = root["projects"] as? [String: Any] ?? [:]
        var entry = projects[repoPath] as? [String: Any] ?? [:]
        // Zaten güvenliyse dokunma — gereksiz yazımla eşzamanlı claude yazımını
        // ezme riskini alma.
        if entry["hasTrustDialogAccepted"] as? Bool == true { return }
        entry["hasTrustDialogAccepted"] = true
        projects[repoPath] = entry
        root["projects"] = projects
        guard let out = try? JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return }
        // Dosya kullanıcının oturum kimliğini taşır: izinleri korunur (yoksa 0600).
        let mode = (try? FileManager.default.attributesOfItem(atPath: configFile.path))?[.posixPermissions]
        try? out.write(to: configFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: mode ?? 0o600], ofItemAtPath: configFile.path)
    }
}
