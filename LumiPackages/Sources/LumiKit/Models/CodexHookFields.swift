import Foundation

/// Codex `request_user_input_async` cevabındaki tek öğe: hangi çağrının kaçıncı
/// sorusu cevaplandı (karar 189).
public struct CodexAsyncQuestionReply: Codable, Sendable, Equatable, Hashable {
    public let callID: String
    public let index: Int

    public init(callID: String, index: Int) {
        self.callID = callID
        self.index = index
    }
}

/// Codex hook gövdesinden durum için çıkarılan alanlar (karar 189; Orca
/// `codex-async-questions.ts` / `codex-async-question-input.ts` portu).
///
/// Codex turn ortasında engellemeyen bir soru sorar (`request_user_input_async`):
/// durumu `working` kalır, her cevap `UserPromptSubmit` olarak
/// `<send_user_message_question_reply>[…]</send_user_message_question_reply>`
/// zarfında gelir. Bunu yalnız hook'lar gösterir.
public enum CodexHookFields {
    public static let asyncQuestionTool = "request_user_input_async"
    private static let replyOpen = "<send_user_message_question_reply>"
    private static let replyClose = "</send_user_message_question_reply>"

    /// Codex'in varsayılan `chat.skip_question` tuşu (Ctrl+]) — klasik, kitty ve
    /// modifyOtherKeys biçimleri. Yeniden eşlenmiş tuş görülmez.
    private static let skipQuestionInputs: Set<Data> = [
        Data([0x1D]),
        Data("\u{1B}[93;5u".utf8),
        Data("\u{1B}[93;5:1u".utf8),
        Data("\u{1B}[27;5;93~".utf8),
    ]

    public static func isSkipQuestionInput(_ data: Data) -> Bool {
        skipQuestionInputs.contains(data)
    }

    /// Zarf değilse `nil`; zarfsa tanınan cevap öğeleri (boş olabilir).
    public static func asyncQuestionReplies(prompt: String?) -> [CodexAsyncQuestionReply]? {
        guard let body = prompt?.trimmingCharacters(in: .whitespacesAndNewlines),
              body.hasPrefix(replyOpen), body.hasSuffix(replyClose),
              body.count >= replyOpen.count + replyClose.count else { return nil }
        let inner = body.dropFirst(replyOpen.count).dropLast(replyClose.count)
        guard let items = parseJSON(String(inner)) as? [Any] else { return [] }
        return items.compactMap(replyItem)
    }

    /// `request_user_input_async` girdisindeki başlıklı soru sayısı; soru yoksa `nil`.
    public static func asyncQuestionCount(toolName: String?, toolInput: Any?) -> Int? {
        guard toolName == asyncQuestionTool,
              let input = toolInput as? [String: Any],
              let questions = input["questions"] as? [Any] else { return nil }
        let count = questions.filter { ($0 as? [String: Any])?["title"] is String }.count
        return count > 0 ? count : nil
    }

    /// Her öğe `{answer, question, questionItemId: '["request_user_input_async", callId, index]'}`.
    private static func replyItem(_ item: Any) -> CodexAsyncQuestionReply? {
        guard let raw = (item as? [String: Any])?["questionItemId"] as? String,
              let id = parseJSON(raw) as? [Any], id.count >= 3,
              id[0] as? String == asyncQuestionTool,
              let callID = id[1] as? String,
              let number = id[2] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return CodexAsyncQuestionReply(callID: callID, index: number.intValue)
    }

    private static func parseJSON(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }
}
