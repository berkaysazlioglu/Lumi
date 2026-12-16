import Foundation
import LumiKit

/// Bir paylaşım adımının sonucu (Orca `ClaudeProfileSurfaceOutcome` paritesi).
enum ClaudeProfileOutcome: Equatable, Sendable {
    case linked, synced, merged, unchanged, absent
    /// Hedefte Lumi'nin yönetmediği bir şey var — dokunulmadı.
    case userOwned
}

/// Kurulumun uyarı listesi — kurulum yarıda KESİLMEZ, uyarılar loglanır.
struct ClaudeProfileReport: Sendable, Equatable {
    var outcomes: [String: ClaudeProfileOutcome] = [:]
    var warnings: [String] = []

    mutating func run(_ name: String, _ step: () throws -> ClaudeProfileOutcome) {
        do {
            outcomes[name] = try step()
        } catch {
            warnings.append("\(name): \(error.localizedDescription)")
        }
    }
}

/// Varsayılan home'dan profile paylaşılan girdiler (karar 190; Orca
/// `claude-profile-provisioning.ts` + `claude-profile-sharing.ts`):
/// dizinler symlink, dosyalar KOPYA (Claude ayar dosyalarını yeni inode +
/// rename ile kaydeder; symlink'li dosya ilk kayıtta kopuk bir kopyaya döner).
enum ClaudeProfileSharing {
    /// Claude'un çalışma zamanı durumu — hesaba özeldir, paylaşılmaz (Orca'nın
    /// `CLAUDE_RUNTIME_STATE_ENTRIES` listesi, Claude'un kendi host-config
    /// snapshot dışlamalarıyla aynı).
    static let runtimeStateEntries: Set<String> = [
        ".claude.json", ".claude.json.backup", ".credentials.json", ".session_ingress_token",
        "active-time.json", "antproto.json", "api-dumps", "backups", "bridge-spawn", "cache", "ccr",
        "ccr-home-seed.json", "chrome", "computer-use.lock", "daemon", "debug", "downloads",
        "dump-prompts", "feedback", "feedback-bundles", "file-history", "file-transfers",
        "gh-pr-status-cache.json", "hfi-auth.json", "history.jsonl", "ide", "image-cache", "jobs",
        "local", "local-settings", "logs", "loop.md", "mcp-discovery-cache", "mcp-needs-auth-cache.json",
        "mcp-skill-archives", "paste-cache", "plans", "policy-limits.json", "project-settings",
        "projects", "remote", "remote-control", "remote-settings.json", "scratch", "seed-admin",
        "server-sessions.json", "server.lock", "session-env", "sessions", "shares", "shell-snapshots",
        "startup-perf", "state", "stats-cache.json", "statsig", "storage-v2", "systemd", "tasks",
        "teams", "telemetry", "todos", "traces", "uploads", "usage-data",
    ]

    /// Kendi paylaşım yolu olanlar (settings senkronu, geçmiş linkleri) +
    /// çalışma zamanı durumu.
    static let unsharedEntries: Set<String> = runtimeStateEntries
        .union(["settings.json"])
        .union(ClaudeProfileHistory.directories)

    /// Lumi iyileştirmesi: sır taşıyabilen (`deepseek.env` gibi API anahtarlı
    /// env dosyaları) ve yapılandırma olmayan büyük dosyalar (log'lar, kilitler)
    /// kopyalanmaz — sır kopyası çoğalmasın, her tazelemede MB'larca log okunmasın.
    static let unsharedFileExtensions: Set<String> = ["env", "log", "lock", "pid", "sock"]

