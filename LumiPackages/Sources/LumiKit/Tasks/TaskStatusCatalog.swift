import Foundation

/// Bir task durumunun tel değeri — kaynağın kendi kimliği (`new`,
/// `code_review`…). Anlamı kaynağın kataloğundaki türden gelir
/// (`TaskStatusCatalog`); Lumi davranışı hiçbir zaman bu değere bakmaz.
public struct TaskStatus: RawRepresentable, Sendable, Hashable, Comparable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// Katalog yayınlamayan kaynağın dört değeri (protokol v1'in ilk hâli).
    public static let todo = TaskStatus("todo")
    public static let inProgress = TaskStatus("in_progress")
    public static let inReview = TaskStatus("in_review")
    public static let done = TaskStatus("done")

    public static func < (lhs: TaskStatus, rhs: TaskStatus) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Lumi'nin bildiği sekiz durum türü. Kaynak her durumunu bunlardan birine
/// bağlar; Board'un, ajan akışının ve telefonun bütün davranışı türe bakar.
/// Sıra, birden çok kaynağın türe göre birleşen kolonlarının sırasıdır.
public enum TaskStatusKind: String, CaseIterable, Sendable, Hashable {
    case backlog
    case todo
    case inProgress = "in_progress"
    case inReview = "in_review"
    case qa
    case done
    case canceled
    case archived

    public var title: String {
        switch self {
        case .backlog: "Backlog"
        case .todo: "Todo"
        case .inProgress: "In Progress"
        case .inReview: "In Review"
        case .qa: "QA"
        case .done: "Done"
        case .canceled: "Canceled"
        case .archived: "Archived"
        }
    }

    /// Kapalı türler: kolon sınırı, yalnız güncellenmeye göre sıra, telefonda
    /// önce kırpılma, Start yok.
    public var isClosed: Bool {
        switch self {
        case .done, .canceled, .archived: true
        case .backlog, .todo, .inProgress, .inReview, .qa: false
        }
    }

    /// Ajan bu türdeki bir task'te başlatılabilir mi (teslim edilmiş ya da
    /// testteki iş yeniden başlatılmaz).
    public var canStartAgent: Bool {
        switch self {
        case .backlog, .todo, .inProgress: true
        case .inReview, .qa, .done, .canceled, .archived: false
        }
    }

    /// Board'da varsayılan olarak daraltılmış kolon.
    public var isCollapsedByDefault: Bool { self == .archived }
}

/// Kaynağın bir durumu için isteğe bağlı renk — yalnız Lumi paletinden bir ad
/// (tema uyumu için ham renk kabul edilmez). Yoksa türün rengi kullanılır.
public enum TaskStatusColor: String, CaseIterable, Sendable, Hashable {
    case blue, teal, pink, orange, lime, purple, red, gray
}

/// Kaynağın kataloğundaki bir durum.
public struct TaskStatusDefinition: Sendable, Hashable, Identifiable {
    public let id: TaskStatus
    public let name: String
    public let kind: TaskStatusKind
    public let color: TaskStatusColor?

    public init(id: TaskStatus, name: String, kind: TaskStatusKind, color: TaskStatusColor? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.color = color
    }
}

/// Bir kaynağın durumları — sıra kolon sırasıdır. Discovery'de `statuses`
/// yayınlamayan kaynak `legacy` kataloğu alır (bugünkü dört durum).
public struct TaskStatusCatalog: Sendable, Hashable {
    /// Lumi her istekte bu başlığı gönderir: kataloğu anlayan istemci. Başlığı
    /// görmeyen sunucu eski Lumi'ler için dört değere katlamayı sürdürebilir.
    public static let requestHeader = "Lumi-Tasks-Statuses"
    public static let requestHeaderValue = "catalog"

    public let statuses: [TaskStatusDefinition]
    /// Kaynak katalog yayınlamadı; dört varsayılan durum kullanılıyor.
    public let isLegacy: Bool

    /// En az bir açık türde durum içermeyen ya da boş liste geçersizdir.
    /// Tekrarlanan kimliğin yalnız ilki tutulur.
    public init?(statuses: [TaskStatusDefinition]) {
        var seen: Set<TaskStatus> = []
        let unique = statuses.filter { !$0.id.rawValue.isEmpty && seen.insert($0.id).inserted }
        guard unique.contains(where: { !$0.kind.isClosed }) else { return nil }
        self.statuses = unique
        self.isLegacy = false
    }

    private init(legacy statuses: [TaskStatusDefinition]) {
        self.statuses = statuses
        self.isLegacy = true
    }

    public static let legacy = TaskStatusCatalog(legacy: [
        TaskStatusDefinition(id: .todo, name: TaskStatusKind.todo.title, kind: .todo),
        TaskStatusDefinition(id: .inProgress, name: TaskStatusKind.inProgress.title, kind: .inProgress),
        TaskStatusDefinition(id: .inReview, name: TaskStatusKind.inReview.title, kind: .inReview),
        TaskStatusDefinition(id: .done, name: TaskStatusKind.done.title, kind: .done),
    ])

    public func definition(for status: TaskStatus) -> TaskStatusDefinition? {
        statuses.first { $0.id == status }
    }

    public func contains(_ status: TaskStatus) -> Bool {
        definition(for: status) != nil
    }

    /// Türün ilk durumu — Start, teslim ve türe bırakılan kart bunu seçer.
    public func first(of kind: TaskStatusKind) -> TaskStatusDefinition? {
        statuses.first { $0.kind == kind }
    }

    /// Yeni task'in varsayılanı ve katalogda olmayan durumlu task'in kolonu:
    /// ilk `todo`, yoksa ilk açık durum.
    public var defaultStatus: TaskStatusDefinition {
        first(of: .todo) ?? statuses.first { !$0.kind.isClosed } ?? statuses[0]
    }

    /// Task'in Board'daki durumu: katalogda yoksa `defaultStatus`.
    public func placement(of status: TaskStatus) -> TaskStatusDefinition {
        definition(for: status) ?? defaultStatus
    }

    /// Katalogun kullandığı türler, `TaskStatusKind` sırasıyla.
    public var kinds: [TaskStatusKind] {
        let used = Set(statuses.map(\.kind))
        return TaskStatusKind.allCases.filter(used.contains)
    }

    /// Katalogda bir sonraki durum (telefonda kaydırma). Arşiv türüne
    /// kendiliğinden geçilmez; son durumda nil.
    public func next(after status: TaskStatus) -> TaskStatusDefinition? {
        guard let index = statuses.firstIndex(where: { $0.id == status }) else { return nil }
        return statuses.dropFirst(index + 1).first { $0.kind != .archived }
    }

    /// Bir istemcinin gönderdiği durum değeri: katalogdaysa kendisi; değilse ve
    /// legacy dört değerden biriyse (kataloğu bilmeyen eski telefon) o türün
    /// ilk durumu; yoksa nil.
    public func resolving(_ raw: String) -> TaskStatus? {
        let status = TaskStatus(raw)
        if contains(status) { return status }
        guard let legacy = Self.legacy.definition(for: status) else { return nil }
        return first(of: legacy.kind)?.id
    }

    /// Katalog dışı durumlu task'leri işaretler (atılmaz; `Needs attention`).
    public func flaggingUnknownStatuses(_ items: [TaskItem]) -> [TaskItem] {
        items.map { item in
            guard !contains(item.status), !item.needsAttention else { return item }
            var copy = item
            copy.needsAttention = true
            return copy
        }
    }
}
