import Foundation

/// Terminal kartının chat görünümünün transkript kaydı (karar 192).
///
/// Telefon chat'inin `ChatMessage`'ından bilinçli olarak ayrı bir tiptir:
/// görsel konumlarını, araç çağrısı kimliklerini ve kuyruktaki prompt'ları
/// taşır. Telefona giden payload bu tipten hiç beslenmez — base64 tele giremez.
public struct TerminalTranscriptRecord: Codable, Sendable, Equatable {
    public enum Role: Codable, Sendable, Equatable {
        case user
        case assistant
        /// Harness kaydı (sıkıştırma sınırı, skill listesi) — kimsenin mesajı değil.
        case system
    }

    public enum Part: Codable, Sendable, Equatable {
        case text(String)
        /// Kullanıcının prompt'a yapıştırdığı görsel.
        case image(TerminalChatImage)
        case toolUse(TerminalChatToolCall)
        /// Alt ajan çağrısı (`Agent` / `Task`) — kendi kartında görünür.
        case agentUse(TerminalChatAgentRun)
        case toolResult(TerminalChatToolResult)
        /// Arka plan görevinin haberi (bildirim, durdurma, teslim edilen rapor).
        case taskUpdate(TerminalChatTaskUpdate)
        /// Kullanıcının çalıştırdığı slash komutu (`/model`, `/compact`…).
        case command(name: String, args: String)
        /// Kullanıcının bash modunda (`!`) çalıştırdığı shell komutu.
        case shellCommand(String)
        /// Yerel komutun çıktısı (`Set model to …`); ANSI'siz.
        case commandOutput(text: String, isError: Bool)
        /// Komutun modele giden markdown dökümü (`/context`).
        case commandReport(TerminalChatReport)
        /// Sıkıştırma sınırı (`compact_boundary`).
        case compaction(TerminalChatCompaction)
        /// Sıkıştırmanın özeti (Claude'un devraldığı metin).
        case compactSummary(String)
        /// Oturumun skill / özel komut listesi; `isInitial` değilse ektir.
        case skills([TerminalChatSkill], isInitial: Bool)
        /// Claude çalışırken gönderilen mesajların kuyruğu (karar 211).
        case queue(TerminalChatQueueOperation)
        case permissionMode(ClaudePermissionMode)
        /// Ajanın düşüncesi (karar 214).
        case reasoning(TerminalChatReasoning)
        /// Görev listesinin yeni hâli; `callID` güncellemeyi yapan çağrıdır.
        case taskList(TerminalChatTaskList, callID: String)
        case turn(TerminalChatTurnEvent)
        case alert(TerminalChatAlert)
        /// Son `turns` tur geri sarıldı (Codex `thread_rolled_back`).
        case rollback(turns: Int)
        /// Oturumun context penceresi (token) — Codex transkriptte bildirir.
        case contextWindow(Int)
        /// Çağrı transkriptten geri çekildi (Codex'in canlı satırı, sonucu gelince).
        case toolDropped(id: String)
        /// Çağrı fiilen koşmaya başladı (izin beklemesi süreye girmesin).
        case toolStarted(id: String)
        /// İşin yanında kullanıcıya söylenen söz: düzyazı çizilir, cevap sayılmaz.
        case narration(String)
        /// Görev listesinde tek değişiklik (Claude `TaskCreate` / `TaskUpdate`).
        case taskEdit(TerminalChatTaskEdit, call: TerminalChatToolCall)
    }

    /// Transkript kaydının `uuid`'si (yoksa `idx-N`).
    public let id: String
    public let role: Role
    public let timestamp: Date?
    public let parts: [Part]
    /// Asistan kaydını üreten modelin kimliği (`claude-fable-5-2`).
    public let model: String?
    /// Asistan kaydının üretildiği effort seviyesi (`effort` alanı).
    public let effort: ClaudeEffortLevel?
    /// Asistan kaydında: o cevapla birlikte context'in dolu kısmı (token).
    public let contextTokens: Int?
    /// Kullanıcı mesajında: devam ettiği kaydın `uuid`'si. Aynı kayıttan devam
    /// eden ikinci bir mesaj, konuşmanın oraya geri sarıldığını söyler (karar 211).
    public let parentID: String?
    /// Ajanın kendi effort adı (Codex `minimal`…`ultra`); `effort` yalnız Claude'undur.
    public let effortID: String?
    /// Kaydın bildirdiği Codex izin düzeyi; satır üretmez.
    public let codexPermission: CodexPermissionMode?
    /// Kullanıcı mesajında: tur sürerken teslim edildi, yeni tur açmaz.
    public let isSteer: Bool

