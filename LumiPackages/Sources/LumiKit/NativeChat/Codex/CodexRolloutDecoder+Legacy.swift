import Foundation

/// `history_mode` ≠ `paginated` rollout'lar (eski sohbetin sürdürülmesi):
/// mesajlar `event_msg`'de, araçlar `response_item` çağrısı + çıktısı olarak durur.
extension CodexRolloutDecoder {
    mutating func legacyEvent(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        switch payload["type"] as? String {
        case "user_message":
            turnHasContent = true
            let text = (payload["message"] as? String).flatMap(CodexMessageText.display)
            let paths = payload["local_images"] as? [String] ?? []
            let raw = rawPrompt
            rawPrompt = nil
            let images = paths.enumerated().map { index, path in
                TerminalTranscriptRecord.Part.image(Self.pastedImage(path, ordinal: index, raw: raw, line: line))
            }
            let parts = (text.map { [.text($0)] } ?? []) + images
            return parts.isEmpty ? [] : [line.record(.user, parts)]
        case "agent_message":
            return assistantText(payload["message"] as? String, line: line)
        default:
            return compaction(line)
        }
    }

    mutating func legacyResponse(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        switch payload["type"] as? String {
        case "reasoning":
            let summary = (payload["summary"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.filter { !$0.isEmpty }
            guard !summary.isEmpty else { return [] }
            return [line.record(.assistant, [.reasoning(TerminalChatReasoning(id: line.id, text: summary.joined(separator: "\n\n")))])]
        case "function_call", "custom_tool_call", "local_shell_call":
            turnHasContent = true
            return legacyCall(payload, line: line).map { [line.record(.assistant, [.toolUse($0)])] } ?? []
        case "function_call_output", "custom_tool_call_output":
            return legacyOutput(payload, line: line)
        default:
            return []
        }
    }

    /// Tesisat çağrıları (`write_stdin`, `wait`…) satır olmaz.
    private static let hiddenTools: Set<String> = ["write_stdin", "wait", "sleep", "update_plan", "wait_agent"]

    private func legacyCall(_ payload: [String: Any], line: Line) -> TerminalChatToolCall? {
        let name = payload["name"] as? String ?? "local_shell"
        guard let id = payload["call_id"] as? String, !Self.hiddenTools.contains(name) else { return nil }
        let input = payload["input"] as? String
        let arguments = Self.arguments(of: payload) ?? [:]
        if name == "apply_patch" {
            let envelope = input ?? arguments["input"] as? String ?? ""
            var call = edit(id: id, changes: CodexPatch.changes(envelopeIn: envelope, cwd: cwd), isFailed: false, output: nil)
            call.isFinished = false
            return call
        }
        let sketch = name == "exec"
            ? CodexScriptSketch.sketch(script: input ?? "")
            : CodexScriptSketch.sketch(function: name, namespace: payload["namespace"] as? String, arguments: arguments)
        switch sketch?.tool {
        case .command:
            let script = sketch?.literal ?? ""
            return TerminalChatToolCall(
                id: id, name: Self.commandName, label: CodexCommandSummary.title(script),
                detail: CodexText.detail(script), category: .command
            )
        case let .mcp(server, tool):
            var call = TerminalChatToolSummary.call(id: id, name: "mcp__\(server)__\(tool)", input: arguments)
            if call.category == .other { call.category = .mcp }
            call.server = server
            return call
        default:
            // Betiğin kendisi gösterilmez.
            guard name != "exec" else { return nil }
            return TerminalChatToolSummary.call(id: id, name: name, input: arguments)
        }
    }

    private func legacyOutput(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        guard let id = payload["call_id"] as? String else { return [] }
        let raw = payload["output"]
        // Komut çıktısı `{"output":"…","metadata":{"exit_code":0,"duration_seconds":0.1}}` metni olabilir.
        let encoded = (raw as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let fields = raw as? [String: Any] ?? encoded
        let metadata = fields?["metadata"] as? [String: Any]
        let exitCode = metadata?["exit_code"] as? Int
        let text = Self.text(of: raw) ?? (fields?["output"] ?? fields?["content"]) as? String ?? raw as? String
        return [line.record(.user, [.toolResult(TerminalChatToolResult(
            toolUseID: id, isError: fields?["success"] as? Bool == false || (exitCode ?? 0) != 0,
            output: CodexText.output(text), exitCode: exitCode,
            durationMs: (metadata?["duration_seconds"] as? Double).map { Int($0 * 1_000) }
        ))])]
    }
}
