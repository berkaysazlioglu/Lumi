import Foundation

/// Prompts ekranının sekmeleri (karar 153). Son seçilen sekme kütüphane
/// ayarlarında saklanır.
public enum PromptLibraryTab: String, Sendable, CaseIterable {
    case prompts
    case chats

    public var title: String {
        switch self {
        case .prompts: "Prompts"
        case .chats: "Chats"
        }
    }
}

/// Diskteki bir Claude sohbeti — prompt'ların okunduğu transcript dosyası
/// (`~/.claude/projects/<proje>/<oturum>.jsonl`) ve çevresindeki her şey
/// (karar 153).
public struct PromptChat: Sendable, Equatable, Identifiable {
    /// Oturum kimliği (transcript'in dosya adı).
    public let id: String
    /// `/rename` adı → Claude'un ürettiği başlık → ilk prompt.
    public var title: String
    public var project: String
    public var cwd: String
    public var transcriptPath: String
    /// Transcript'in son değişme zamanı.
    public var lastActivity: Date
    /// Kullanıcının bu sohbette yazdığı prompt sayısı.
    public var promptCount: Int
    /// Son cevabın modeli (ham kimlik).
    public var model: String?
    /// Sohbetin diskte kapladığı toplam alan: transcript + alt ajan / araç
    /// sonucu dosyaları + scratchpad + dosya geçmişi.
    public var sizeBytes: Int64
    /// Sohbeti kullanan bir Claude süreci hâlâ çalışıyor — silinemez.
    public var isRunning: Bool

    public init(
        id: String,
        title: String,
        project: String,
        cwd: String,
        transcriptPath: String,
        lastActivity: Date,
        promptCount: Int = 0,
        model: String? = nil,
        sizeBytes: Int64 = 0,
        isRunning: Bool = false
    ) {
        self.id = id
        self.title = title
        self.project = project
        self.cwd = cwd
        self.transcriptPath = transcriptPath
        self.lastActivity = lastActivity
        self.promptCount = promptCount
        self.model = model
        self.sizeBytes = sizeBytes
        self.isRunning = isRunning
    }

    public static let untitled = "Untitled chat"
    /// Başlık olarak kullanılan ilk prompt'un üst sınırı.
    public static let maxTitleLength = 160

    public var modelLabel: String { PromptModelLabel.label(for: model) }
}

/// Sohbet listesinin filtresi: başlıkta arama + proje.
public struct PromptChatFilter: Sendable, Equatable {
    public var query: String
    public var project: String?

    public init(query: String = "", project: String? = nil) {
        self.query = query
        self.project = project
    }

    public var isActive: Bool { !trimmedQuery.isEmpty || project != nil }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    public func matches(_ chat: PromptChat) -> Bool {
        if let project, chat.project != project { return false }
        let needle = trimmedQuery
        guard !needle.isEmpty else { return true }
        return chat.title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    public func apply(to chats: [PromptChat]) -> [PromptChat] {
        isActive ? chats.filter(matches) : chats
    }
}

/// Claude sohbetlerini listeleyen ve silen sınır (karar 153).
public protocol PromptChatManaging: Sendable {
    /// Tüm Claude projelerindeki üst düzey transcript'ler, son etkinliğe göre
    /// yeni → eski.
    func listChats(roots: [PromptProjectRoot]) async -> [PromptChat]
    /// Sohbeti ve ona ait her şeyi kaldırır: transcript, alt ajan / araç sonucu
    /// dosyaları, scratchpad, dosya geçmişi, oturum ortamı ve `history.jsonl`
    /// satırları. Çalışan sohbet silinmez (`LumiError.chatDeletionFailed`).
    func deleteChat(_ chat: PromptChat) async throws
}