    public init(
        id: String, role: Role, timestamp: Date?, parts: [Part],
        model: String? = nil, effort: ClaudeEffortLevel? = nil,
        contextTokens: Int? = nil, parentID: String? = nil,
        effortID: String? = nil, isSteer: Bool = false,
        codexPermission: CodexPermissionMode? = nil
    ) {
        self.id = id
        self.role = role
        self.timestamp = timestamp
        self.parts = parts
        self.model = model
        self.effort = effort
        self.contextTokens = contextTokens
        self.parentID = parentID
        self.effortID = effortID
        self.codexPermission = codexPermission
        self.isSteer = isSteer
    }
}

/// `queue-operation` kaydı: Claude çalışırken yazılan mesajların kuyruğu.
public enum TerminalChatQueueOperation: Codable, Sendable, Equatable {
    case enqueue(String)
    /// Baştaki mesaj teslim edildi.
    case dequeue
    /// Mesaj turun içinde teslim edildi ya da düşürüldü.
    case remove(String)
    /// Kullanıcı (↑) kuyruğu düzenlemek için geri aldı; mesaj başına bir kayıt.
    case pop(String)
}

/// Bir chat görseli. Pikselleri TAŞIMAZ: önce `candidatePaths`'teki özgün
/// dosyaya bakılır, yoksa `location`'daki transkript satırı yeniden okunup
/// base64'ü önbelleğe yazılır (`TerminalChatImageServicing`).
public struct TerminalChatImage: Codable, Sendable, Hashable, Identifiable {
    /// Kayıt kimliği + blok yolu — oturum içinde benzersiz, önbellek adıdır.
    public let id: String
    /// Claude'un `[Image #N]` numarası (yalnız kullanıcı ekinde).
    public let pasteNumber: Int?
    public let mediaType: String?
    /// Varsa tercih edilen özgün dosyalar, deneme sırasıyla.
    public let candidatePaths: [String]
    /// Transkriptteki base64'ün yeri; gönderimi bekleyen ekte `nil`.
    public let location: TranscriptImageLocation?

    public init(
        id: String,
        pasteNumber: Int? = nil,
        mediaType: String? = nil,
        candidatePaths: [String] = [],
        location: TranscriptImageLocation? = nil
    ) {
        self.id = id
        self.pasteNumber = pasteNumber
        self.mediaType = mediaType
        self.candidatePaths = candidatePaths
        self.location = location
    }

    public func with(candidatePaths: [String]) -> TerminalChatImage {
        TerminalChatImage(
            id: id, pasteNumber: pasteNumber, mediaType: mediaType,
            candidatePaths: candidatePaths, location: location
        )
    }
}

/// Transkriptte bir satırın yeri — görselin base64'ü tembel çözülürken yalnız
/// bu satır yeniden okunur.
public struct TranscriptLineLocation: Codable, Sendable, Hashable {
    public let transcriptPath: String
    public let sessionID: String
    public let offset: UInt64
    public let length: Int

    public init(transcriptPath: String, sessionID: String, offset: UInt64, length: Int) {
        self.transcriptPath = transcriptPath
        self.sessionID = sessionID
        self.offset = offset
        self.length = length
    }
}

/// JSON kaydında bir değere giden yol (`message.content[1]` gibi).
public enum TranscriptJSONPathStep: Codable, Sendable, Hashable {
    case key(String)
    case index(Int)
    /// Dizideki N'inci görsel bloğu — yeri satır ayrıştırılmadan bilinmeyen
    /// ham kopyada (Codex).
    case image(Int)
}

public struct TranscriptImageLocation: Codable, Sendable, Hashable {
    public let line: TranscriptLineLocation
    /// Kayıt kökünden `{type:"image", source:{…}}` bloğuna giden yol.
    public let path: [TranscriptJSONPathStep]

    public init(line: TranscriptLineLocation, path: [TranscriptJSONPathStep]) {
        self.line = line
        self.path = path
    }
}

