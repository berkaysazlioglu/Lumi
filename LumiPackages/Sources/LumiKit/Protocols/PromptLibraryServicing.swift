import Foundation

// MARK: - Kalıcılık

/// Kütüphane dosyasına eklenen tek değişiklik. Dosya bir ek-günlüğüdür: aynı
/// kimliğin son satırı geçerlidir, silme bir mezar taşıdır (karar 152).
public enum PromptLibraryChange: Sendable, Equatable {
    case upsert(PromptRecord)
    case delete(id: String)
}

public struct PromptLibrarySnapshot: Sendable, Equatable {
    public var records: [PromptRecord]
    /// Kullanıcının sildiği kimlikler — yeniden yüklemede geri gelmezler.
    public var deletedIDs: Set<String>
    public var settings: PromptLibrarySettings

    public init(
        records: [PromptRecord] = [],
        deletedIDs: Set<String> = [],
        settings: PromptLibrarySettings = PromptLibrarySettings()
    ) {
        self.records = records
        self.deletedIDs = deletedIDs
        self.settings = settings
    }
}

/// Prompt kütüphanesinin disk sınırı (`~/.lumi/prompts/`).
public protocol PromptLibraryPersisting: Sendable {
    /// Dosya yoksa boş anlık görüntü; bozuk satırlar atlanır.
    func load() async -> PromptLibrarySnapshot
    func append(_ changes: [PromptLibraryChange]) async throws
    /// Tüm kayıtları ve mezar taşlarını siler (ayarlar kalır).
    func reset() async throws
    func saveSettings(_ settings: PromptLibrarySettings) async throws
}

// MARK: - Kaynak (Claude transcript'leri + history.jsonl)

public struct PromptImportProgress: Sendable, Equatable {
    public var filesDone: Int
    public var filesTotal: Int
    public var promptsFound: Int

    public init(filesDone: Int, filesTotal: Int, promptsFound: Int) {
        self.filesDone = filesDone
        self.filesTotal = filesTotal
        self.promptsFound = promptsFound
    }
}

/// Claude'un kendi kayıtlarından prompt okuyan sınır (karar 152).
public protocol PromptSourceReading: Sendable {
    /// Tüm Claude projelerinin transcript'leri + transcript'i kalmamış
    /// oturumlar için `history.jsonl`. `knownSessions`: kütüphanede zaten
    /// transcript kaynaklı kaydı olan oturumlar — onların history satırları
    /// tekrar eklenmez. İptal edilirse o ana kadar bulunanlar döner.
    func importAll(
        knownSessions: Set<String>,
        roots: [PromptProjectRoot],
        progress: @escaping @Sendable (PromptImportProgress) -> Void
    ) async -> [PromptRecord]

    /// Tek oturumun transcript'indeki (son taramadan beri) prompt'lar — canlı
    /// yakalama. Transcript bulunamazsa boş.
    func scanSession(_ sessionID: String, roots: [PromptProjectRoot]) async -> [PromptRecord]
}

// MARK: - Etiketleme (haiku)

public struct PromptTagInput: Sendable, Equatable {
    public let id: String
    public let text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

/// Prompt'ları sınıflandıran sınır (karar 152) — `claude -p --model haiku`,
/// kullanıcının aboneliğiyle. Hatalar `LumiError.cliNotFound` ya da
/// `.promptTaggingFailed`.
public protocol PromptTagging: Sendable {
    /// Örnek prompt'lardan 5–15 etiketlik bir küme önerir. `focus`: isteğe bağlı
    /// yön ("word-puzzle oyununun mekanikleri özelinde").
    func suggestTags(samples: [String], focus: String) async throws -> [PromptTag]
    /// Her prompt için verilen kümeden etiket seçer. Dönen sözlük her girdi
    /// kimliğini taşır; hiçbir etiket uymadıysa boş dizi.
    func assignTags(to prompts: [PromptTagInput], tags: [PromptTag]) async throws -> [String: [String]]
}
