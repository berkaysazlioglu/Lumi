import Foundation
import LumiKit

/// Durum kataloğu (karar 137 eki, `docs/plans/2026-11-13-task-status-catalog.md`).
///
/// Her kaynak kendi durumlarını yayınlar; store'un ve görünümlerin bütün
/// davranışı durumun TÜRÜNE bakar — durum kimliğiyle karşılaştırma yapılmaz.
extension TasksStore {
    /// Kaynağın kataloğu; discovery henüz yoksa legacy.
    public func catalog(of source: TaskSourceID) -> TaskStatusCatalog {
        info(of: source)?.statuses ?? .legacy
    }

    /// Task'in Board'daki durumu — katalog dışıysa kataloğun varsayılanı.
    public func placement(of entry: TaskEntry) -> TaskStatusDefinition {
        catalog(of: entry.source).placement(of: entry.item.status)
    }

    /// Kullanıcıya gösterilen durum adı: kataloğun adı, katalog dışıysa ham değer.
    public func statusName(of entry: TaskEntry) -> String {
        if let definition = catalog(of: entry.source).definition(for: entry.item.status) { return definition.name }
        let raw = entry.item.status.rawValue
        return raw.isEmpty ? "No status" : raw
    }

    public func statusKind(of entry: TaskEntry) -> TaskStatusKind {
        placement(of: entry).kind
    }

    public func isClosed(_ key: TaskKey) -> Bool {
        entry(key).map { statusKind(of: $0).isClosed } ?? false
    }

    /// Start bu task'te sunulur mu (teslim edilmiş ya da kapalı task'te değil).
    public func canStartAgent(on key: TaskKey) -> Bool {
        entry(key).map { statusKind(of: $0).canStartAgent } ?? false
    }

    /// Kaynağın teslim durumu (ilk `in_review`); yoksa elle teslim de yok.
    public func reviewStatus(for source: TaskSourceID) -> TaskStatusDefinition? {
        catalog(of: source).first(of: .inReview)
    }

    /// Kolona bırakılan task: tek kaynakta kolonun durumu, birleşik görünümde
    /// kaynağın o türdeki ilk durumu. Kaynakta o tür yoksa false (bırakış reddedilir).
    @discardableResult
    public func move(_ key: TaskKey, toColumn column: TaskBoard.ColumnKey) -> Bool {
        guard let status = TaskBoard.status(for: column, in: catalog(of: key.source)) else { return false }
        move(key, to: status)
        return true
    }

    /// Kolon bu kaynağın task'ini kabul eder mi (sürükleme hedefi).
    public func accepts(_ key: TaskKey, in column: TaskBoard.ColumnKey) -> Bool {
        TaskBoard.status(for: column, in: catalog(of: key.source)) != nil
    }

    /// Sunucudan gelen task'leri katalogla işaretler.
    func flagged(_ items: [TaskItem], from source: TaskSourceID) -> [TaskItem] {
        catalog(of: source).flaggingUnknownStatuses(items)
    }

    func flagged(_ item: TaskItem, from source: TaskSourceID) -> TaskItem {
        flagged([item], from: source)[0]
    }

    // MARK: - Kolon daraltma

    /// Daraltma anahtarı: tek kaynakta `kaynak/durum`, birleşik görünümde `*/tür`.
    static func collapseKey(_ column: TaskBoard.ColumnKey, source: TaskSourceID?) -> String {
        switch column {
        case .status(let status): "\(source?.rawValue ?? "*")/\(status.rawValue)"
        case .kind(let kind): "*/\(kind.rawValue)"
        }
    }

    public func isCollapsed(_ column: TaskBoard.Column) -> Bool {
        let key = Self.collapseKey(column.key, source: singleVisibleSource)
        return collapsedColumns[key] ?? column.kind.isCollapsedByDefault
    }

    public func setCollapsed(_ column: TaskBoard.Column, _ collapsed: Bool) {
        collapsedColumns[Self.collapseKey(column.key, source: singleVisibleSource)] = collapsed
        persistCollapsedColumns()
    }

    func persistCollapsedColumns() {
        let columns = collapsedColumns
        Task { [config] in await config.updateUIState { $0.taskCollapsedColumns = columns } }
    }

    /// Kolonları kendi kataloğundan gelen tek kaynak (birleşik görünümde nil).
    public var singleVisibleSource: TaskSourceID? {
        let visible = visibleSources
        return visible.count == 1 ? visible[0].id : nil
    }
}
