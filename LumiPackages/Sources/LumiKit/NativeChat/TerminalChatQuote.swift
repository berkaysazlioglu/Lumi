import Foundation

/// Sıradaki mesajın cevap verdiği mesaj (karar 214).
public struct TerminalChatReply: Sendable, Equatable {
    public let entryID: String
    /// Kullanıcının kendi mesajı mı.
    public let isOwn: Bool
    /// Ajanın adı (`Claude`).
    public let agentName: String
    /// Tek satırlık düz alıntı.
    public let excerpt: String

    public init(entryID: String, isOwn: Bool, agentName: String, excerpt: String) {
        self.entryID = entryID
        self.isOwn = isOwn
        self.agentName = agentName
        self.excerpt = excerpt
    }
}

/// Mesaja giren alıntılar (karar 214) — saf. CLI'ların cevap / alıntı kavramı
/// yoktur: ajan bunu mesajın başındaki `> ` satırlarından okur (Orca biçimi).
public enum TerminalChatQuote {
    public static let excerptLimit = 500

    /// Her satırın başına `> `.
    public static func quoted(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines)
            .map { $0.isEmpty ? ">" : "> \($0)" }
            .joined(separator: "\n")
    }

    /// Markdown işaretleri ve satır sonları atılmış, kısaltılmış metin.
    public static func excerpt(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: .newlines)
            .map { plain($0) }
            .filter { !$0.isEmpty }
        let text = lines.joined(separator: " ")
        guard text.count > excerptLimit else { return text }
        return text.prefix(excerptLimit).trimmingCharacters(in: .whitespaces) + "…"
    }

    public static func message(_ text: String, replyingTo reply: TerminalChatReply) -> String {
        let title = reply.isOwn
            ? "Replying to my earlier message:"
            : "Replying to the earlier message from \(reply.agentName):"
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return quoted(title + "\n" + reply.excerpt) + (body.isEmpty ? "" : "\n\n" + body)
    }

    /// Satır başı işaretleri (`#`, `>`, `-`, `1.`, çit) ve vurgu işaretleri.
    private static func plain(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        guard !text.hasPrefix("```") else { return "" }
        if let marker = text.range(of: #"^(#{1,6}|>|[-*+]|\d+\.)\s+"#, options: .regularExpression) {
            text.removeSubrange(marker)
        }
        for mark in ["**", "__", "~~", "`"] { text = text.replacingOccurrences(of: mark, with: "") }
        // `[metin](adres)` → metin
        return text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
    }
}
