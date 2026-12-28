import Foundation

/// MB'larca olabilen metinlerin (çıktı, gömülü verili betik) kırpılması:
/// karakter sayımı ve ANSI ayıklama yalnız başında yapılır.
enum CodexText {
    private static let headLength = 16 * 1_024

    static func clipped(_ text: String, limit: Int) -> String {
        let length = (text as NSString).length
        guard length > headLength else { return TerminalChatText.clipped(text, limit: limit) }
        return String(head(of: text).prefix(limit)) + "\n… (\(length - limit) more characters)"
    }

    /// Metnin başı. JSON'dan gelen metin `NSString` köprüsüdür: uzunluğu ve
    /// dilimi oradan alınır, Swift görünümleri onda karakter karakter ilerler.
    static func head(of text: String, length: Int = headLength) -> String {
        let bridged = text as NSString
        guard bridged.length > length else { return text }
        return bridged.substring(to: bridged.rangeOfComposedCharacterSequence(at: length).location)
    }

    static func output(_ text: String?) -> String {
        guard let text else { return "" }
        let limit = TerminalTranscriptRecordDecoder.toolOutputLimit
        guard (text as NSString).length > headLength else {
            return TerminalChatText.clipped(TerminalChatText.strippingANSI(text), limit: limit)
        }
        return TerminalChatText.strippingANSI(clipped(text, limit: limit))
    }

    static func detail(_ text: String) -> String {
        clipped(text, limit: TerminalChatToolSummary.maxDetailLength)
    }
}

/// Kullanıcı mesajının gösterilen metni ve ajanın yapısal metinleri.
enum CodexMessageText {
    private static let replyTag = "send_user_message_question_reply"
    private static let delegationTag = "realtime_delegation"

    /// Codex'in konuşmaya kendi eklediği user rollü metinler (yalnız başta).
    private static let injectedPrefixes = [
        "<environment_context>", "<user_instructions>", "<permissions instructions>", "<collaboration_mode>",
        "<skill>", "<turn_aborted>", "<subagent_notification>", "<INSTRUCTIONS>", "# AGENTS.md instructions",
    ]

    /// `nil` = kullanıcının yazmadığı metin.
    static func display(userText text: String) -> String? {
        let head = text.drop(while: \.isWhitespace)
        guard !head.isEmpty else { return nil }
        if injectedPrefixes.contains(where: head.hasPrefix) { return nil }
        if head.hasPrefix("<\(replyTag)>") { return questionReply(text) ?? text }
        // Sesli oturumda söylenen: yalnız kullanıcının cümlesi.
        if head.hasPrefix("<\(delegationTag)>") { return content(of: "input", in: text) ?? text }
        return text
    }

    /// Soruya TUI'dan verilen cevap: `> soru`, altında cevap.
    private static func questionReply(_ text: String) -> String? {
        guard let json = content(of: replyTag, in: text),
              let replies = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return nil }
        let blocks = replies.compactMap(Answer.init).map { answer in
            guard let question = answer.question else { return answer.text }
            return question.split(separator: "\n").map { "> \($0)" }.joined(separator: "\n") + "\n\n" + answer.text
        }
        return blocks.isEmpty ? nil : blocks.joined(separator: "\n\n")
    }

    /// Bir soru ve kullanıcının cevabı. Notu seçeneğin altına, serbest cevap
    /// tek başına yazılır.
    struct Answer {
        let question: String?
        let text: String

        private static let custom = "None of the above"
        private static let noteMark = "user_note: "

        init?(_ reply: [String: Any]) {
            let raw = reply["answer"] as? String ?? (reply["answer"] as? [String])?.joined(separator: "\n")
            guard let raw, !raw.isEmpty else { return nil }
            let lines = raw.components(separatedBy: "\n")
            let kept = lines[0] == Self.custom && lines.count > 1 ? Array(lines.dropFirst()) : lines
            text = kept.map { $0.hasPrefix(Self.noteMark) ? String($0.dropFirst(Self.noteMark.count)) : $0 }
                .joined(separator: "\n")
            // Sorunun son satırı seçilen seçeneğin açıklamasıdır.
            var asked = (reply["question"] as? String ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }
            if asked.count > 1, asked.last?.hasPrefix(lines[0] + ": ") == true { asked.removeLast() }
            question = asked.isEmpty ? nil : asked.joined(separator: "\n")
        }
    }

    private static func content(of tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"),
              let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else { return nil }
        let inner = text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return inner.isEmpty ? nil : inner
    }

    /// `/review` sonucu: genel değerlendirme + bulgular.
    static func review(_ output: [String: Any]) -> String? {
        let findings = (output["findings"] as? [[String: Any]] ?? []).compactMap { finding -> String? in
            guard let title = finding["title"] as? String else { return nil }
            let location = finding["code_location"] as? [String: Any]
            let line = (location?["line_range"] as? [String: Any])?["start"] as? Int
            let place = (location?["absolute_file_path"] as? String).map { path in
                " — `\(path)\(line.map { ":\($0)" } ?? "")`"
            }
            let body = (finding["body"] as? String).map { "\n  " + $0.replacingOccurrences(of: "\n", with: "\n  ") }
            return "- **\(title)**\(place ?? "")\(body ?? "")"
        }
        let explanation = (output["overall_explanation"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let parts = [explanation].compactMap(\.self) + (findings.isEmpty ? [] : [findings.joined(separator: "\n")])
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// Alt ajanın teslim raporu: `Message Type: …\n…\nPayload:\n<metin>`.
    static func finalAnswer(_ text: String) -> String? {
        guard text.hasPrefix("Message Type: FINAL_ANSWER"), let payload = text.range(of: "\nPayload:\n") else { return nil }
        let report = text[payload.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return report.isEmpty ? nil : report
    }
}
