import Foundation

/// Tur sınırları, hatalar, model / effort ve context sayaçları.
extension CodexRolloutDecoder {
    mutating func lifecycle(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        switch payload["type"] as? String {
        case "task_started", "turn_started":
            return turnStarted(payload, line: line)
        case "task_complete", "turn_complete":
            return turnCompleted(payload, line: line)
        case "turn_aborted":
            rawPrompt = nil
            let stopped = stoppedRows()
            let rows = stopped.isEmpty ? [] : [line.record(.assistant, stopped, idSuffix: "#stopped")]
            return rows + [line.record(.system, [
                .turn(.ended(outcome: .interrupted, durationMs: payload["duration_ms"] as? Int)),
            ])]
        case "error":
            return failure(payload).map { [line.record(.system, [$0])] } ?? []
        case "thread_rolled_back":
            guard let turns = payload["num_turns"] as? Int, turns > 0 else { return [] }
            return [line.record(.system, [.rollback(turns: turns)])]
        case "token_count":
            return tokenCount(payload, line: line)
        default:
            return []
        }
    }

    private mutating func turnStarted(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        // Kullanıcının başlattığı turda sıkıştırma otomatiktir.
        turnHasContent = (payload["turn_attribution"] as? [String: Any])?["turn_trigger"] is String
        lastFailure = nil
        trimLiveCalls()
        let window = (payload["model_context_window"] as? Int).map { [TerminalTranscriptRecord.Part.contextWindow($0)] } ?? []
        return [line.record(.system, [.turn(.started)] + window)]
    }

    private mutating func turnCompleted(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        rawPrompt = nil
        let error = payload["error"] as? [String: Any]
        // Sonuçsuz kalan canlı satır turla birlikte düşer; betiğinden ayrılmış
        // komut turdan sonra da sürer.
        let dropped = dropLiveCalls { !$0.isDetached }
        let alert = if let error { failure(error) } else { TerminalTranscriptRecord.Part?.none }
        let end = TerminalTranscriptRecord.Part.turn(.ended(
            outcome: error == nil ? .completed : .failed, durationMs: payload["duration_ms"] as? Int
        ))
        let rows = dropped.isEmpty ? [] : [line.record(.assistant, dropped, idSuffix: "#dropped")]
        return rows + [line.record(.system, [alert].compactMap(\.self) + [end])]
    }

    /// Aynı hata hem `error` hem `task_complete.error` olarak yazılabilir.
    private mutating func failure(_ error: [String: Any]) -> TerminalTranscriptRecord.Part? {
        let message = error["message"] as? String ?? ""
        guard lastFailure != message else { return nil }
        lastFailure = message
        return .alert(CodexFailure.alert(error, limits: limits))
    }

    /// Halka `last_token_usage`'a bakar; `total_token_usage` harcamanın toplamıdır.
    private mutating func tokenCount(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        if let rates = payload["rate_limits"] as? [String: Any] { readLimits(rates) }
        guard let info = payload["info"] as? [String: Any] else { return [] }
        let usage = info["last_token_usage"] as? [String: Any]
        let total = (usage?["total_tokens"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        if let total {
            previousContextTokens = contextTokens
            contextTokens = total
            isContextFromCompaction = usage?["input_tokens"] as? Int == 0
        }
        let window = (info["model_context_window"] as? Int).map { [TerminalTranscriptRecord.Part.contextWindow($0)] } ?? []
        guard total != nil || !window.isEmpty else { return [] }
        return [line.record(.assistant, window, contextTokens: total)]
    }

    /// Başka bir limitin (`premium`…) boş pencereleri asıl limiti ezmez.
    private mutating func readLimits(_ rates: [String: Any]) {
        guard rates["limit_id"] as? String ?? "codex" == "codex" else { return }
        let windows = [rates["primary"], rates["secondary"]].compactMap { CodexRateWindow($0 ?? nil) }
        if !windows.isEmpty { limits = windows }
    }

    func settings(_ payload: [String: Any], effortKey: String, line: Line) -> [TerminalTranscriptRecord] {
        let model = payload["model"] as? String
        let effort = payload[effortKey] as? String
        let permission = CodexPermissionMode.from(
            approvalPolicy: payload["approval_policy"], reviewer: payload["approvals_reviewer"] as? String,
            profileID: (payload["active_permission_profile"] as? [String: Any])?["id"] as? String
        )
        guard model != nil || effort != nil || permission != nil else { return [] }
        return [line.record(.assistant, [], model: model, effortID: effort, codexPermission: permission)]
    }

    /// Sıkıştırmanın `token_count`'u öğeden hemen önce yazılır ve yeni boyu taşır.
    mutating func compaction(_ line: Line) -> [TerminalTranscriptRecord] {
        let after = isContextFromCompaction ? contextTokens : nil
        let compaction = TerminalChatCompaction(
            trigger: turnHasContent ? .automatic : .manual,
            preTokens: isContextFromCompaction ? previousContextTokens : contextTokens,
            postTokens: after
        )
        return [line.record(.system, [.compaction(compaction)])]
    }

    // MARK: - Görev listesi

    /// `update_plan` çağrısı (Codex modellerinin bir kısmı sunar).
    func taskList(_ payload: [String: Any]) -> TerminalTranscriptRecord.Part? {
        guard payload["name"] as? String == "update_plan", let arguments = Self.arguments(of: payload),
              let plan = arguments["plan"] as? [[String: Any]] else { return nil }
        let items = plan.enumerated().compactMap { index, step -> TerminalChatTaskList.Item? in
            guard let text = step["step"] as? String, !text.isEmpty else { return nil }
            return TerminalChatTaskList.Item(id: "\(index):\(text)", text: text, status: Self.status(step["status"] as? String))
        }
        let explanation = (arguments["explanation"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return .taskList(TerminalChatTaskList(items: items, explanation: explanation), callID: payload["call_id"] as? String ?? "")
    }

    private static func status(_ raw: String?) -> TerminalChatTaskList.Status {
        switch raw {
        case "completed": .completed
        case "in_progress": .inProgress
        default: .pending
        }
    }

    /// `function_call.arguments` JSON metnidir.
    static func arguments(of payload: [String: Any]) -> [String: Any]? {
        guard let raw = payload["arguments"] as? String ?? payload["input"] as? String else {
            return payload["action"] as? [String: Any]
        }
        return (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
    }
}
