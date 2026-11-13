import Foundation

/// Kullanıcının Claude'a yazdığı tek bir prompt (karar 152).
///
/// Kimlik kaynağa göre değişir: transcript'ten gelen kayıt o user turunun
/// `uuid`'sini taşır (canlı yakalama ile toplu yükleme aynı kimliği üretir,
/// tekrar eklenmez); transcript'i silinmiş eski oturumların prompt'ları
/// `history.jsonl`'den gelir ve `h:<oturum>:<ms>` kimliğini alır.
public struct PromptRecord: Sendable, Equatable, Identifiable {
    public let id: String
    public var text: String
    public var date: Date
    /// Prompt yazılırken Claude'un çalışma dizini.
    public var cwd: String
    /// Görünen proje adı (`PromptProjectResolver`); filtre bununla çalışır.
    public var project: String
    /// Ham model kimliği (`claude-opus-5-5`); `nil` = bilinmiyor (yalnız
    /// `history.jsonl`'de kalmış ya da cevabı henüz yazılmamış prompt).
    public var model: String?
    public var sessionID: String?
    /// `nil` = hiç etiketlenmedi; boş = etiketlendi ama hiçbir etiket uymadı.
    public var tags: [String]?

    public init(
        id: String,
        text: String,
        date: Date,
        cwd: String,
        project: String,
        model: String? = nil,
        sessionID: String? = nil,
        tags: [String]? = nil
    ) {
        self.id = id
        self.text = text
        self.date = date
        self.cwd = cwd
        self.project = project
        self.model = model
        self.sessionID = sessionID
        self.tags = tags
    }

    /// Saklanan metnin üst sınırı — dev yapıştırmalar (log, dosya) kütüphaneyi
    /// şişirmesin; sınıflandırma ve arama için baş kısım yeterli.
    public static let maxTextLength = 20_000

    static let historyIDPrefix = "h:"

    /// `history.jsonl` kaydının kimliği.
    public static func historyID(sessionID: String?, timestampMilliseconds: Int64) -> String {
        "\(historyIDPrefix)\(sessionID ?? ""):\(timestampMilliseconds)"
    }

    /// Transcript'i olmayan, yalnız `history.jsonl`'den bilinen kayıt mı?
    public var isFromHistory: Bool { id.hasPrefix(Self.historyIDPrefix) }

    /// Filtre ve rozet için kısa model adı.
    public var modelLabel: String { PromptModelLabel.label(for: model) }
}

/// Ham model kimliğinin gösterilen hâli: `claude-` öneki ve tarih soneki atılır
/// (`claude-haiku-4-5-20251001` → `haiku-4-5`), böylece aynı modelin tarihli
/// sürümleri tek filtre seçeneğinde toplanır.
public enum PromptModelLabel {
    public static let unknown = "unknown"

    public static func label(for model: String?) -> String {
        guard var name = model?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return unknown }
        if name.hasPrefix("claude-") { name.removeFirst("claude-".count) }
        if let dash = name.lastIndex(of: "-") {
            let suffix = name[name.index(after: dash)...]
            if suffix.count == 8, suffix.allSatisfy(\.isNumber) { name = String(name[..<dash]) }
        }
        return name.isEmpty ? unknown : name
    }
}

/// Kullanıcının etiket kümesindeki tek etiket (karar 152). `detail` haiku'ya
/// etiketin ne zaman uyduğunu söyler — oyuna/projeye özel etiketlerin yolu budur.
public struct PromptTag: Sendable, Equatable, Identifiable {
    /// Düzenleyicide yeniden adlandırmayı izleyen kararlı kimlik; kayıtlar adı taşır.
    public let id: String
    public var name: String
    public var detail: String

    public init(id: String = UUID().uuidString, name: String, detail: String = "") {
        self.id = id
        self.name = name
        self.detail = detail
    }
}

/// Etiket kümesi kuralları: en fazla 15 etiket, adlar tekil ve kısa.
public enum PromptTagRules {
    public static let minimumSuggested = 5
    public static let maximumCount = 15
    public static let maximumNameLength = 32
    /// Bir prompt'a atanabilecek en fazla etiket.
    public static let maximumPerPrompt = 3

    public static func normalizedName(_ raw: String) -> String {
        String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNameLength))
    }

    /// Boş adlar atılır, büyük/küçük harf duyarsız tekrarların ilki kalır,
    /// küme 15'te kesilir.
    public static func sanitized(_ tags: [PromptTag]) -> [PromptTag] {
        var seen = Set<String>()
        var result: [PromptTag] = []
        for tag in tags {
            let name = normalizedName(tag.name)
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
            result.append(PromptTag(
                id: tag.id, name: name, detail: tag.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
            if result.count == maximumCount { break }
        }
        return result
    }
}

/// Kütüphanenin kalıcı ayarları (`~/.lumi/prompts/settings.json`).
public struct PromptLibrarySettings: Sendable, Equatable {
    /// Açıkken Lumi terminallerindeki Claude'a yazılan her prompt yakalanır.
    public var captureEnabled: Bool
    public var tags: [PromptTag]
    /// Ekranın son seçilen sekmesi (karar 153).
    public var selectedTab: PromptLibraryTab

    public init(captureEnabled: Bool = false, tags: [PromptTag] = [], selectedTab: PromptLibraryTab = .prompts) {
        self.captureEnabled = captureEnabled
        self.tags = tags
        self.selectedTab = selectedTab
    }
}
