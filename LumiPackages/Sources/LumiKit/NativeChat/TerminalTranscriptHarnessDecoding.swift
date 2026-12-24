import Foundation

/// Harness'in transkripte yazdığı, kullanıcının yazmadığı kayıtların terminal
/// chat'indeki karşılığı (karar 196): slash komut zarfı, yerel komut çıktısı,
/// bash modu (`!`) komutu + çıktısı,
/// arka plan görev bildirimi, alt ajanın teslim ettiği rapor, sıkıştırma
/// sınırı + özeti ve skill listesi. Telefon chat'i bunları gizlemeye devam
/// eder (karar 95, `HarnessInjectedTurn`); burada görünür hâle çevrilirler.
enum TerminalTranscriptHarnessDecoding {
    /// Sıkıştırma özeti ve ajan raporu için üst sınır.
    static let longTextLimit = 20_000
    static let commandOutputLimit = 6_000
    private static let skillSummaryLimit = 160
    private static let deliveredElsewhereMarker = "report was delivered to you as a message"

    // MARK: - Kullanıcı metni

    /// Düz kullanıcı metninin özel karşılığı; `nil` = sıradan metin (ya da
    /// gizlenecek bir harness turu) — çağıran karar 95 filtresine bırakır.
    static func part(forUserText text: String) -> TerminalTranscriptRecord.Part? {
        if let envelope = HarnessInjectedTurn.commandEnvelope(text) {
            let short = envelope.name.hasPrefix("/") ? String(envelope.name.dropFirst()) : envelope.name
            return .command(name: short, args: envelope.args)
        }
        let head = text.drop(while: \.isWhitespace)
        if head.hasPrefix("<local-command-stdout>") {
            return commandOutput(tag("local-command-stdout", in: text), isError: false)
        }
        if head.hasPrefix("<local-command-stderr>") {
            return commandOutput(tag("local-command-stderr", in: text), isError: true)
        }
        if head.hasPrefix("<bash-input>") {
            let command = tag("bash-input", in: text)?.trimmed ?? ""
            return command.isEmpty ? nil : .shellCommand(TerminalChatText.clipped(command, limit: commandOutputLimit))
        }
        if head.hasPrefix("<bash-stdout>") || head.hasPrefix("<bash-stderr>") {
            return shellOutput(text)
        }
        if head.hasPrefix("<task-notification>") {
            return taskNotification(text, usage: nil).map { .taskUpdate($0) }
        }
        return nil
    }

    private static func commandOutput(_ raw: String?, isError: Bool) -> TerminalTranscriptRecord.Part? {
        guard let raw else { return nil }
        let text = TerminalChatText.clipped(TerminalChatText.strippingANSI(raw), limit: commandOutputLimit)
        return text.isEmpty ? nil : .commandOutput(text: text, isError: isError)
    }

    /// Yerel komutun modele giden dökümü: `isMeta` bir user kaydıdır ve komutun
    /// terminal çıktısının hemen ardından gelir. Tanınmayan `isMeta` → `nil`.
    static func commandReport(_ record: [String: Any]) -> TerminalChatReport? {
        guard record["type"] as? String == "user",
              let text = (record["message"] as? [String: Any])?["content"] as? String else { return nil }
        return TerminalChatReport(markdown: text)
    }

