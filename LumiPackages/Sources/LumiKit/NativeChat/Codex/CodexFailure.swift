import Foundation

/// Yarıda kalan turun bildirimi (`task_complete.error`). Başarısız tur için
/// Codex hook göndermez — tek kanıt rollout'tur.
enum CodexFailure {
    private static let agent = "Codex"
    private static let fullPercent = 100.0
    private static let sessionMinutes = 300
    private static let weeklyMinutes = 10_080

    static func alert(_ error: [String: Any], limits: [CodexRateWindow]) -> TerminalChatAlert {
        let reason: TerminalChatFailureCopy.Reason = switch code(error["codex_error_info"]) {
        case "usage_limit_exceeded": .usageLimit(usageLimit(limits))
        case "unauthorized": .notSignedIn
        case "context_window_exceeded": .contextFull
        case "server_overloaded": .overloaded
        default: .other
        }
        return TerminalChatFailureCopy.alert(reason, agent: agent, detail: error["message"] as? String ?? "")
    }

    /// Düz metin ya da tek anahtarlı nesne.
    private static func code(_ info: Any?) -> String? {
        (info as? String) ?? (info as? [String: Any])?.keys.first
    }

    /// Dolu pencere (birden çoksa en geç sıfırlanan).
    private static func usageLimit(_ limits: [CodexRateWindow]) -> TerminalChatUsageLimit {
        let full = limits.filter { $0.usedPercent >= fullPercent }
            .max { ($0.resetsAt ?? .distantPast) < ($1.resetsAt ?? .distantPast) }
        let name = full.flatMap { window -> String? in
            switch window.minutes {
            case sessionMinutes: "session"
            case weeklyMinutes: "weekly"
            default: nil
            }
        }
        return TerminalChatUsageLimit(name: name, resetsAt: full?.resetsAt)
    }
}

/// `token_count.rate_limits` penceresi.
struct CodexRateWindow: Sendable, Equatable {
    let usedPercent: Double
    let minutes: Int?
    let resetsAt: Date?

    init?(_ fields: Any?) {
        guard let fields = fields as? [String: Any], let used = fields["used_percent"] as? Double else { return nil }
        usedPercent = used
        minutes = fields["window_minutes"] as? Int
        resetsAt = (fields["resets_at"] as? Double).map(Date.init(timeIntervalSince1970:))
    }
}
