import Foundation

/// Asistan kaydının blokları: düzyazı, düşünce, araç / ajan çağrısı, görev listesi.
extension TerminalTranscriptRecordDecoder {
    /// Ajan prompt'unun chat'te tutulan en fazla uzunluğu.
    static let agentPromptLimit = 6_000
    private static let agentTools: Set<String> = ["Agent", "Task"]

    static func assistantParts(
        _ content: Any?, recordID: String, endedAt: Date?
    ) -> [TerminalTranscriptRecord.Part] {
        if let string = content as? String {
            return trimmedText(string).map { [.text($0)] } ?? []
        }
        guard let blocks = content as? [[String: Any]] else { return [] }
        return blocks.enumerated().compactMap { index, block in
            switch block["type"] as? String {
            case "text":
                return trimmedText(block["text"]).map { .text($0) }
            case "thinking":
                guard let text = trimmedText(block["thinking"]) else { return nil }
                if ClaudeThinkingBlock.isNarration(signature: block["signature"] as? String) { return .narration(text) }
                return .reasoning(TerminalChatReasoning(id: "\(recordID)#\(index)", text: text, endedAt: endedAt))
            case "tool_use":
                return toolUse(block)
            default:
                return nil
            }
        }
    }

    private static func toolUse(_ block: [String: Any]) -> TerminalTranscriptRecord.Part {
        let name = block["name"] as? String ?? "tool"
        let id = block["id"] as? String ?? ""
        if let agent = agentRun(id: id, name: name, input: block["input"]) { return .agentUse(agent) }
        let input = block["input"] as? [String: Any] ?? [:]
        if let list = ClaudeTaskTools.todoList(name: name, input: input) { return .taskList(list, callID: id) }
        let call = TerminalChatToolSummary.call(id: id, name: name, input: block["input"])
        if let edit = ClaudeTaskTools.edit(name: name, input: input) { return .taskEdit(edit, call: call) }
        return .toolUse(call)
    }

    private static func agentRun(id: String, name: String, input: Any?) -> TerminalChatAgentRun? {
        guard agentTools.contains(name), let fields = input as? [String: Any],
              let prompt = fields["prompt"] as? String else { return nil }
        return TerminalChatAgentRun(
            toolUseID: id,
            description: trimmedText(fields["description"]) ?? "Agent",
            agentType: fields["subagent_type"] as? String ?? "",
            model: fields["model"] as? String,
            prompt: TerminalChatText.clipped(prompt, limit: agentPromptLimit)
        )
    }
}
