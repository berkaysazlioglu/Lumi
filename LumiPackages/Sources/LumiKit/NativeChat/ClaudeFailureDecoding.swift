import Foundation

/// Claude'un cevap yerine yazdığı hata kaydı (`isApiErrorMessage`, model
/// `<synthetic>`) → kutulu bildirim + başarısız tur (karar 214).
enum ClaudeFailureDecoding {
    private static let agent = "Claude"
    private static let errorPrefix = "API Error: "
    private static let syntheticModel = "<synthetic>"
    /// Resume onarımının yazdığı boş cevap — konuşma değildir.
    private static let noResponseText = "No response requested."
    private static let overloadedStatus = 529
    private static let notFoundStatus = 404

    static func isFailure(_ record: [String: Any]) -> Bool {
        record["isApiErrorMessage"] as? Bool == true
    }

    static func isSyntheticFiller(model: String?, text: String) -> Bool {
        model == syntheticModel && text == noResponseText
    }

    static func parts(_ record: [String: Any], text: String, at date: Date?) -> [TerminalTranscriptRecord.Part] {
        let detail = text.hasPrefix(errorPrefix) ? String(text.dropFirst(errorPrefix.count)) : text
        let alert = TerminalChatFailureCopy.alert(reason(record, text: detail, at: date), agent: agent, detail: detail)
        return [.alert(alert), .turn(.ended(outcome: .failed, durationMs: nil))]
    }

    private static func reason(_ record: [String: Any], text: String, at date: Date?) -> TerminalChatFailureCopy.Reason {
        let error = record["error"] as? String
        let status = record["apiErrorStatus"] as? Int
        let lowered = text.lowercased()
        if let limit = ClaudeUsageLimitLine.parse(text, now: date) { return .usageLimit(limit) }
        if error == "authentication_failed" || lowered.contains("please run /login") { return .notSignedIn }
        if error == "overloaded" || status == overloadedStatus || lowered.contains("overloaded") { return .overloaded }
        if lowered.hasPrefix("prompt is too long") { return .contextFull }
        if lowered.contains("safeguards") || lowered.contains("usage policy") { return .safetyStop }
        if error == "model_not_found" || (status == notFoundStatus && lowered.contains("model")) {
            return .modelUnavailable(model: nil)
        }
        return .other
    }
}
