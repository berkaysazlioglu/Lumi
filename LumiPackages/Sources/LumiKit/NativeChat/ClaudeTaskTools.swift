import Foundation

/// Claude'un görev listesi araçları → liste / liste değişikliği (karar 214).
enum ClaudeTaskTools {
    private static let deletedStatus = "deleted"

    /// `TodoWrite.todos` listenin tamamıdır; tanınmayan girdide `nil` (sıradan
    /// araç satırı kalır).
    static func todoList(name: String, input: [String: Any]) -> TerminalChatTaskList? {
        guard name == "TodoWrite", let todos = input["todos"] as? [[String: Any]] else { return nil }
        let items = todos.compactMap { todo -> (text: String, activeText: String?, status: TerminalChatTaskList.Status)? in
            guard let text = nonEmpty(todo["content"]) else { return nil }
            return (text, nonEmpty(todo["activeForm"]), status(todo["status"]) ?? .pending)
        }
        guard !items.isEmpty || todos.isEmpty else { return nil }
        return TerminalChatTaskList(items: TerminalChatTaskList.identified(items))
    }

    static func edit(name: String, input: [String: Any]) -> TerminalChatTaskEdit? {
        switch name {
        case "TaskCreate":
            return nonEmpty(input["subject"]).map { .create(text: $0, activeText: nonEmpty(input["activeForm"])) }
        case "TaskUpdate":
            guard let taskID = identifier(input["taskId"]) else { return nil }
            if input["status"] as? String == deletedStatus { return .delete(taskID: taskID) }
            return .update(
                taskID: taskID, status: status(input["status"]),
                text: nonEmpty(input["subject"]), activeText: nonEmpty(input["activeForm"])
            )
        default:
            return nil
        }
    }

    /// `TaskCreate` sonucu: yapısal alanda, yoksa `Task #3 created…` metninde.
    static func createdTaskID(structured: [String: Any]?, output: String) -> String? {
        if let task = structured?["task"] as? [String: Any], let id = identifier(task["id"]) { return id }
        guard output.hasPrefix("Task #"), output.contains("created") else { return nil }
        let digits = output.dropFirst("Task #".count).prefix(while: \.isNumber)
        return digits.isEmpty ? nil : String(digits)
    }

    private static func status(_ value: Any?) -> TerminalChatTaskList.Status? {
        switch value as? String {
        case "pending": .pending
        case "in_progress": .inProgress
        case "completed": .completed
        default: nil
        }
    }

    private static func identifier(_ value: Any?) -> String? {
        nonEmpty(value) ?? (value as? Int).map(String.init)
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
