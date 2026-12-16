import Foundation
import LumiKit

/// `~/.codex/hooks.json` saf düzenleyicisi (karar 45). Codex bilinmeyen üst
/// düzey alanları reddeder: dosya yalnız `{"hooks": {...}}` taşır.
enum CodexHookSettings {
    /// Orca `CODEX_EVENTS`: Pre/PostToolUse canlı araç bilgisini, PermissionRequest
    /// karar bekleme sinyalini besler (hook karar vermez, Codex kendi onay
    /// arayüzünü gösterir). `Interrupt` (Codex 0.150+, karar 189) Esc ile kesilen
    /// turn'ün ateşlediği tek hook'tur; eski Codex bilinmeyen anahtarı yok sayar.
    static let events = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
        "PostToolUse", "SubagentStart", "SubagentStop", "Stop", "Interrupt",
    ]
    static let timeoutSeconds = 10
    /// Codex'in olay başına üst sınırı: `Interrupt` / `SessionEnd` en fazla 3 sn
    /// (aşan değer açılışta uyarı doğurur — Orca `normalizeCodexHookTimeoutSec`).
    static let shortEventTimeoutCap = 3
    private static let shortTimeoutEvents: Set<String> = ["Interrupt", "SessionEnd"]

    static func timeout(for event: String) -> Int {
        let base = max(1, timeoutSeconds)
        return shortTimeoutEvents.contains(event) ? min(shortEventTimeoutCap, base) : base
    }

    static func managedHook(command: String, event: String) -> [String: Any] {
        ["type": "command", "command": command, "timeout": timeout(for: event)]
    }

    /// Yönetilen grupların `config.toml` güven kayıtları (`hooks.json` yolu çözülmüş).
    static func trustEntries(hooksPath: String, command: String, groupIndex: [String: Int]) -> [CodexHookTrust.Entry] {
        events.compactMap { event in
            guard let label = CodexHookTrust.eventLabels[event], let group = groupIndex[event] else { return nil }
            return CodexHookTrust.Entry(
                key: CodexHookTrust.key(hooksPath: hooksPath, label: label, group: group),
                hash: CodexHookTrust.trustedHash(label: label, command: command, timeoutSeconds: timeout(for: event))
            )
        }
    }

    /// Lumi'nin bu komutla üretebileceği bütün güven hash'leri (eski kayıt süpürmesi).
    static func ownedHashes(command: String) -> Set<String> {
        Set(CodexHookTrust.eventLabels.map { event, label in
            CodexHookTrust.trustedHash(label: label, command: command, timeoutSeconds: timeout(for: event))
        })
    }

    static func isLumiCommand(_ command: String) -> Bool {
        command.contains(AgentHookScript.managedNeedle(for: .codex))
    }

    /// Yönetilen grubu her event'e ekler; eski Lumi gruplarını süpürür.
    /// Dönüş: yeni kök, değişti mi, event → bizim grubun indeksi (güven anahtarı için).
    static func applyManaged(
        to root: [String: Any],
        command: String
    ) -> (root: [String: Any], changed: Bool, groupIndex: [String: Int]) {
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        var changed = false
        var indices: [String: Int] = [:]
        for event in events {
            let current = hooks[event] as? [[String: Any]] ?? []
            var next = current.filter { group in
                !(group["hooks"] as? [[String: Any]] ?? []).contains { entry in
                    guard let existing = entry["command"] as? String, isLumiCommand(existing) else { return false }
                    return existing != command
                }
            }
            let desired = managedHook(command: command, event: event)
            // Zaman aşımı değişen (eski) grubumuz yeniden yazılır: hash'i ona bağlıdır.
            next.removeAll { isOurGroup($0, command: command) && !isGroup($0, holding: desired) }
            if let index = next.firstIndex(where: { isOurGroup($0, command: command) }) {
                indices[event] = index
            } else {
                next.append(["hooks": [desired]])
                indices[event] = next.count - 1
            }
            if !NSArray(array: next).isEqual(to: current) {
                changed = true
                hooks[event] = next
            }
        }
        return (["hooks": hooks], changed, indices)
    }

    static func removeManaged(from root: [String: Any]) -> (root: [String: Any], changed: Bool) {
        guard var hooks = root["hooks"] as? [String: Any] else { return (root, false) }
        var changed = false
        for (name, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            let cleaned = groups.filter { group in
                !(group["hooks"] as? [[String: Any]] ?? []).contains {
                    ($0["command"] as? String).map(isLumiCommand) == true
                }
            }
            guard cleaned.count != groups.count else { continue }
            changed = true
            if cleaned.isEmpty {
                hooks.removeValue(forKey: name)
            } else {
                hooks[name] = cleaned
            }
        }
        return (["hooks": hooks], changed)
    }

    private static func isGroup(_ group: [String: Any], holding hook: [String: Any]) -> Bool {
        guard let entries = group["hooks"] as? [[String: Any]], entries.count == 1 else { return false }
        return NSDictionary(dictionary: entries[0]).isEqual(to: hook)
    }

    private static func isOurGroup(_ group: [String: Any], command: String) -> Bool {
        guard let entries = group["hooks"] as? [[String: Any]], entries.count == 1,
              let existing = entries[0]["command"] as? String else { return false }
        return existing == command && group["matcher"] == nil
    }
}