/// Tek araç çağrısı: chat'te soluk araç satırında görünen ad + kısa argüman;
/// satır açılınca tam girdi (`detail`) ve çıktı (`output`) görünür (karar 196).
public struct TerminalChatToolCall: Codable, Sendable, Equatable, Identifiable {
    /// `tool_use.id` — sonucu çağrıya bağlar.
    public let id: String
    /// Gösterilen ad (MCP öneki kırpılmış).
    public let name: String
    /// Dosya adı, komut, desen… kısaltılmış.
    public let label: String
    /// Dosya araçlarında tam yol — `Read`'in okuduğu görselin özgün dosyası.
    public let filePath: String?
    /// Tam girdi (Bash'te komutun tamamı) — kırpılmış.
    public let detail: String
    public var isError: Bool
    public var images: [TerminalChatImage]
    /// Sonucun metni (kırpılmış); `nil` = sonuç henüz gelmedi.
    public var output: String?
    /// Arka planda başlatılan shell.
    public var shell: TerminalChatShellRun?
    /// Dosya düzenlemesinin farkı (karar 211); sonuçla birlikte gelir.
    public var diff: TerminalChatDiff?
    /// Karar 214: satırın ikonu ve cümlesi buna göre kurulur.
    public var category: TerminalChatToolCategory
    /// MCP sunucusu (`mcp__linear__list_issues` → `linear`).
    public var server: String?
    /// Ajanın komuta verdiği açıklama ("Run the parser tests").
    public var summary: String?
    /// Sonuç geldi (çıktı boş olsa da); `false` iken tur sürüyorsa koşuyordur.
    public var isFinished: Bool
    /// Tur durdurulduğu için yarıda kaldı — hata sayılmaz.
    public var isInterrupted: Bool
    public var exitCode: Int?
    public var durationMs: Int?
    /// Değişen dosyalar; tek dosyalık düzenlemede `diff` ile aynı fark.
    public var changes: [TerminalChatFileChange]
    public var webHits: [TerminalChatWebHit]

    public init(
        id: String,
        name: String,
        label: String,
        filePath: String? = nil,
        detail: String = "",
        isError: Bool = false,
        images: [TerminalChatImage] = [],
        output: String? = nil,
        shell: TerminalChatShellRun? = nil,
        diff: TerminalChatDiff? = nil,
        category: TerminalChatToolCategory = .other,
        server: String? = nil,
        summary: String? = nil,
        isFinished: Bool = false,
        isInterrupted: Bool = false,
        exitCode: Int? = nil,
        durationMs: Int? = nil,
        changes: [TerminalChatFileChange] = [],
        webHits: [TerminalChatWebHit] = []
    ) {
        self.id = id
        self.name = name
        self.label = label
        self.filePath = filePath
        self.detail = detail
        self.isError = isError
        self.images = images
        self.output = output
        self.shell = shell
        self.diff = diff
        self.category = category
        self.server = server
        self.summary = summary
        self.isFinished = isFinished
        self.isInterrupted = isInterrupted
        self.exitCode = exitCode
        self.durationMs = durationMs
        self.changes = changes
        self.webHits = webHits
    }

    /// Satır açılınca gösterilecek bir şey var mı.
    public var hasDetail: Bool {
        !detail.isEmpty || !(output ?? "").isEmpty || !changes.isEmpty || !webHits.isEmpty
    }
}

/// Terminal chat kaynağının olayları: ilk anlık görüntü, sonra eklenenler.
public enum TerminalChatTranscriptEvent: Sendable, Equatable {
    case snapshot([TerminalTranscriptRecord])
    case append([TerminalTranscriptRecord])
}

/// Transkript dosyasında kalınan yer (karar 207): takip kesilip yeniden
/// başladığında dosya baştan okunmaz.
public struct TerminalChatTranscriptCursor: Sendable, Equatable {
    /// Okunmuş son tam satırın ardındaki bayt.
    public var offset: UInt64
    /// O ana kadar görülen boş olmayan satır sayısı (yedek kimlik sırası).
    public var lineIndex: Int
    /// Codex: okunan dosya ve çözücünün satırlar arası durumu (karar 214).
    public var codex: CodexRolloutCursor?

    public init(offset: UInt64, lineIndex: Int, codex: CodexRolloutCursor? = nil) {
        self.offset = offset
        self.lineIndex = lineIndex
        self.codex = codex
    }
}

/// Bir transkript olayı ve ondan sonra kalınan yer. `cursor == nil`: kaynak
/// kaldığı yerden sürdürmeyi desteklemiyor.
public struct TerminalChatTranscriptUpdate: Sendable, Equatable {
    public let event: TerminalChatTranscriptEvent
    public let cursor: TerminalChatTranscriptCursor?

    public init(event: TerminalChatTranscriptEvent, cursor: TerminalChatTranscriptCursor?) {
        self.event = event
        self.cursor = cursor
    }
}
