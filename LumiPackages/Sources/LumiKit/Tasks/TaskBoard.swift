import Foundation

/// Board/List filtresi.
public struct TaskFilter: Sendable, Hashable {
    /// Atanan filtresi: hepsi, bana atananlar, atanmamışlar ya da belirli kişi.
    public enum Assignee: Sendable, Hashable {
        case anyone
        case me
        case unassigned
        case user(id: String)
    }

    public var query: String
    public var source: TaskSourceID?
    public var projectKey: String?
    public var assignee: Assignee

    public init(
        query: String = "",
        source: TaskSourceID? = nil,
        projectKey: String? = nil,
        assignee: Assignee = .anyone
    ) {
        self.query = query
        self.source = source
        self.projectKey = projectKey
        self.assignee = assignee
    }

    public var isActive: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || projectKey != nil || assignee != .anyone
    }

    /// `me`: kaynağın token sahibi; kaynak başına farklı olabilir.
    public func matches(_ entry: TaskEntry, me: TaskUser?) -> Bool {
        if let source, entry.source != source { return false }
        if let projectKey, entry.item.project?.key != projectKey { return false }
        switch assignee {
        case .anyone: break
        case .me:
            guard let me, entry.item.isAssigned(to: me.id) else { return false }
        case .unassigned:
            if !entry.item.assignees.isEmpty { return false }
        case .user(let id):
            if !entry.item.isAssigned(to: id) { return false }
        }
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return true }
        let item = entry.item
        return item.title.localizedCaseInsensitiveContains(needle)
            || item.id.localizedCaseInsensitiveContains(needle)
            || item.labels.contains { $0.localizedCaseInsensitiveContains(needle) }
    }
}

/// Saf kolonlama: filtrelenmiş task'leri kolonlara böler ve sıralar.
///
/// Tek kaynak görünürken kolonlar o kaynağın kataloğudur (adı, sırası
/// birebir). Birden çok kaynak görünürken kataloglar birleştirilemez; kolonlar
/// türe göre birleşir ve yalnız kaynakların kullandığı türler çizilir.
public enum TaskBoard {
    /// Kapalı türdeki bir kolonun varsayılan üst sınırı.
    public static let doneLimit = 20

    /// Kolonun kimliği: tek kaynakta durum, birleşik görünümde tür.
    public enum ColumnKey: Sendable, Hashable {
        case status(TaskStatus)
        case kind(TaskStatusKind)
    }

    public struct Column: Sendable, Hashable, Identifiable {
        public let key: ColumnKey
        public let title: String
        public let kind: TaskStatusKind
        public let color: TaskStatusColor?
        public let entries: [TaskEntry]
        /// Sınır yüzünden gösterilmeyen task sayısı (yalnız kapalı türlerde).
        public let hiddenCount: Int

        public var id: ColumnKey { key }
        public var totalCount: Int { entries.count + hiddenCount }
    }

    /// Kolon içi sıra: dikkat isteyen en üstte, sonra yüksek öncelik, sonra
    /// en son güncellenen. Kapalı türlerde yalnız güncellenme (en yeni üstte).
    ///
    /// - Parameters:
    ///   - sources: görünen kaynaklar, sırayla; tek elemanlıysa kolonlar onun kataloğudur.
    ///   - catalog: kaynağın kataloğu (bilinmeyen kaynakta legacy).
    public static func columns(
        _ entries: [TaskEntry],
        filter: TaskFilter,
        sources: [TaskSourceID],
        catalog: (TaskSourceID) -> TaskStatusCatalog,
        me: (TaskSourceID) -> TaskUser?,
        showAllDone: Bool = false
    ) -> [Column] {
        let visible = entries.filter { filter.matches($0, me: me($0.source)) }
        let layout = layout(sources: sources, catalog: catalog)
        let grouped = Dictionary(grouping: visible) { entry in
            key(for: entry, singleSource: layout.isSingleSource, catalog: catalog(entry.source))
        }
        return layout.columns.map { column in
            let sorted = sort(grouped[column.key] ?? [], closed: column.kind.isClosed)
            guard column.kind.isClosed, !showAllDone, sorted.count > doneLimit else {
                return Column(
                    key: column.key, title: column.title, kind: column.kind, color: column.color,
                    entries: sorted, hiddenCount: 0
                )
            }
            return Column(
                key: column.key, title: column.title, kind: column.kind, color: column.color,
                entries: Array(sorted.prefix(doneLimit)), hiddenCount: sorted.count - doneLimit
            )
        }
    }

