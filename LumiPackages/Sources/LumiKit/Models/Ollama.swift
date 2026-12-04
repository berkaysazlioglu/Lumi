import Foundation

/// Yerel Ollama sunucusunun durumu (karar 178). Lumi sunucuyu yalnız
/// kullanıcı isteyince başlatır; durum yalnız Models bölümü görünürken sorulur.
public enum OllamaStatus: Sendable, Equatable {
    /// Henüz sorulmadı.
    case unknown
    case running(version: String)
    /// Sunucu cevap vermiyor; `installation` = bu Mac'te bulunan Ollama
    /// (uygulama ya da CLI, karar 184), `nil` = kurulu değil.
    case stopped(installation: OllamaInstallation?)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    /// Durmuş sunucunun kurulumu; çalışırken ya da bilinmezken `nil`.
    public var installation: OllamaInstallation? {
        if case .stopped(let installation) = self { return installation }
        return nil
    }

    /// Sunucu cevap vermiyor ve bu Mac'te Ollama bulunamadı.
    public var isMissing: Bool { self == .stopped(installation: nil) }

    /// Ollama'nın elle kurulum sayfası (Lumi'nin kendi kurulumu karar 184).
    public static let downloadPageURL = URL(string: "https://ollama.com/download")!
}

/// Diskteki (indirilmiş) model — `GET /api/tags`.
public struct OllamaInstalledModel: Sendable, Equatable, Identifiable {
    public let name: String
    public let sizeBytes: Int64

    public init(name: String, sizeBytes: Int64) {
        self.name = name
        self.sizeBytes = sizeBytes
    }

    public var id: String { name }
}

/// RAM'e yüklü model — `GET /api/ps`.
public struct OllamaLoadedModel: Sendable, Equatable, Identifiable {
    public let name: String
    public let sizeBytes: Int64

    public init(name: String, sizeBytes: Int64) {
        self.name = name
        self.sizeBytes = sizeBytes
    }

    public var id: String { name }
}

/// `POST /api/pull` akışının birleşik ilerlemesi (katmanlar toplanır).
public struct OllamaPullProgress: Sendable, Equatable {
    public var status: String
    public var completedBytes: Int64
    public var totalBytes: Int64

    public init(status: String, completedBytes: Int64 = 0, totalBytes: Int64 = 0) {
        self.status = status
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }

    /// 0…1; toplam bilinmiyorsa `nil` (manifest aşaması).
    public var fraction: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1, Double(completedBytes) / Double(totalBytes))
    }
}

/// İndirme ekranının seçilmiş listesi (karar 178). Ollama'nın resmi bir arama
/// API'si yok; site kazımak kırılgan olduğu için şimdilik yalnız Claude Code'la
/// iş görecek boyuttaki Qwen modelleri. Boyutlar ollama.com'daki indirme
/// boyutlarıdır (2026-12-03); serbest ad alanı listede olmayanı da indirir.
public struct OllamaCatalogEntry: Sendable, Equatable, Identifiable {
    public let tag: String
    public let title: String
    public let summary: String
    public let downloadBytes: Int64

    public var id: String { tag }

    public static let qwen: [OllamaCatalogEntry] = [
        .init(tag: "qwen3.8:27b", title: "Qwen 3.8 27B",
              summary: "Newest Qwen — coding and long agentic tasks", downloadBytes: gigabytes(18)),
        .init(tag: "qwen3.6:35b", title: "Qwen 3.6 35B",
              summary: "Mixture-of-experts, fast for its size", downloadBytes: gigabytes(23)),
        .init(tag: "qwen3.6:35b-a3b-coding", title: "Qwen 3.6 35B Coding",
              summary: "3.6 35B tuned for coding", downloadBytes: gigabytes(23)),
        .init(tag: "qwen3.6:27b-coding", title: "Qwen 3.6 27B Coding",
              summary: "Dense 27B tuned for coding", downloadBytes: gigabytes(18)),
        .init(tag: "qwen3-coder:30b", title: "Qwen3 Coder 30B",
              summary: "Qwen's agentic coding model", downloadBytes: gigabytes(19)),
        .init(tag: "qwen3-coder-next", title: "Qwen3 Coder Next",
              summary: "Larger coding model — needs a 64 GB+ Mac", downloadBytes: gigabytes(52)),
    ]

