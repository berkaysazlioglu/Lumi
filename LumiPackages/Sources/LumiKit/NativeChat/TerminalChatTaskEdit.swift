import Foundation

/// Görev listesinde tek değişiklik (karar 214): Claude'un `TaskCreate` ve
/// `TaskUpdate` araçları listenin tamamını değil yalnız değişeni yazar; liste
/// zaman çizelgesinde birikir.
public enum TerminalChatTaskEdit: Codable, Sendable, Equatable {
    /// Kimliği sonuç verir (`TerminalChatToolResult.createdTaskID`).
    case create(text: String, activeText: String?)
    /// `nil` alan değişmedi demektir.
    case update(taskID: String, status: TerminalChatTaskList.Status?, text: String?, activeText: String?)
    case delete(taskID: String)
}

public extension TerminalChatTaskList {
    /// Değişikliğin uygulanmış hâli; bilinmeyen görevi hedefliyorsa `nil`.
    func applying(_ edit: TerminalChatTaskEdit, createdID: String?) -> TerminalChatTaskList? {
        switch edit {
        case let .create(text, activeText):
            let id = createdID ?? String((items.compactMap { Int($0.id) }.max() ?? 0) + 1)
            let item = Item(id: id, text: text, activeText: activeText, status: .pending)
            return TerminalChatTaskList(items: items.filter { $0.id != id } + [item])
        case let .update(taskID, status, text, activeText):
            guard let index = items.firstIndex(where: { $0.id == taskID }) else { return nil }
            var updated = items
            let old = items[index]
            updated[index] = Item(
                id: taskID, text: text ?? old.text, activeText: activeText ?? old.activeText, status: status ?? old.status
            )
            return TerminalChatTaskList(items: updated)
        case .delete(let taskID):
            guard items.contains(where: { $0.id == taskID }) else { return nil }
            return TerminalChatTaskList(items: items.filter { $0.id != taskID })
        }
    }

    /// `previous`'a göre değişenler: önce yeni listenin sırası, sonra silinenler.
    func changes(since previous: TerminalChatTaskList) -> [TerminalChatPlanUpdate.Change] {
        let before = Dictionary(previous.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let current = Set(items.map(\.id))
        let kept = items.compactMap { item -> TerminalChatPlanUpdate.Change? in
            guard let old = before[item.id] else { return .added(item) }
            return old == item ? nil : .updated(item)
        }
        return kept + previous.items.filter { !current.contains($0.id) }.map { .removed($0) }
    }

    /// Kimlik taşımayan listeler için (`TodoWrite`, `update_plan`): metin + kaçıncı
    /// kez geçtiği. Aynı metnin iki kopyası karışmaz, durum değişince kimlik kalır.
    static func identified(_ items: [(text: String, activeText: String?, status: Status)]) -> [Item] {
        var seen: [String: Int] = [:]
        return items.map { item in
            let occurrence = seen[item.text, default: 0]
            seen[item.text] = occurrence + 1
            return Item(id: "\(item.text)#\(occurrence)", text: item.text, activeText: item.activeText, status: item.status)
        }
    }
}