    /// List görünümü: tek düz liste, kolon sırasına göre gruplanmış.
    public static func rows(
        _ entries: [TaskEntry],
        filter: TaskFilter,
        sources: [TaskSourceID],
        catalog: (TaskSourceID) -> TaskStatusCatalog,
        me: (TaskSourceID) -> TaskUser?
    ) -> [TaskEntry] {
        columns(entries, filter: filter, sources: sources, catalog: catalog, me: me, showAllDone: true)
            .flatMap(\.entries)
    }

    /// Kolona bırakılan task'in yeni durumu: tek kaynakta kolonun durumu,
    /// birleşik görünümde kaynağın o türdeki ilk durumu. Kaynakta o tür yoksa nil.
    public static func status(for key: ColumnKey, in catalog: TaskStatusCatalog) -> TaskStatus? {
        switch key {
        case .status(let status): catalog.contains(status) ? status : nil
        case .kind(let kind): catalog.first(of: kind)?.id
        }
    }

    /// Task'in kolonu — katalog dışı durum kataloğun varsayılan kolonuna düşer.
    public static func key(for entry: TaskEntry, singleSource: Bool, catalog: TaskStatusCatalog) -> ColumnKey {
        let placement = catalog.placement(of: entry.item.status)
        return singleSource ? .status(placement.id) : .kind(placement.kind)
    }

    private struct ColumnLayout {
        let key: ColumnKey
        let title: String
        let kind: TaskStatusKind
        let color: TaskStatusColor?
    }

    private static func layout(
        sources: [TaskSourceID],
        catalog: (TaskSourceID) -> TaskStatusCatalog
    ) -> (isSingleSource: Bool, columns: [ColumnLayout]) {
        if sources.count == 1 {
            let columns = catalog(sources[0]).statuses.map {
                ColumnLayout(key: .status($0.id), title: $0.name, kind: $0.kind, color: $0.color)
            }
            return (true, columns)
        }
        let used = Set(sources.flatMap { catalog($0).kinds })
        let kinds = used.isEmpty ? TaskStatusCatalog.legacy.kinds : TaskStatusKind.allCases.filter(used.contains)
        return (false, kinds.map { ColumnLayout(key: .kind($0), title: $0.title, kind: $0, color: nil) })
    }

    static func sort(_ entries: [TaskEntry], closed: Bool) -> [TaskEntry] {
        entries.sorted { lhs, rhs in
            let left = lhs.item
            let right = rhs.item
            if !closed {
                if left.needsAttention != right.needsAttention { return left.needsAttention }
                let leftPriority = left.priority ?? .none
                let rightPriority = right.priority ?? .none
                if leftPriority != rightPriority { return leftPriority > rightPriority }
            }
            if left.updatedAt != right.updatedAt { return left.updatedAt > right.updatedAt }
            return left.id < right.id
        }
    }
}

/// Atama seçicisinin sırası (kullanıcı kararı 5): `You` en üstte, sonra
/// diğerleri ada göre.
public enum TaskUserOrdering {
    public struct Option: Sendable, Hashable, Identifiable {
        public let user: TaskUser
        public let isMe: Bool

        public var id: String { user.id }
        public var title: String { isMe ? "You (\(user.name))" : user.name }
    }

    public static func options(users: [TaskUser], me: TaskUser?) -> [Option] {
        var seen = Set<String>()
        var result: [Option] = []
        if let me {
            result.append(Option(user: me, isMe: true))
            seen.insert(me.id)
        }
        let others = users
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        result.append(contentsOf: others.map { Option(user: $0, isMe: false) })
        return result
    }
}