    private static let dataExtensions = "(json[5cl]?|ya?ml|toml|txt|ini|env|conf|cfg|xml|plist|db|sqlite3?)"
    /// Yedek / kayıt kopyası adları (eski anahtarlar taşıyabilir) — Orca desenleri.
    private static let backupPatterns: [String] = [
        #"\.(bak|backup|orig|old)\d*([-_ ~][^.]*)?(\.[\d\-_:tz]+)*$|\.tmp$|~$"#,
        #"\.tmp\.(?:[0-9a-f]{8}|\d+\.[0-9a-f]{12})$"#,
        #"\.json\.(bak|backup|orig|old)\d*(\.[^.]+)*$"#,
        "\\.(bak|backup|orig|old)\\d*\\.\(dataExtensions)$",
        " (- )?copy( \\d+| \\(\\d+\\))?\\.\(dataExtensions)$",
    ]

    /// Dizin girdisi paylaşılır mı (dosya/dizin ayrımından önce).
    static func isSharedEntry(_ name: String) -> Bool {
        !unsharedEntries.contains(name) && !name.hasPrefix(".")
            && !name.hasPrefix("daemon") && !name.hasPrefix("agent-memory")
    }

    /// Dosya paylaşılmaz mı (küçük harfle — büyük/küçük harf duyarsız disk).
    static func isUnsharedFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower == "settings.local.json" { return false }
        if unsharedEntries.contains(lower) { return true }
        // Lumi iyileştirmesi: paylaşılmayan bir dosyanın yan dosyaları da
        // (`remote-settings.json.signature.json`, `policy-limits.json.stamp.json`)
        // hesaba özeldir — şirket hesabının uzaktan yönetilen ayar/politika
        // izleri kişisel hesaba taşınmasın.
        if unsharedEntries.contains(where: { lower.hasPrefix($0 + ".") }) { return true }
        if unsharedFileExtensions.contains((lower as NSString).pathExtension) { return true }
        return backupPatterns.contains { lower.range(of: $0, options: .regularExpression) != nil }
    }

    // MARK: - Dizin linki

    /// `target`'ı `source`'a symlink yapar. Hedefte Lumi'nin olmayan bir şey
    /// (dolu dizin, dosya, başka yere giden link) varsa DOKUNMAZ.
    static func linkDirectory(source: URL, target: URL) throws -> ClaudeProfileOutcome {
        guard ClaudeProfileFiles.exists(source) else { return .absent }
        let canonical = source.resolvingSymlinksInPath().path
        if ClaudeProfileFiles.isSymbolicLink(target) {
            let resolved = target.resolvingSymlinksInPath()
            guard ClaudeProfileFiles.exists(resolved), !ClaudeProfileFiles.isSymbolicLink(resolved) else {
                try ClaudeProfileFiles.unlink(target) // kopuk link: yeniden kurulur
                return try createLink(source: source, target: target)
            }
            return resolved.path == canonical ? .unchanged : .userOwned
        }
        if ClaudeProfileFiles.exists(target) {
            guard ClaudeProfileFiles.isDirectory(target),
                  (try FileManager.default.contentsOfDirectory(atPath: target.path)).isEmpty else {
                return .userOwned
            }
            try FileManager.default.removeItem(at: target) // boş dizin
        }
        return try createLink(source: source, target: target)
    }

    private static func createLink(source: URL, target: URL) throws -> ClaudeProfileOutcome {
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        // Kaynağın YOLU linklenir: kullanıcı kaynağı sonradan başka yere
        // bağlarsa profil de onu izler.
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: source)
        return .linked
    }

    // MARK: - Dosya kopyası

    static func copyFile(
        source: URL,
        target: URL,
        render: (Data) -> Data = { $0 }
    ) throws -> ClaudeProfileOutcome {
        guard let raw = FileManager.default.contents(atPath: source.path) else { return .absent }
        let desired = render(raw)
        if ClaudeProfileFiles.isSymbolicLink(target) { return .userOwned }
        if ClaudeProfileFiles.exists(target), FileManager.default.contents(atPath: target.path) == desired {
            return .unchanged
        }
        let mode = (ClaudeProfileFiles.posixMode(source) ?? 0o600) & 0o777
        try ClaudeProfileFiles.writeAtomically(desired, to: target, mode: mode)
        return .synced
    }
}