    /// Bash modunun çıktısı: `<bash-stdout>…</bash-stdout><bash-stderr>…</bash-stderr>`.
    /// Yalnız stderr doluysa hata olarak görünür.
    private static func shellOutput(_ text: String) -> TerminalTranscriptRecord.Part? {
        let stdout = TerminalChatText.strippingANSI(tag("bash-stdout", in: text) ?? "")
        let stderr = TerminalChatText.strippingANSI(tag("bash-stderr", in: text) ?? "")
        let combined = [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        guard !combined.isEmpty else { return nil }
        return .commandOutput(
            text: TerminalChatText.clipped(combined, limit: commandOutputLimit),
            isError: stdout.isEmpty
        )
    }

    // MARK: - Görev bildirimi

    /// `<task-notification>` zarfı. `usage`: `attachment` kaydının yapısal
    /// sayaçları (varsa zarftakilerin yerine geçer).
    static func taskNotification(_ text: String, usage: [String: Any]?) -> TerminalChatTaskUpdate? {
        guard let taskID = tag("task-id", in: text)?.trimmed, !taskID.isEmpty else { return nil }
        let result = tag("result", in: text)?.trimmed
        let report = result.flatMap { $0.isEmpty || $0.contains(deliveredElsewhereMarker) ? nil : $0 }
        return TerminalChatTaskUpdate(
            taskID: taskID,
            toolUseID: tag("tool-use-id", in: text)?.trimmed,
            outcome: outcome(tag("status", in: text)?.trimmed),
            summary: tag("summary", in: text)?.trimmed,
            report: report.map { TerminalChatText.clipped($0, limit: longTextLimit) },
            toolUses: usage?["toolUses"] as? Int ?? tag("tool_uses", in: text).flatMap { Int($0.trimmed) },
            tokens: usage?["totalTokens"] as? Int ?? tag("subagent_tokens", in: text).flatMap { Int($0.trimmed) },
            durationMs: usage?["durationMs"] as? Int ?? tag("duration_ms", in: text).flatMap { Int($0.trimmed) }
        )
    }

    private static func outcome(_ status: String?) -> TerminalChatTaskUpdate.Outcome? {
        switch status?.lowercased() {
        case nil, "": return nil
        case "failed", "error": return .failed
        case "killed", "stopped", "cancelled", "canceled": return .stopped
        default: return .completed
        }
    }

    /// Alt ajanın `SubagentHandback` ile teslim ettiği son rapor: `isMeta` bir
    /// user kaydıdır, metni `origin.handbackReportText`'tedir.
    static func handback(_ record: [String: Any]) -> TerminalChatTaskUpdate? {
        guard let origin = record["origin"] as? [String: Any],
              origin["handback"] as? Bool == true,
              let taskID = (origin["senderTaskId"] as? String) ?? (origin["from"] as? String),
              let report = (origin["handbackReportText"] as? String)?.trimmed, !report.isEmpty
        else { return nil }
        return TerminalChatTaskUpdate(
            taskID: taskID, report: TerminalChatText.clipped(report, limit: longTextLimit)
        )
    }

    // MARK: - Araç sonucunun yapısal yanı

    /// `Agent` / `Task` aracının `toolUseResult`'ı.
    static func agentOutcome(_ structured: [String: Any]) -> TerminalChatToolResult.AgentOutcome? {
        let status = structured["status"] as? String
        guard structured["agentId"] != nil || structured["totalToolUseCount"] != nil else { return nil }
        let isLaunch = status == "async_launched"
        return TerminalChatToolResult.AgentOutcome(
            agentID: structured["agentId"] as? String,
            isLaunch: isLaunch,
            report: isLaunch ? nil : agentReport(structured),
            toolUses: structured["totalToolUseCount"] as? Int,
            tokens: structured["totalTokens"] as? Int,
            durationMs: structured["totalDurationMs"] as? Int
        )
    }

    private static func agentReport(_ structured: [String: Any]) -> String? {
        let handback = (structured["handbackReport"] as? [String: Any])?["text"] as? String
        let content = (structured["content"] as? [[String: Any]])?
            .compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            .joined(separator: "\n\n")
        guard let text = (handback ?? content)?.trimmed, !text.isEmpty,
              !text.contains(deliveredElsewhereMarker) else { return nil }
        return TerminalChatText.clipped(text, limit: longTextLimit)
    }

    /// `TaskStop` sonucu: durdurulan görev.
    static func stoppedTask(_ structured: [String: Any]) -> TerminalChatTaskUpdate? {
        guard let taskID = structured["task_id"] as? String, structured["task_type"] != nil else { return nil }
        return TerminalChatTaskUpdate(taskID: taskID, outcome: .stopped)
    }

    // MARK: - Sıkıştırma

    static func compaction(_ record: [String: Any]) -> TerminalChatCompaction {
        let metadata = record["compactMetadata"] as? [String: Any] ?? [:]
        return TerminalChatCompaction(
            trigger: (metadata["trigger"] as? String) == "manual" ? .manual : .automatic,
            preTokens: metadata["preTokens"] as? Int,
            postTokens: metadata["postTokens"] as? Int
        )
    }

    /// Özetin okunacak kısmı: harness'in giriş cümlesi ve `<system-reminder>`
    /// blokları atılır.
    static func compactSummary(_ raw: String) -> String {
        var text = raw
        while let open = text.range(of: "<system-reminder>"),
              let close = text.range(of: "</system-reminder>", range: open.upperBound..<text.endIndex) {
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        if let marker = text.range(of: "Summary:\n") {
            text = String(text[marker.upperBound...])
        }
        return TerminalChatText.clipped(text.trimmed, limit: longTextLimit)
    }

    // MARK: - Skill listesi

    /// `skill_listing` eki: `names` + `- ad: açıklama` satırları.
    static func skills(_ attachment: [String: Any]) -> [TerminalChatSkill] {
        guard let names = attachment["names"] as? [String], !names.isEmpty else { return [] }
        let known = Set(names)
        var summaries: [String: String] = [:]
        for line in (attachment["content"] as? String ?? "").split(whereSeparator: \.isNewline) {
            guard line.hasPrefix("- ") else { continue }
            let body = line.dropFirst(2)
            // Ad `:` içerebilir (`plugin:skill`) — bilinen en uzun ad kazanır.
            var search = body.startIndex
            while let separator = body.range(of: ": ", range: search..<body.endIndex) {
                let name = String(body[body.startIndex..<separator.lowerBound])
                if known.contains(name) {
                    summaries[name] = String(body[separator.upperBound...].prefix(skillSummaryLimit))
                }
                search = separator.upperBound
            }
        }
        return names.map { TerminalChatSkill(name: $0, summary: summaries[$0] ?? "") }
    }

    // MARK: - Yardımcılar

    static func tag(_ name: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(name)>"),
              let close = text.range(of: "</\(name)>", range: open.upperBound..<text.endIndex)
        else { return nil }
        return String(text[open.upperBound..<close.lowerBound])
    }
}

/// Chat'te gösterilen ham metinler için saf yardımcılar.
public enum TerminalChatText {
    /// CSI (`ESC [ … harf`) ve OSC (`ESC ] … BEL | ESC \`) dizileri.
    private static let ansiPattern = try? NSRegularExpression(
        pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)"
    )

    /// Terminal renk/stil kodları atılır (`/context`, `/compact` çıktısı).
    public static func strippingANSI(_ text: String) -> String {
        guard text.contains("\u{1B}"), let ansiPattern else { return text.trimmed }
        let range = NSRange(text.startIndex..., in: text)
        return ansiPattern.stringByReplacingMatches(in: text, range: range, withTemplate: "").trimmed
    }

    /// `limit` karakterden uzunsa baştan kesilir ve kaç karakter atıldığı yazılır.
    public static func clipped(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "\n… (\(text.count - limit) more characters)"
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
