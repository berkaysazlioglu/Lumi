import Foundation
import LumiKit

/// Bir hesabın yönetilen klasörünü siler (karar 190).
///
/// Yalnız doğrulanmış `<root>/<uuid>/` silinir ve **symlink'ler takip
/// edilmez**: önce ağaçtaki her link (geçmiş dizinleri, paylaşılan
/// `skills/`, `history.jsonl`…) kendisi kaldırılır, ancak sonra geri kalan
/// gerçek dosyalar silinir. Böylece link hedefleri — kullanıcının kendi
/// `~/.claude` verisi — hiçbir koşulda silinmez.
enum ClaudeProfileRemoval {
    static func remove(accountID: String, locations: ClaudeProfileLocations) throws {
        try locations.validate(accountID)
        guard let directory = locations.accountDirectory(accountID),
              ClaudeProfileFiles.exists(directory) else { return }
        try unlinkSymbolicLinks(in: directory)
        try FileManager.default.removeItem(at: directory)
    }

    /// Dizin ağacındaki her symlink'i kaldırır; link olan dizinlere inilmez.
    static func unlinkSymbolicLinks(in directory: URL) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            let entry = directory.appendingPathComponent(name)
            if ClaudeProfileFiles.isSymbolicLink(entry) {
                try ClaudeProfileFiles.unlink(entry)
            } else if ClaudeProfileFiles.isDirectory(entry) {
                try unlinkSymbolicLinks(in: entry)
            }
        }
    }
}
