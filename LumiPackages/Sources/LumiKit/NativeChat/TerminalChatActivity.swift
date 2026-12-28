import Foundation

/// Claude'un başlattığı alt ajan (`Agent` / `Task` aracı) — chat'te kendi
/// kartında görünür (karar 196).
public struct TerminalChatAgentRun: Codable, Sendable, Equatable {
    public enum Status: Codable, Sendable, Equatable {
        /// Çağrıldı, sonucu henüz yok (ön planda koşuyor).
        case running
        /// Arka planda başlatıldı; bitişi görev bildirimiyle gelir.
        case background
        case completed
        case failed
        /// Durduruldu ya da onu koşturan Claude süreci artık yok.
        case stopped
    }

    public let toolUseID: String
    /// Claude Code'un görev kimliği — bildirimler ve rapor bununla eşleşir.
    public var agentID: String?
    public let description: String
    /// `general-purpose`, `Explore`… boşsa gösterilmez.
    public let agentType: String
    /// Çağrıda istenen model (`opus`…).
    public let model: String?
    public let prompt: String
    public var status: Status
    /// Ajanın son raporu (markdown).
    public var report: String?
    public var toolUses: Int?
    public var tokens: Int?
    public var durationMs: Int?

    public init(
        toolUseID: String,
        agentID: String? = nil,
        description: String,
        agentType: String = "",
        model: String? = nil,
        prompt: String = "",
        status: Status = .running,
        report: String? = nil,
        toolUses: Int? = nil,
        tokens: Int? = nil,
        durationMs: Int? = nil
    ) {
        self.toolUseID = toolUseID
        self.agentID = agentID
        self.description = description
        self.agentType = agentType
        self.model = model
        self.prompt = prompt
        self.status = status
        self.report = report
        self.toolUses = toolUses
        self.tokens = tokens
        self.durationMs = durationMs
    }

    public var isRunning: Bool { status == .running || status == .background }
}

/// Arka planda koşan shell komutu (`Bash` + `run_in_background`).
public struct TerminalChatShellRun: Codable, Sendable, Equatable {
    public enum Status: Codable, Sendable, Equatable {
        case running
        case completed
        case failed
        case stopped
    }

    public let taskID: String
    public var status: Status
    /// Bildirimin özeti (`… completed (exit code 0)`).
    public var summary: String?

    public init(taskID: String, status: Status = .running, summary: String? = nil) {
        self.taskID = taskID
        self.status = status
        self.summary = summary
    }
}

/// `/compact` (ya da otomatik sıkıştırma) sınırı: ne kadar bağlam bırakıldığı
/// ve Claude'un devraldığı özet.
public struct TerminalChatCompaction: Codable, Sendable, Equatable {
    public enum Trigger: Codable, Sendable, Equatable {
        case manual
        case automatic
    }

    /// `nil` = sınır kaydı henüz gelmedi (yalnız özet görüldü).
    public var trigger: Trigger?
    public var preTokens: Int?
    public var postTokens: Int?
    public var summary: String?

    public init(trigger: Trigger? = nil, preTokens: Int? = nil, postTokens: Int? = nil, summary: String? = nil) {
        self.trigger = trigger
        self.preTokens = preTokens
        self.postTokens = postTokens
        self.summary = summary
    }
}

/// Arka plan görevinin (ajan / shell) sonradan gelen haberi: görev bildirimi,
/// `TaskStop` sonucu ya da alt ajanın teslim ettiği rapor.
public struct TerminalChatTaskUpdate: Codable, Sendable, Equatable {
    public enum Outcome: Codable, Sendable, Equatable {
        case completed
        case failed
        case stopped
    }

    public let taskID: String
    public let toolUseID: String?
    /// `nil` = durum değişmedi (yalnız rapor geldi).
    public let outcome: Outcome?
    public let summary: String?
    public let report: String?
    public let toolUses: Int?
    public let tokens: Int?
    public let durationMs: Int?

