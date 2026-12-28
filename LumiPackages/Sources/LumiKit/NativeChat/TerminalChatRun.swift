import Foundation

/// Araç çağrısının türü (karar 214): araç satırının ikonu ve "Read 3 files and
/// ran 1 command" cümlesi buna göre kurulur. Claude ve Codex aynı kümeye iner.
public enum TerminalChatToolCategory: Codable, Sendable, Equatable, Hashable, CaseIterable {
    case read
    case search
    case listFiles
    case command
    case fileChange
    case webSearch
    case webFetch
    case browser
    case mcp
    case subagent
    case plan
    case other
}

/// Bir çağrının değiştirdiği tek dosya. Codex `apply_patch` tek çağrıda birden
/// çok dosya taşır; Claude düzenlemeleri hep bir dosyadır.
public struct TerminalChatFileChange: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: Codable, Sendable, Equatable {
        case added
        case edited
        case deleted
        case renamed
    }

    /// Mutlak yol (yeniden adlandırmada yeni yol).
    public let path: String
    public let kind: Kind
    /// Yalnız `renamed`: eski yol.
    public let previousPath: String?
    /// Satırlar bilinmiyorsa `nil` (ör. içeriksiz silme).
    public let diff: TerminalChatDiff?

    public init(path: String, kind: Kind, previousPath: String? = nil, diff: TerminalChatDiff? = nil) {
        self.path = path
        self.kind = kind
        self.previousPath = previousPath
        self.diff = diff
    }

    public var id: String { path }
    public var additions: Int { diff?.additions ?? 0 }
    public var deletions: Int { diff?.deletions ?? 0 }
}

/// Web aramasının bulduğu sayfa.
public struct TerminalChatWebHit: Codable, Sendable, Equatable {
    public let title: String
    public let url: String

    public init(title: String, url: String) {
        self.title = title
        self.url = url
    }
}

/// Ajanın düşüncesi (Claude `thinking`, Codex `Reasoning` özeti).
public struct TerminalChatReasoning: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let text: String
    /// İkisi de biliniyorsa "Thought for 12s".
    public let startedAt: Date?
    public let endedAt: Date?

    public init(id: String, text: String, startedAt: Date? = nil, endedAt: Date? = nil) {
        self.id = id
        self.text = text
        self.startedAt = startedAt
        self.endedAt = endedAt
    }
}

/// Ajanın görev listesi (Claude `TodoWrite` / `Task*`, Codex `update_plan`).
public struct TerminalChatTaskList: Codable, Sendable, Equatable {
    public enum Status: Codable, Sendable, Equatable {
        case pending
        case inProgress
        case completed
        case skipped
        case failed

        /// Bu görev için yapılacak iş kalmadı.
        public var isSettled: Bool {
            switch self {
            case .completed, .skipped, .failed: true
            case .pending, .inProgress: false
            }
        }
    }

    public struct Item: Codable, Sendable, Equatable, Identifiable {
        /// Listede sabit kimlik (Claude görev kimliği; yoksa metin + sıra).
        public let id: String
        public let text: String
        /// Yürürken gösterilen hâli (`activeForm`); yoksa `text`.
        public let activeText: String?
        public let status: Status

        public init(id: String, text: String, activeText: String? = nil, status: Status) {
            self.id = id
            self.text = text
            self.activeText = activeText
            self.status = status
        }
    }

    public let items: [Item]
    /// Codex'in güncellemeye eklediği açıklama.
    public let explanation: String?

    public init(items: [Item], explanation: String? = nil) {
        self.items = items
        self.explanation = explanation
    }

    public var completedCount: Int { items.filter { $0.status == .completed }.count }
    public var isSettled: Bool { items.allSatisfy(\.status.isSettled) }
}

/// Görev listesinin bir güncellemesi: yeni hâli + öncekine göre değişenler.
public struct TerminalChatPlanUpdate: Sendable, Equatable, Identifiable {
    public enum Change: Sendable, Equatable {
        case added(TerminalChatTaskList.Item)
        case removed(TerminalChatTaskList.Item)
        /// Durumu ya da metni değişti (yeni hâli).
        case updated(TerminalChatTaskList.Item)
    }

    /// Güncellemeyi yapan çağrının kimliği.
    public let id: String
    public let list: TerminalChatTaskList
    /// `nil` = ilk liste (tamamı gösterilir); boş = değişen yok.
    public let changes: [Change]?

    public init(id: String, list: TerminalChatTaskList, changes: [Change]? = nil) {
        self.id = id
        self.list = list
        self.changes = changes
    }
}

/// Bir araç satırının (run) üyesi, transkriptteki sırasıyla: iki düzyazı
/// arasındaki bütün çağrılar, düşünceler ve plan güncellemeleri TEK satırdır.
public enum TerminalChatRunStep: Sendable, Equatable, Identifiable {
    case call(TerminalChatToolCall)
    case thought(TerminalChatReasoning)
    case plan(TerminalChatPlanUpdate)

    public var id: String {
        switch self {
        case .call(let call): call.id
        case .thought(let thought): "thought:" + thought.id
        case .plan(let update): "plan:" + update.id
        }
    }

    public var call: TerminalChatToolCall? {
        if case .call(let call) = self { return call }
        return nil
    }
}
