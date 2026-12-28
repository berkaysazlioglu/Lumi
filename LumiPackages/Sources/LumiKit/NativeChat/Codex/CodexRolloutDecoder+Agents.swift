import Foundation

/// Alt ajanlar (collaboration v2). Görev metni şifreli yazılır, gösterilemez;
/// kart ajanın adını, durumunu ve teslim raporunu taşır. Ajanın kendi sohbeti
/// ayrı bir rollout'tur ve `agentID` (alt thread kimliği) ile açılır.
extension CodexRolloutDecoder {
    private static let rootPath = "/root/"

    mutating func agentActivity(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        guard let threadID = item["agent_thread_id"] as? String else { return [] }
        turnHasContent = true
        let path = item["agent_path"] as? String ?? threadID
        switch item["kind"] as? String {
        case "started":
            return start(Agent(threadID: threadID, model: item["model"] as? String, isRunning: true), path: path, line: line)
        case "interacted":
            // Bitmiş ajana yeni iş verildi: kart yeniden çalışır.
            guard let agent = agents[path], !agent.isRunning else { return [] }
            return start(Agent(threadID: threadID, model: agent.model, isRunning: true), path: path, line: line)
        case "completed":
            reportsAgentCompletion = true
            return finish(path, threadID: threadID, outcome: .completed, line: line)
        case "interrupted":
            return finish(path, threadID: threadID, outcome: .stopped, line: line)
        default:
            return []
        }
    }

    private mutating func start(_ agent: Agent, path: String, line: Line) -> [TerminalTranscriptRecord] {
        agents[path] = agent
        return [line.record(.assistant, [.agentUse(TerminalChatAgentRun(
            toolUseID: agent.threadID, agentID: agent.threadID, description: Self.label(path), model: agent.model,
            status: .background
        ))])]
    }

    private mutating func finish(
        _ path: String, threadID: String, outcome: TerminalChatTaskUpdate.Outcome, line: Line
    ) -> [TerminalTranscriptRecord] {
        agents[path]?.isRunning = false
        return [line.record(.user, [.taskUpdate(TerminalChatTaskUpdate(
            taskID: threadID, toolUseID: threadID, outcome: outcome
        ))])]
    }

    /// `response_item/agent_message`: ajanın üstüne yazdığı rapor. Bitişi ayrıca
    /// bildirmeyen sürümlerde rapor bitişin kendisidir.
    mutating func agentReport(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        guard let author = payload["author"] as? String, let agent = agents[author],
              let report = Self.text(of: payload["content"]).flatMap(CodexMessageText.finalAnswer) else { return [] }
        if !reportsAgentCompletion { agents[author]?.isRunning = false }
        return [line.record(.user, [.taskUpdate(TerminalChatTaskUpdate(
            taskID: agent.threadID, toolUseID: agent.threadID,
            outcome: reportsAgentCompletion ? nil : .completed, report: report
        ))])]
    }

    /// `/root/shader` → `shader`; iç içe ajanda `a/b`.
    private static func label(_ path: String) -> String {
        path.hasPrefix(rootPath) ? String(path.dropFirst(rootPath.count)) : path
    }
}