    public init(
        taskID: String,
        toolUseID: String? = nil,
        outcome: Outcome? = nil,
        summary: String? = nil,
        report: String? = nil,
        toolUses: Int? = nil,
        tokens: Int? = nil,
        durationMs: Int? = nil
    ) {
        self.taskID = taskID
        self.toolUseID = toolUseID
        self.outcome = outcome
        self.summary = summary
        self.report = report
        self.toolUses = toolUses
        self.tokens = tokens
        self.durationMs = durationMs
    }
}

/// Araç sonucu: metni kırpılmış taşınır (yalnız araç satırı açılınca görünür),
/// görseller yerleriyle. Arka plan başlatmaları ve ajan sonuçları yapısal
/// alanlardan (`toolUseResult`) okunur.
public struct TerminalChatToolResult: Codable, Sendable, Equatable {
    public struct AgentOutcome: Codable, Sendable, Equatable {
        public let agentID: String?
        /// Arka planda başlatıldı — sonuç değil, yalnız başlatma onayı.
        public let isLaunch: Bool
        public let report: String?
        public let toolUses: Int?
        public let tokens: Int?
        public let durationMs: Int?

        public init(
            agentID: String?,
            isLaunch: Bool,
            report: String? = nil,
            toolUses: Int? = nil,
            tokens: Int? = nil,
            durationMs: Int? = nil
        ) {
            self.agentID = agentID
            self.isLaunch = isLaunch
            self.report = report
            self.toolUses = toolUses
            self.tokens = tokens
            self.durationMs = durationMs
        }
    }

    public let toolUseID: String
    public let isError: Bool
    public let images: [TerminalChatImage]
    public let output: String
    /// `Bash` arka planda başlatıldıysa görev kimliği.
    public let backgroundTaskID: String?
    public let agent: AgentOutcome?
    /// Dosya düzenlemesinin farkı (karar 211).
    public let diff: TerminalChatDiff?
    public let changes: [TerminalChatFileChange]
    public let webHits: [TerminalChatWebHit]
    public let isInterrupted: Bool
    public let exitCode: Int?
    public let durationMs: Int?
    /// `TaskCreate`'in yeni göreve verdiği kimlik.
    public let createdTaskID: String?

    public init(
        toolUseID: String,
        isError: Bool = false,
        images: [TerminalChatImage] = [],
        output: String = "",
        backgroundTaskID: String? = nil,
        agent: AgentOutcome? = nil,
        diff: TerminalChatDiff? = nil,
        changes: [TerminalChatFileChange] = [],
        webHits: [TerminalChatWebHit] = [],
        isInterrupted: Bool = false,
        exitCode: Int? = nil,
        durationMs: Int? = nil,
        createdTaskID: String? = nil
    ) {
        self.toolUseID = toolUseID
        self.isError = isError
        self.images = images
        self.output = output
        self.backgroundTaskID = backgroundTaskID
        self.agent = agent
        self.diff = diff
        self.changes = changes
        self.webHits = webHits
        self.isInterrupted = isInterrupted
        self.exitCode = exitCode
        self.durationMs = durationMs
        self.createdTaskID = createdTaskID
    }
}

/// Composer'ın üstündeki şeritte görünen, hâlâ koşan arka plan görevi.
public struct TerminalChatBackgroundTask: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case agent
        case shell
    }

    /// `tool_use.id`.
    public let id: String
    public let kind: Kind
    public let title: String
    /// Tıklanınca kaydırılacak satır.
    public let entryID: String

    public init(id: String, kind: Kind, title: String, entryID: String) {
        self.id = id
        self.kind = kind
        self.title = title
        self.entryID = entryID
    }
}

