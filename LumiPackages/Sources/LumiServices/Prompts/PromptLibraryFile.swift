import Foundation
import LumiKit

/// Prompt kütüphanesinin diski (karar 152): `~/.lumi/prompts/prompts.jsonl` +
/// `settings.json`.
///
/// `prompts.jsonl` bir ek-günlüğüdür: her satır bir kayıt (aynı kimliğin son
/// satırı geçerlidir) ya da bir mezar taşıdır (`{"id":…,"deleted":true}`).
/// On binlerce prompt'luk bir kütüphanede yakalanan her prompt için bütün
/// dosyayı yeniden yazmamak için değişiklikler yalnız eklenir; ölü satırlar
/// birikince açılışta sıkıştırılır. Mezar taşları aynı zamanda "bunu sildim,
/// yeniden yüklemede getirme" belleğidir.
public actor PromptLibraryFile: PromptLibraryPersisting {
    private let directory: URL
    private let fileManager = FileManager.default

    /// Ölü satır sayısı bu eşiği VE canlı satır sayısını aşınca sıkıştırılır.
    static let compactionSlack = 2_000

    public init(directory: URL) {
        self.directory = directory
    }

    private var recordsFile: URL { directory.appendingPathComponent("prompts.jsonl") }
    private var settingsFile: URL { directory.appendingPathComponent("settings.json") }

    // MARK: - Okuma

    public func load() async -> PromptLibrarySnapshot {
        var snapshot = PromptLibrarySnapshot(settings: loadSettings())
        guard let data = try? Data(contentsOf: recordsFile, options: .mappedIfSafe) else { return snapshot }
        var records: [String: PromptRecord] = [:]
        var deleted = Set<String>()
        var lineCount = 0
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            lineCount += 1
            // Yarım kalmış son satır (çökme) ya da bozuk satır atlanır.
            guard let change = PromptLibraryCodec.decodeChange(Data(line)) else { continue }
            switch change {
            case .upsert(let record):
                records[record.id] = record
                deleted.remove(record.id)
            case .delete(let id):
                records.removeValue(forKey: id)
                deleted.insert(id)
            }
        }
        snapshot.records = Array(records.values)
        snapshot.deletedIDs = deleted
        let live = records.count + deleted.count
        if lineCount - live > max(Self.compactionSlack, live) {
            do {
                try rewrite(snapshot)
            } catch {
                // Sıkıştırma bir iyileştirmedir; başarısızsa günlük olduğu gibi kalır.
                LumiLog.logger("prompts").error("compaction failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        return snapshot
    }

    private func loadSettings() -> PromptLibrarySettings {
        guard let data = try? Data(contentsOf: settingsFile) else { return PromptLibrarySettings() }
        return PromptLibraryCodec.decodeSettings(data) ?? PromptLibrarySettings()
    }

    // MARK: - Yazma

    public func append(_ changes: [PromptLibraryChange]) async throws {
        guard !changes.isEmpty else { return }
        var payload = Data()
        for change in changes {
            payload.append(try PromptLibraryCodec.encode(change))
            payload.append(0x0A)
        }
        try write("prompts.jsonl") {
            try ensureDirectory()
            if !fileManager.fileExists(atPath: recordsFile.path) {
                fileManager.createFile(atPath: recordsFile.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: recordsFile)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: payload)
        }
    }

    public func reset() async throws {
        try write("prompts.jsonl") {
            guard fileManager.fileExists(atPath: recordsFile.path) else { return }
            try fileManager.removeItem(at: recordsFile)
        }
    }

    public func saveSettings(_ settings: PromptLibrarySettings) async throws {
        try write("settings.json") {
            try ensureDirectory()
            try PromptLibraryCodec.encode(settings).write(to: settingsFile, options: .atomic)
        }
    }

    /// Canlı kayıtlar + mezar taşlarıyla dosyayı baştan yazar (atomik).
    private func rewrite(_ snapshot: PromptLibrarySnapshot) throws {
        var payload = Data()
        for record in snapshot.records {
            payload.append(try PromptLibraryCodec.encode(.upsert(record)))
            payload.append(0x0A)
        }
        for id in snapshot.deletedIDs.sorted() {
            payload.append(try PromptLibraryCodec.encode(.delete(id: id)))
            payload.append(0x0A)
        }
        try payload.write(to: recordsFile, options: .atomic)
    }

    private func ensureDirectory() throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func write(_ file: String, _ operation: () throws -> Void) throws {
        do {
            try operation()
        } catch {
            throw LumiError.configIOFailed(file: "prompts/\(file)", detail: error.localizedDescription)
        }
    }
}

/// Kütüphane satırlarının ve ayar dosyasının JSON eşlemesi. `Codable` değil:
/// bilinmeyen anahtarlar sessizce geçilir, eksik alan satırı düşürmez (Lumi'nin
/// config codec'leriyle aynı tolerans).
enum PromptLibraryCodec {
    static func encode(_ change: PromptLibraryChange) throws -> Data {
        let object: [String: Any]
        switch change {
        case .delete(let id):
            object = ["id": id, "deleted": true]
        case .upsert(let record):
            var fields: [String: Any] = [
                "id": record.id,
                "text": record.text,
                "ts": Int64((record.date.timeIntervalSince1970 * 1000).rounded()),
                "cwd": record.cwd,
                "project": record.project,
            ]
            if let model = record.model { fields["model"] = model }
            if let sessionID = record.sessionID { fields["session"] = sessionID }
            if let tags = record.tags { fields["tags"] = tags }
            object = fields
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    static func decodeChange(_ data: Data) -> PromptLibraryChange? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = object["id"] as? String, !id.isEmpty else { return nil }
        if object["deleted"] as? Bool == true { return .delete(id: id) }
        guard let text = object["text"] as? String,
              let timestamp = (object["ts"] as? NSNumber)?.int64Value else { return nil }
        return .upsert(PromptRecord(
            id: id,
            text: text,
            date: Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000),
            cwd: object["cwd"] as? String ?? "",
            project: object["project"] as? String ?? "unknown",
            model: object["model"] as? String,
            sessionID: object["session"] as? String,
            tags: object["tags"] as? [String]
        ))
    }

    static func encode(_ settings: PromptLibrarySettings) throws -> Data {
        let object: [String: Any] = [
            "captureEnabled": settings.captureEnabled,
            "selectedTab": settings.selectedTab.rawValue,
            "tags": settings.tags.map { ["id": $0.id, "name": $0.name, "description": $0.detail] },
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    static func decodeSettings(_ data: Data) -> PromptLibrarySettings? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let tags = (object["tags"] as? [[String: Any]] ?? []).compactMap { item -> PromptTag? in
            guard let name = item["name"] as? String else { return nil }
            return PromptTag(
                id: item["id"] as? String ?? UUID().uuidString,
                name: name,
                detail: item["description"] as? String ?? ""
            )
        }
        return PromptLibrarySettings(
            captureEnabled: object["captureEnabled"] as? Bool ?? false,
            tags: PromptTagRules.sanitized(tags),
            selectedTab: (object["selectedTab"] as? String).flatMap(PromptLibraryTab.init(rawValue:)) ?? .prompts
        )
    }
}
