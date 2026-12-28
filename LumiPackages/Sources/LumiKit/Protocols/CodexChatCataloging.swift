import Foundation

/// Codex'in bu makinede sunduğu model (karar 214): `models_cache.json`.
public struct CodexModel: Codable, Sendable, Equatable, Identifiable {
    /// `gpt-6.3-astra`
    public let id: String
    public let displayName: String
    /// Artan sırayla (`low`, `medium`, `high`…).
    public let efforts: [String]
    public let defaultEffort: String?

    public init(id: String, displayName: String, efforts: [String], defaultEffort: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.efforts = efforts
        self.defaultEffort = defaultEffort
    }
}

/// Codex chat'inin composer'ına gereken listeler; dosyadan okunur, Codex'e
/// istek gitmez.
public protocol CodexChatCataloging: Sendable {
    /// Listelenebilir modeller, Codex'in sırasıyla; okunamazsa boş.
    func models(codexHome: String?) async -> [CodexModel]
    /// `$ad` ile çağrılan skill'ler (kullanıcı, proje, plugin).
    func skills(codexHome: String?, repoPath: String) async -> [TerminalChatSkill]
}
