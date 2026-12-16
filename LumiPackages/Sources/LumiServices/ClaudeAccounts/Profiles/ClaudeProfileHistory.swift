import Foundation
import LumiKit

/// Konuşma geçmişinin paylaşımı (karar 190; Orca `claude-profile-history.ts`).
///
/// Geçmiş dizinleri varsayılan home'unkine linklenir: hesap değişince
/// transcript'ler kaybolmaz, `claude --resume <id>` her hesapta çalışır ve
/// Lumi'nin `~/.claude/projects`'i okuyan bütün yüzeyleri (Agent History,
/// Prompts/Chats, terminal chat'i, telefon) yönetilen hesapların sohbetlerini
/// de görür. `sessions` BİLEREK paylaşılmaz: canlı süreç kaydı home'a özeldir.
/// `history.jsonl` varsayılan home'daki dosyaya linklenir; profilde zaten
/// biriken satırlar önce (tekrarsız) oraya eklenir.
enum ClaudeProfileHistory {
    static let directories: Set<String> = [
        "projects", "session-env", "file-history", "shell-snapshots", "todos",
        "paste-cache", "tasks", "plans", "transcripts",
    ]
    static let historyFileName = "history.jsonl"
    /// Linke çevrilirken profildeki geçmiş dosyasının beklediği ad.
    static let pendingSuffix = ".lumi-merge"
    /// Bekleyen dosyaya bu süre yazılmadıysa onu tutan canlı süreç yoktur.
    static let pendingRetention: TimeInterval = 3_600

    static func share(profileHome: URL, defaultHome: URL, report: inout ClaudeProfileReport) {
        for name in directories.sorted() {
            report.run(name) {
                try shareDirectory(
                    profile: profileHome.appendingPathComponent(name),
                    shared: defaultHome.appendingPathComponent(name)
                )
            }
        }
        report.run(historyFileName) {
            try shareHistoryFile(profileHome: profileHome, defaultHome: defaultHome)
        }
    }

    // MARK: - Dizinler

    /// Profildeki gerçek dizinin girdileri ortak dizine — YALNIZ o adda bir şey
    /// yoksa — taşınır (atomik, üzerine yazmadan); dizin boşalırsa linke döner.
    /// Çakışan girdi profilde kalır ve dizin link olmaz (veri kaybı yerine).
    static func shareDirectory(profile: URL, shared: URL) throws -> ClaudeProfileOutcome {
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        if ClaudeProfileFiles.isDirectory(profile), !ClaudeProfileFiles.isSymbolicLink(profile) {
            let conflicts = try moveEntries(from: profile, into: shared)
            guard conflicts == 0 else {
                throw ClaudeProfileLocations.refusal(
                    "\(conflicts) entr\(conflicts == 1 ? "y" : "ies") in \(profile.lastPathComponent) already exist in your own Claude folder; kept private"
                )
            }
            try FileManager.default.removeItem(at: profile)
        }
        return try ClaudeProfileSharing.linkDirectory(source: shared, target: profile)
    }

    /// Çakışan girdi sayısını döndürür. Dizin çakışmasında içine inilir.
    private static func moveEntries(from source: URL, into destination: URL) throws -> Int {
        var conflicts = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: source.path) {
            let from = source.appendingPathComponent(name)
            let to = destination.appendingPathComponent(name)
            if try ClaudeProfileFiles.moveWithoutOverwrite(from: from, to: to) { continue }
            let bothDirectories = ClaudeProfileFiles.isDirectory(from) && ClaudeProfileFiles.isDirectory(to)
                && !ClaudeProfileFiles.isSymbolicLink(to)
            guard bothDirectories else {
                conflicts += 1
                continue
            }
            let nested = try moveEntries(from: from, into: to)
            conflicts += nested
            if nested == 0 { try FileManager.default.removeItem(at: from) }
        }
        return conflicts
    }

    // MARK: - history.jsonl

    static func shareHistoryFile(profileHome: URL, defaultHome: URL) throws -> ClaudeProfileOutcome {
        let source = profileHome.appendingPathComponent(historyFileName)
        let destination = defaultHome.appendingPathComponent(historyFileName)
        if !ClaudeProfileFiles.exists(destination) {
            _ = try ClaudeProfileFiles.publishWithoutOverwrite(Data(), to: destination, mode: 0o600)
        }
        let pending = profileHome.appendingPathComponent(historyFileName + pendingSuffix)
        try drainPending(pending, into: destination)
        if ClaudeProfileFiles.isSymbolicLink(source) {
            return source.resolvingSymlinksInPath().path == destination.resolvingSymlinksInPath().path
                ? .unchanged : .userOwned
        }
        if ClaudeProfileFiles.exists(source) {
            guard ClaudeProfileFiles.isRegularFile(source),
                  try ClaudeProfileFiles.moveWithoutOverwrite(from: source, to: pending) else { return .userOwned }
        }
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: destination)
        try drainPending(pending, into: destination)
        return .linked
    }

    /// Bekleyen dosyanın ortak dosyada olmayan satırları eklenir. Dosya yalnız
    /// bir süredir yazılmıyorsa silinir: rename'den önce onu açmış bir claude
    /// süreci hâlâ ekleme yapıyor olabilir, sonraki tazeleme onları da alır.
    static func drainPending(_ pending: URL, into destination: URL, now: Date = Date()) throws {
        guard ClaudeProfileFiles.isRegularFile(pending),
              let data = FileManager.default.contents(atPath: pending.path) else { return }
        let existing = Set(String(decoding: FileManager.default.contents(atPath: destination.path) ?? Data(),
                                  as: UTF8.self).split(separator: "\n").map(String.init))
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            .filter { !$0.isEmpty && !existing.contains($0) }
        try append(lines, to: destination)
        let modified = ClaudeProfileFiles.attributes(pending)?[.modificationDate] as? Date ?? now
        if now.timeIntervalSince(modified) > pendingRetention {
            try FileManager.default.removeItem(at: pending)
        }
    }

    private static func append(_ lines: [String], to destination: URL) throws {
        guard !lines.isEmpty else { return }
        let handle = try FileHandle(forUpdating: destination)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        var prefix = ""
        if size > 0 {
            try handle.seek(toOffset: size - 1)
            if handle.readData(ofLength: 1) != Data([0x0A]) { prefix = "\n" }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: Data((prefix + lines.joined(separator: "\n") + "\n").utf8))
    }
}