/// Oturumun bildirdiği skill / özel komut (`skill_listing` kaydı).
public struct TerminalChatSkill: Codable, Sendable, Equatable {
    /// Skill'in geldiği yer (menüdeki etiket).
    public enum Scope: Codable, Sendable, Equatable {
        case project
        case personal
        case builtIn
        case plugin
    }

    public let name: String
    public let summary: String
    /// `nil` = bilinmiyor (Claude listesi yerini söylemez).
    public let scope: Scope?

    public init(name: String, summary: String, scope: Scope? = nil) {
        self.name = name
        self.summary = summary
        self.scope = scope
    }
}

/// Transkriptten türeyen chat görünümü: satırlar + composer'ın ihtiyaçları.
public struct TerminalChatSnapshot: Sendable, Equatable {
    public var entries: [TerminalChatEntry]
    /// Hâlâ koşan arka plan görevleri (başlatılma sırasıyla).
    public var backgroundTasks: [TerminalChatBackgroundTask]
    /// Oturumun şu anki modeli (`Fable 5.2`); bilinmiyorsa `nil`.
    public var modelName: String?
    /// Oturumun şu anki effort seviyesi; bilinmiyorsa `nil`.
    public var effort: ClaudeEffortLevel?
    /// Codex'in ham effort adı (`minimal`…`ultra`).
    public var effortID: String?
    public var codexPermission: CodexPermissionMode?
    public var skills: [TerminalChatSkill]
    /// Son cevabı üreten modelin kimliği (`claude-fable-5-2`).
    public var modelID: String?
    /// Context'in dolu kısmı (token); hiç cevap yoksa `nil`.
    public var contextTokens: Int?
    public var permissionMode: ClaudePermissionMode?
    /// Kuyrukta bekleyen kullanıcı mesajları, gönderiliş sırasıyla.
    public var queue: [String]
    /// Kuyruktan geri alınmış (↑) bütün mesajlar; yalnız uzar.
    public var popped: [String]
    /// Turlar, eskiden yeniye (karar 214). `entries` HAM satırlardır; katlama
    /// `TerminalChatTurnProjection`'dadır.
    public var turns: [TerminalChatTurn]
    /// Yürüyen / son görev listesi — composer'ın üstündeki şerit.
    public var taskList: TerminalChatTaskList?
    /// Ajan şu an düşünüyor (açık düşünce bloğu) ve metni.
    public var liveReasoning: TerminalChatReasoning?
    /// Hâlâ geçerli kullanım limiti (sonraki tur başlayınca düşer).
    public var usageLimit: TerminalChatUsageLimit?
    /// Transkriptin bildirdiği context penceresi (Codex).
    public var contextWindow: Int?

    public init(
        entries: [TerminalChatEntry] = [],
        backgroundTasks: [TerminalChatBackgroundTask] = [],
        modelName: String? = nil,
        effort: ClaudeEffortLevel? = nil,
        skills: [TerminalChatSkill] = [],
        modelID: String? = nil,
        contextTokens: Int? = nil,
        permissionMode: ClaudePermissionMode? = nil,
        queue: [String] = [],
        popped: [String] = [],
        turns: [TerminalChatTurn] = [],
        taskList: TerminalChatTaskList? = nil,
        liveReasoning: TerminalChatReasoning? = nil,
        usageLimit: TerminalChatUsageLimit? = nil,
        contextWindow: Int? = nil,
        effortID: String? = nil,
        codexPermission: CodexPermissionMode? = nil
    ) {
        self.entries = entries
        self.backgroundTasks = backgroundTasks
        self.modelName = modelName
        self.effort = effort
        self.skills = skills
        self.modelID = modelID
        self.contextTokens = contextTokens
        self.permissionMode = permissionMode
        self.queue = queue
        self.popped = popped
        self.turns = turns
        self.taskList = taskList
        self.liveReasoning = liveReasoning
        self.usageLimit = usageLimit
        self.contextWindow = contextWindow
        self.effortID = effortID
        self.codexPermission = codexPermission
    }
}
