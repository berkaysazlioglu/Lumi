import Foundation

/// Bir tur (karar 214): kullanıcının mesajı + ajanın durulana dek yaptığı her
/// şey. Biten tur cevabına katlanır; "Worked for 2m 14s" çubuğu açar.
public struct TerminalChatTurn: Sendable, Equatable, Identifiable {
    public enum Outcome: Codable, Sendable, Equatable {
        case running
        case completed
        /// Kullanıcı durdurdu (Esc) ya da konuşma yarıda kaldı.
        case interrupted
        case failed
    }

    /// Turu başlatan mesajın satır kimliği (mesajsız turda ilk satırınki).
    public let id: String
    public var startedAt: Date?
    public var endedAt: Date?
    /// Ajanın bildirdiği süre; yoksa `endedAt - startedAt`.
    public var durationMs: Int?
    public var outcome: Outcome
    /// Çubuğun gizlediği satır sayısı; 0 = çubuk açılmaz.
    public var hiddenCount: Int
    public var isExpanded: Bool
    /// Turun satırları her değiştiğinde artar — projeksiyon biten turu ancak
    /// değiştiyse yeniden hesaplar. Çizilen çubukta hep 0'dır.
    public var revision: Int

    public init(
        id: String,
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        durationMs: Int? = nil,
        outcome: Outcome = .running,
        hiddenCount: Int = 0,
        isExpanded: Bool = false,
        revision: Int = 0
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationMs = durationMs
        self.outcome = outcome
        self.hiddenCount = hiddenCount
        self.isExpanded = isExpanded
        self.revision = revision
    }

    /// Biten turun süresi; bilinmiyorsa `nil` (süre tahmin edilmez).
    public var elapsedMs: Int? {
        if let durationMs { return durationMs }
        guard let startedAt, let endedAt, endedAt >= startedAt else { return nil }
        return Int(endedAt.timeIntervalSince(startedAt) * 1_000)
    }
}

/// Transkriptin tur sınırı haberi. Codex `task_started` / `task_complete` /
/// `turn_aborted`, Claude `system/turn_duration` ve kesme notu.
public enum TerminalChatTurnEvent: Codable, Sendable, Equatable {
    case started
    case ended(outcome: TerminalChatTurn.Outcome, durationMs: Int?)
}

/// Kutulu bildirim satırı: hata, uyarı, bilgi.
public struct TerminalChatAlert: Codable, Sendable, Equatable {
    public enum Tone: Codable, Sendable, Equatable {
        case error
        case warning
        case info
    }

    public let tone: Tone
    public let text: String
    /// "Details" altında açılan ham metin.
    public let details: String?
    /// Kullanım limiti: sıfırlanma anı bilinirse.
    public let usageLimit: TerminalChatUsageLimit?

    public init(tone: Tone, text: String, details: String? = nil, usageLimit: TerminalChatUsageLimit? = nil) {
        self.tone = tone
        self.text = text
        self.details = details
        self.usageLimit = usageLimit
    }
}

public struct TerminalChatUsageLimit: Codable, Sendable, Equatable {
    /// Limitin adı (`session`, `weekly`…); bilinmiyorsa `nil`.
    public let name: String?
    public let resetsAt: Date?

    public init(name: String? = nil, resetsAt: Date? = nil) {
        self.name = name
        self.resetsAt = resetsAt
    }
}

/// Tam genişlik ayraç.
public enum TerminalChatDivider: Sendable, Equatable {
    /// `/clear` sonrası aynı görünümde kalan sohbet.
    case contextCleared
    case modelSwitch(from: String, to: String)
}

/// Biten bir turun değiştirdiği dosyalar (aynı dosyanın düzenlemeleri birleşir).
public struct TerminalChatChangedFiles: Sendable, Equatable {
    public struct File: Sendable, Equatable, Identifiable {
        public let path: String
        public let kind: TerminalChatFileChange.Kind
        /// Uygulandıkları sırayla.
        public let diffs: [TerminalChatDiff]
        public let additions: Int
        public let deletions: Int

        public init(
            path: String, kind: TerminalChatFileChange.Kind, diffs: [TerminalChatDiff], additions: Int, deletions: Int
        ) {
            self.path = path
            self.kind = kind
            self.diffs = diffs
            self.additions = additions
            self.deletions = deletions
        }

        public var id: String { path }
    }

    public let files: [File]
    public let additions: Int
    public let deletions: Int

    public init(files: [File]) {
        self.files = files
        additions = files.reduce(0) { $0 + $1.additions }
        deletions = files.reduce(0) { $0 + $1.deletions }
    }
}
