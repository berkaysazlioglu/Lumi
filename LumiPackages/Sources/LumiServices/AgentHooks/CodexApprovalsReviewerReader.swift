import Foundation
import LumiKit

/// Codex `PermissionRequest`'ini kimin karara bağladığını rollout'tan okur
/// (karar 189; Orca `readApprovalsReviewer` / `codexTurnApprovalsAreAutoReviewed`).
///
/// Codex'in `approvals_reviewer` ayarı `user` (insan) ya da `auto_review`
/// (Codex'in kendi onay ajanı; eski adı `guardian_subagent`) olur. İkincisinde
/// `PermissionRequest` ateşlenir ama kimse insanı beklemez — terminal "karar
/// bekliyor" olmamalı. Değer turn başındaki `turn_context` ya da
/// `thread_settings_applied` kaydındadır.
///
/// Orca rollout'u artımlı imleçle okur; Lumi yalnız `PermissionRequest`'te
/// dosyanın son `tailBytes`'ını tarar. Kanıt bulunamazsa `false` — insan onayını
/// gizlemektense istemi göstermek güvenlidir (Orca'nın da varsayılanı).
enum CodexApprovalsReviewerReader {
    /// Turn başı genellikle bu pencerededir; daha uzun turn'de kanıt kaçarsa
    /// güvenli tarafa (insan bekleniyor) düşülür.
    static let tailBytes = 512 * 1024
    private static let marker = Data("\"approvals_reviewer\"".utf8)

    /// Kabul edilen olayı onay hakemine göre zenginleştirir (yalnız Codex `PermissionRequest`).
    static func enrich(_ event: AgentHookEvent) -> AgentHookEvent {
        guard event.provider == .codex, event.kind == .permissionRequest,
              let path = event.transcriptPath, isAutoReviewed(transcriptPath: path) else { return event }
        var enriched = event
        enriched.isApprovalAutoReviewed = true
        return enriched
    }

    static func isAutoReviewed(transcriptPath: String) -> Bool {
        guard let tail = readTail(path: transcriptPath) else { return false }
        return latestReviewer(inJSONL: tail) == "auto_review"
    }

    /// JSONL satırlarındaki en son hakem kanıtı (`user` / `auto_review`).
    static func latestReviewer(inJSONL data: Data) -> String? {
        var reviewer: String?
        for line in data.split(separator: UInt8(ascii: "\n")) where line.range(of: marker) != nil {
            guard let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let value = reviewerValue(in: record) else { continue }
            reviewer = value
        }
        return reviewer
    }

    private static func reviewerValue(in record: [String: Any]) -> String? {
        let payload = record["payload"] as? [String: Any]
        let candidate: Any?
        switch record["type"] as? String {
        case "turn_context":
            candidate = payload?["approvals_reviewer"]
        case "event_msg" where payload?["type"] as? String == "thread_settings_applied":
            candidate = (payload?["thread_settings"] as? [String: Any])?["approvals_reviewer"]
        default:
            candidate = nil
        }
        switch candidate as? String {
        case "user": return "user"
        case "auto_review", "guardian_subagent": return "auto_review"
        default: return nil
        }
    }

    private static func readTail(path: String) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil,
              var data = try? handle.readToEnd() else { return nil }
        // Kesilen ilk satır yarımdır; atılır.
        if start > 0, let newline = data.firstIndex(of: UInt8(ascii: "\n")) {
            data = data[data.index(after: newline)...]
        }
        return data
    }
}
