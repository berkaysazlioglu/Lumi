import Foundation
import LumiKit

/// Codex chat'inin model ve skill listeleri, Codex'in kendi dosyalarından
/// (karar 214). Codex çalıştırılmaz, ağa çıkılmaz; okunamayan dosya boş listedir.
public struct CodexChatCatalog: CodexChatCataloging {
    private let home: URL
    private let defaultCodexHome: URL

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.home = home
        defaultCodexHome = AgentDataRoots(home: home, environment: environment).codex
    }

    public func models(codexHome: String?) async -> [CodexModel] {
        let file = root(codexHome).appendingPathComponent("models_cache.json")
        return await Task.detached(priority: .userInitiated) { Self.models(in: file) }.value
    }

    public func skills(codexHome: String?, repoPath: String) async -> [TerminalChatSkill] {
        let scanner = CodexSkillScanner(
            home: home, codexHome: root(codexHome), repo: URL(fileURLWithPath: repoPath, isDirectory: true)
        )
        return await Task.detached(priority: .userInitiated) { scanner.skills() }.value
    }

    private func root(_ codexHome: String?) -> URL {
        codexHome.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultCodexHome
    }

    // MARK: - Modeller

    /// Codex'in seçicisindeki liste: gizli modeller (`visibility: hide`) yok,
    /// sıra `priority`'dir.
    static func models(in file: URL) -> [CodexModel] {
        guard let data = try? Data(contentsOf: file),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return [] }
        return models
            .filter { $0["visibility"] as? String == "list" }
            .sorted { priority($0) < priority($1) }
            .compactMap(model)
    }

    private static func priority(_ fields: [String: Any]) -> Int {
        fields["priority"] as? Int ?? .max
    }

    private static func model(_ fields: [String: Any]) -> CodexModel? {
        guard let id = fields["slug"] as? String, !id.isEmpty else { return nil }
        let levels = fields["supported_reasoning_levels"] as? [[String: Any]] ?? []
        return CodexModel(
            id: id, displayName: fields["display_name"] as? String ?? id,
            efforts: levels.compactMap { $0["effort"] as? String },
            defaultEffort: fields["default_reasoning_level"] as? String
        )
    }
}