    private static func gigabytes(_ value: Int64) -> Int64 { value * 1_000_000_000 }
}

/// Ollama'nın HTTP yanıtlarının saf ayrıştırıcısı (I/O servistedir).
public enum OllamaResponseParser {
    public static let defaultBaseURL = URL(string: "http://localhost:11434")!

    public static func version(_ data: Data) -> String? {
        object(data)?["version"] as? String
    }

    public static func installedModels(_ data: Data) -> [OllamaInstalledModel]? {
        models(data)?.map { OllamaInstalledModel(name: $0.name, sizeBytes: $0.size) }
            .sorted { $0.name < $1.name }
    }

    public static func loadedModels(_ data: Data) -> [OllamaLoadedModel]? {
        models(data)?.map { OllamaLoadedModel(name: $0.name, sizeBytes: $0.size) }
            .sorted { $0.name < $1.name }
    }

    /// Pull akışının bir satırı. Katman (digest) başına son değer tutulur,
    /// ilerleme hepsinin toplamıdır. Sunucu hatası `.failure` döner.
    public struct PullAccumulator: Sendable {
        private var layers: [String: (completed: Int64, total: Int64)] = [:]
        public private(set) var progress = OllamaPullProgress(status: "Starting…")
        public private(set) var isSuccess = false

        public init() {}

        public enum LineResult: Equatable, Sendable {
            case progress(OllamaPullProgress)
            case failure(String)
            case ignored
        }

        public mutating func consume(_ line: String) -> LineResult {
            guard let object = OllamaResponseParser.object(Data(line.utf8)) else { return .ignored }
            if let error = object["error"] as? String { return .failure(error) }
            let status = object["status"] as? String ?? progress.status
            if let digest = object["digest"] as? String, let total = OllamaResponseParser.int64(object["total"]) {
                layers[digest] = (OllamaResponseParser.int64(object["completed"]) ?? 0, total)
            }
            if status == "success" { isSuccess = true }
            progress = OllamaPullProgress(
                status: status,
                completedBytes: layers.values.reduce(0) { $0 + $1.completed },
                totalBytes: layers.values.reduce(0) { $0 + $1.total }
            )
            return .progress(progress)
        }
    }

    // MARK: - Yardımcılar

    private static func models(_ data: Data) -> [(name: String, size: Int64)]? {
        guard let list = object(data)?["models"] as? [[String: Any]] else { return nil }
        return list.compactMap { entry in
            guard let name = (entry["name"] as? String) ?? (entry["model"] as? String) else { return nil }
            return (name, int64(entry["size"]) ?? 0)
        }
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func int64(_ value: Any?) -> Int64? {
        (value as? NSNumber)?.int64Value
    }
}

public extension CustomModelDefinition {
    /// Yerel Ollama'yı işaret eden kayıt: launch'tan önce sunucu gerekirse
    /// başlatılır (karar 178).
    var isLocalOllama: Bool {
        guard let url = URL(string: baseURL), let host = url.host?.lowercased() else { return false }
        let isLocal = host == "localhost" || host == "127.0.0.1" || host == "::1"
        return isLocal && (url.port ?? 80) == OllamaResponseParser.defaultBaseURL.port
    }

    /// İndirilmiş bir Ollama modeli için hazır kayıt.
    static func ollama(name: String, model: String) -> CustomModelDefinition {
        CustomModelDefinition(name: name, baseURL: OllamaResponseParser.defaultBaseURL.absoluteString, model: model)
    }
}
