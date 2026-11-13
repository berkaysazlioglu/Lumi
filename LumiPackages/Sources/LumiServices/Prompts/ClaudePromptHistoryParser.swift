import Foundation
import LumiKit

/// `~/.claude/history.jsonl` ayrıştırıcısı (karar 152). Claude Code transcript'leri
/// bir süre sonra siler ama yazılan her prompt'u bu dosyada tutar — transcript'i
/// kalmamış oturumların prompt'ları yalnız buradan gelir (model bilgisi yoktur).
enum ClaudePromptHistoryParser {
    struct Entry: Equatable {
        let id: String
        let text: String
        let date: Date
        let project: String
        let sessionID: String?
    }

    /// `HarnessInjectedTurn`'deki yerleşiklere ek olarak history'de görülen,
    /// modele gitmeyen oturum komutları.
    private static let sessionCommands: Set<String> = [
        "branch", "buddy", "chrome", "rate-limit-options", "reload-plugins", "remote-control", "rename", "rewind",
    ]
    private static let pastePlaceholder = try! NSRegularExpression(
        pattern: #"\[Pasted text #(\d+)(?: \+\d+ lines)?\]"#
    )
    private static let commandName = try! NSRegularExpression(pattern: #"^/([A-Za-z][A-Za-z0-9_:-]*)$"#)

    /// `pasteCache`: yapıştırma içeriğini `contentHash`'ten çözer (yoksa `nil`).
    static func parse(_ data: Data, pasteCache: (String) -> String? = { _ in nil }) -> [Entry] {
        data.split(separator: 0x0A, omittingEmptySubsequences: true).compactMap { line in
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else {
                return nil
            }
            return entry(from: object, pasteCache: pasteCache)
        }
    }

    static func entry(from object: [String: Any], pasteCache: (String) -> String?) -> Entry? {
        guard let display = object["display"] as? String,
              let timestamp = (object["timestamp"] as? NSNumber)?.int64Value, timestamp > 0 else { return nil }
        let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSessionCommand(trimmed) else { return nil }
        let sessionID = (object["sessionId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let text = expandingPastes(in: trimmed, pasted: object["pastedContents"] as? [String: Any], cache: pasteCache)
        return Entry(
            id: PromptRecord.historyID(sessionID: sessionID, timestampMilliseconds: timestamp),
            text: String(text.prefix(PromptRecord.maxTextLength)),
            date: Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000),
            project: object["project"] as? String ?? "",
            sessionID: sessionID
        )
    }

    /// `/clear`, `/model opus` gibi modele gitmeyen komut satırı mı? Sürüklenen
    /// dosya yolu (`/Users/…`) ve skill çağrıları (`/figma-ui …`) prompt sayılır.
    static func isSessionCommand(_ display: String) -> Bool {
        let token = String(display.prefix { !$0.isWhitespace })
        let range = NSRange(token.startIndex..., in: token)
        guard let match = commandName.firstMatch(in: token, range: range),
              let nameRange = Range(match.range(at: 1), in: token) else { return false }
        let name = token[nameRange].lowercased()
        return HarnessInjectedTurn.isBuiltInCommand(name) || sessionCommands.contains(name)
    }

    /// `[Pasted text #1 +118 lines]` yer tutucularını içerikle değiştirir.
    /// İçerik eski kayıtlarda satırın içindedir, yenilerde paste cache'te; ikisi
    /// de yoksa yer tutucu olduğu gibi kalır.
    private static func expandingPastes(in display: String, pasted: [String: Any]?, cache: (String) -> String?) -> String {
        guard let pasted, !pasted.isEmpty else { return display }
        var result = display
        let matches = pastePlaceholder.matches(in: display, range: NSRange(display.startIndex..., in: display))
        for match in matches.reversed() {
            guard let whole = Range(match.range, in: result),
                  let number = Range(match.range(at: 1), in: display),
                  let item = pasted[String(display[number])] as? [String: Any] else { continue }
            let content = item["content"] as? String ?? (item["contentHash"] as? String).flatMap(cache)
            if let content, !content.isEmpty { result.replaceSubrange(whole, with: content) }
        }
        return result
    }
}
