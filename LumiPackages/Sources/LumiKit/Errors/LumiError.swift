import Foundation

/// App-geneli tek tip hata sözleşmesi (karar 5, design/02 §9).
/// Her servis iç hatasını kendi sınırında bu tipe map'ler; kullanıcıyı etkileyen
/// her hata ToastStore üzerinden görünür şekilde sunulur.
public enum LumiError: Error, LocalizedError, Sendable, Equatable {
    case spawnFailed(reason: String)
    case terminalNotFound(TerminalID)
    case gitFailed(operation: String, detail: String)
    /// Plastic SCM `cm` yazma operasyonu (checkin/undo) başarısız (karar 46).
    case plasticFailed(operation: String, detail: String)
    /// Commit mesajı üretimi (`claude -p`) başarısız ya da boş yanıt (karar 47).
    case commitMessageGenerationFailed(detail: String)
    /// Karar 114 Faz 4: ajan mesajı özetlenemedi (haiku).
    case digestFailed(detail: String)
    /// Karar 152: prompt etiketleme / etiket önerisi (haiku) başarısız.
    case promptTaggingFailed(detail: String)
    /// Karar 153: Claude sohbeti silinemedi (çalışıyor, kök dışı yol, dosya hatası).
    case chatDeletionFailed(detail: String)
    /// Karar 123: orchestrator Codex'ine mesaj kuyruklanamadı (`codex queue`).
    case orchestratorQueueFailed(detail: String)
    /// Hızlı komut üretimi (`claude -p`, karar 92) başarısız ya da script'siz yanıt.
    case quickCommandGenerationFailed(detail: String)
    case pathOutsideRepo(path: String)
    case fileOperationFailed(path: String, detail: String)
    case configIOFailed(file: String, detail: String)
    case externalURLBlocked(URL)
    case systemCheckFailed(check: String, detail: String)
    case cliNotFound(binary: String)
    case usageUnavailable(detail: String)
    /// DeepSeek bakiyesi okunamadı (karar 75): anahtar yok, ağ ya da 4xx.
    case deepSeekBalanceUnavailable(detail: String)
    /// GitHub'dan son sürüm okunamadı (karar 102).
    case updateCheckFailed(detail: String)
    /// Yeni sürüm indirilemedi, doğrulanamadı ya da kurulum planlanamadı (karar 118).
    case updateInstallFailed(detail: String)
    case sessionStartFailed(detail: String)
    /// Agent History oturumu dışa/içe aktarımı (karar 52) başarısız.
    case sessionTransferFailed(detail: String)
    /// Claude hesap yönetimi (karar 56): login, seçim ya da kimlik yakalama.
    case claudeAccountFailed(operation: String, detail: String)
    case codexAccountFailed(operation: String, detail: String)
    case underlying(domain: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .spawnFailed(let reason):
            return "Failed to start terminal: \(reason)"
        case .terminalNotFound(let id):
            return "Terminal not found: \(id)"
        case .gitFailed(let operation, let detail):
            return "Git \(operation) failed: \(detail)"
        case .plasticFailed(let operation, let detail):
            return "Plastic SCM \(operation) failed: \(detail)"
        case .commitMessageGenerationFailed(let detail):
            return "Could not generate commit message: \(detail)"
        case .digestFailed(let detail):
            return "Could not summarize agent message: \(detail)"
        case .promptTaggingFailed(let detail):
            return "Could not tag prompts: \(detail)"
        case .chatDeletionFailed(let detail):
            return "Could not delete chat: \(detail)"
        case .orchestratorQueueFailed(let detail):
            return "Could not deliver the update to the orchestrator: \(detail)"
        case .quickCommandGenerationFailed(let detail):
            return "Could not generate command: \(detail)"
        case .pathOutsideRepo(let path):
            return "Path is outside the repository: \(path)"
        case .fileOperationFailed(let path, let detail):
            return "File operation failed for \(path): \(detail)"
        case .configIOFailed(let file, let detail):
            return "Could not read or write \(file): \(detail)"
        case .externalURLBlocked(let url):
            return "Blocked external URL (only http/https allowed): \(url.absoluteString)"
        case .systemCheckFailed(let check, let detail):
            return "System check \(check) failed: \(detail)"
        case .cliNotFound(let binary):
            return "\(binary) CLI not found in PATH."
        case .usageUnavailable(let detail):
            return "Could not read usage: \(detail)"
        case .deepSeekBalanceUnavailable(let detail):
            return "Could not read DeepSeek balance: \(detail)"
        case .updateCheckFailed(let detail):
            return "Could not check for updates: \(detail)"
        case .updateInstallFailed(let detail):
            return "Update failed: \(detail)"
        case .sessionStartFailed(let detail):
            return "Could not start session: \(detail)"
        case .sessionTransferFailed(let detail):
            return "Session transfer failed: \(detail)"
        case .claudeAccountFailed(let operation, let detail):
            return "Claude account \(operation) failed: \(detail)"
        case .codexAccountFailed(let operation, let detail):
            return "Codex account \(operation) failed: \(detail)"
        case .underlying(let domain, let message):
            return "\(domain): \(message)"
        }
    }
}
