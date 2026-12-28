import Foundation
import SQLite3

/// Codex'in thread dizini (`state_<N>.sqlite` → `threads.rollout_path`) —
/// dizin taramadan tek sorgu. Belgelenmiş bir sözleşme değildir: okunamazsa
/// ya da satır yoksa `nil`. Hiç yazılmaz.
enum CodexStateDatabase {
    private static let query = "SELECT rollout_path FROM threads WHERE id = ?1"
    private static let busyTimeoutMs: Int32 = 50

    static func rolloutPath(threadID: String, home: URL) -> String? {
        guard let file = newestDatabase(in: home) else { return nil }
        return path(threadID: threadID, database: file, options: options(for: file))
    }

    /// WAL veritabanını `mode=ro` ile açmak bile yanına `-shm` / `-wal` dosyaları
    /// yaratır; Codex'in dizinine dosya bırakılmaz. O dosyalar zaten varsa bir
    /// Codex çalışıyordur ve son kayıtlar oradadır; yoksa ana dosya eksiksizdir.
    private static func options(for database: URL) -> String {
        let hasWriteAheadLog = ["-wal", "-shm"].allSatisfy {
            FileManager.default.fileExists(atPath: database.path + $0)
        }
        return hasWriteAheadLog ? "mode=ro" : "immutable=1"
    }

    /// Sayı şema sürümüdür; en büyüğü günceldir.
    static func newestDatabase(in home: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        let newest = names.compactMap { name -> (version: Int, name: String)? in
            guard name.hasPrefix("state_"), name.hasSuffix(".sqlite"),
                  let version = Int(name.dropFirst("state_".count).dropLast(".sqlite".count)) else { return nil }
            return (version, name)
        }.max { $0.version < $1.version }
        return newest.map { home.appendingPathComponent($0.name) }
    }

    private static func path(threadID: String, database: URL, options: String) -> String? {
        var connection: OpaquePointer?
        defer { sqlite3_close_v2(connection) }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2("\(database.absoluteString)?\(options)", &connection, flags, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(connection, busyTimeoutMs)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        // SQLITE_TRANSIENT: SQLite metni kopyalar.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, threadID, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }
}
