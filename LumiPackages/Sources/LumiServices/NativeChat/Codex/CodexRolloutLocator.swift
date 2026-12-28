import Foundation
import LumiKit

/// Thread'in rollout dosyasını bulur (karar 214). Yalnız thread'in kendi
/// `CODEX_HOME`'una bakılır: başka hesabın sohbeti gösterilmez.
struct CodexRolloutLocator: Sendable {
    let home: URL

    /// Kesin yol → durum veritabanı → dizin taraması. Tarama pahalıdır;
    /// dosyayı bekleyen döngü onu seyrek ister.
    func locate(threadID: String, hint: String?, searchesDirectories: Bool) -> URL? {
        let known = [hint, CodexStateDatabase.rolloutPath(threadID: threadID, home: home)]
        for case let path? in known {
            let file = URL(fileURLWithPath: path)
            if CodexRolloutName(file)?.threadID == threadID.lowercased(), Self.exists(file) { return file }
        }
        return searchesDirectories ? search { $0.threadID == threadID.lowercased() } : nil
    }

    /// `history_base` fiziksel dosyayı kendi kimliğiyle anar.
    func rollout(physicalID: String) -> URL? {
        search { $0.physicalID == physicalID.lowercased() }
    }

    // MARK: - Tarama

    private func search(_ matches: (CodexRolloutName) -> Bool) -> URL? {
        for name in ["sessions", "archived_sessions"] {
            if let file = newest(in: home.appendingPathComponent(name, isDirectory: true), matches) { return file }
        }
        return nil
    }

    /// Yıl / ay / gün dizinleri yeniden eskiye; ad zaman damgasıyla başladığı
    /// için dizindeki en büyük ad en yenisidir.
    private func newest(in directory: URL, _ matches: (CodexRolloutName) -> Bool) -> URL? {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let sorted = entries.filter { !$0.hasPrefix(".") }.sorted(by: >)
        if let file = sorted.first(where: { CodexRolloutName(fileName: $0).map(matches) == true }) {
            return directory.appendingPathComponent(file)
        }
        for name in sorted where name.allSatisfy(\.isNumber) {
            if let file = newest(in: directory.appendingPathComponent(name, isDirectory: true), matches) { return file }
        }
        return nil
    }

    private static func exists(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path)
    }
}

/// `rollout-2026-12-24T16-02-36-<thread>[_<rollout>].jsonl`. Sıkıştırılmış
/// (`.zst`) eski sohbetler okunamaz, eşleşmez.
struct CodexRolloutName: Equatable {
    let threadID: String
    /// Geri sarılmış thread'in parçasında dosyanın kendi kimliği.
    let physicalID: String

    private static let prefixLength = "rollout-YYYY-MM-DDTHH-MM-SS-".count
    private static let suffix = ".jsonl"

    init?(_ file: URL) {
        self.init(fileName: file.lastPathComponent)
    }

    init?(fileName: String) {
        guard fileName.hasPrefix("rollout-"), fileName.hasSuffix(Self.suffix), fileName.count > Self.prefixLength else {
            return nil
        }
        let ids = fileName.dropFirst(Self.prefixLength).dropLast(Self.suffix.count)
            .split(separator: "_", omittingEmptySubsequences: false).map { $0.lowercased() }
        guard (1...2).contains(ids.count), ids.allSatisfy({ UUID(uuidString: $0) != nil }) else { return nil }
        threadID = ids[0]
        physicalID = ids[ids.count - 1]
    }
}
