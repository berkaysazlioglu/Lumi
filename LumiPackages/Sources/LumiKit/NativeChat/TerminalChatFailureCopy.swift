import Foundation

/// Yarım kalan cevabın kutulu bildirimi (karar 214). Cümleler Orca'nındır ve
/// iki ajanda ortaktır; ajanın kendi sözü `Details` altında durur.
public enum TerminalChatFailureCopy {
    public enum Reason: Sendable, Equatable {
        /// Servis isteği almadı (429 dışı yoğunluk, 529).
        case overloaded
        case safetyStop
        /// `model` bilinmiyorsa "the selected model".
        case modelUnavailable(model: String?)
        case notSignedIn
        case contextFull
        case usageLimit(TerminalChatUsageLimit)
        /// Geri kalan her API hatası.
        case other
    }

    /// Cümlede alıntılanan ham metnin üst sınırı; aşan yalnız `Details`'tadır.
    private static let quotedDetailLimit = 200
    /// Güvenlik reddi cümlesinin ajan adından sonrası.
    private static let safetyStopTail = " stopped this response after a safety check. Review your request and send again."

    /// Kutu bir güvenlik reddi mi. Kutu nedenini taşımaz (kayıt biçimi
    /// değişmesin diye); burada kurulan cümlesinden tanınır.
    static func isSafetyStop(_ alert: TerminalChatAlert) -> Bool {
        alert.text.hasSuffix(safetyStopTail)
    }

    public static func alert(_ reason: Reason, agent: String, detail: String) -> TerminalChatAlert {
        let detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit: TerminalChatUsageLimit? = if case .usageLimit(let limit) = reason { limit } else { nil }
        let text = sentence(reason, agent: agent, detail: detail)
        return TerminalChatAlert(
            tone: limit == nil ? .error : .warning, text: text,
            details: detail.isEmpty || isQuoted(detail, in: text) ? nil : detail,
            usageLimit: limit
        )
    }

    private static func sentence(_ reason: Reason, agent: String, detail: String) -> String {
        switch reason {
        case .overloaded:
            return "\(agent) couldn't respond because the service is busy. Pick another model, or wait a little and send again."
        case .safetyStop:
            return agent + safetyStopTail
        case .modelUnavailable(let model):
            return "\(agent) couldn't use \(model ?? "the selected model"). Pick another model and send again."
        case .notSignedIn:
            return "\(agent) is not signed in."
        case .contextFull:
            return "Context is full."
        case .usageLimit(let limit):
            return "\(agent) hit its \(limit.name ?? "usage") limit."
        case .other:
            guard let quoted = quotable(detail) else {
                return detail.isEmpty
                    ? "\(agent) couldn't finish this response."
                    : "\(agent) couldn't finish this response. Open Details for more information."
            }
            return "\(agent) couldn't finish this response: \(quoted)."
        }
    }

    /// Tek satırlık kısa söz cümleye girer; sondaki nokta tekrarlanmaz.
    private static func quotable(_ detail: String) -> String? {
        guard !detail.isEmpty, detail.count <= quotedDetailLimit, !detail.contains(where: \.isNewline) else { return nil }
        let trimmed = detail.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isQuoted(_ detail: String, in sentence: String) -> Bool {
        quotable(detail).map(sentence.contains) ?? false
    }
}
