import Foundation
import LumiKit

/// `config.json` → `chat` bölümü (karar 214). Eksik ya da tanınmayan değer
/// varsayılana düşer; ölçüler aralığa çekilir.
enum ChatPreferencesCodec {
    static func decode(_ dict: [String: Any]?) -> TerminalChatPreferences {
        var chat = TerminalChatPreferences()
        guard let dict else { return chat }
        func bool(_ key: String, _ path: WritableKeyPath<TerminalChatPreferences, Bool>) {
            if let value = JSONValue.bool(dict[key]) { chat[keyPath: path] = value }
        }
        bool("opensCodexByDefault", \.opensCodexByDefault)
        bool("queuesFollowUps", \.queuesFollowUps)
        bool("scrollsToLatestOnSend", \.scrollsToLatestOnSend)
        bool("marksNewMessages", \.marksNewMessages)
        bool("showsTurnFileChanges", \.showsTurnFileChanges)
        if let value = JSONValue.int(dict["textSize"]) { chat.textSize = value }
        if let value = JSONValue.int(dict["codeSize"]) { chat.codeSize = value }
        if let value = JSONValue.double(dict["lineHeight"]) { chat.lineHeight = value }
        if let value = (dict["width"] as? String).flatMap(TerminalChatPreferences.Width.init(rawValue:)) {
            chat.width = value
        }
        if let value = (dict["sendShortcut"] as? String).flatMap(TerminalChatPreferences.SendShortcut.init(rawValue:)) {
            chat.sendShortcut = value
        }
        return chat.normalized()
    }

    static func overlay(_ chat: TerminalChatPreferences) -> [String: Any] {
        [
            "opensCodexByDefault": chat.opensCodexByDefault,
            "textSize": chat.textSize,
            "codeSize": chat.codeSize,
            // `Double` dosyaya 1.6000000000000001 olarak yazılırdı.
            "lineHeight": NSDecimalNumber(string: String(chat.lineHeight)),
            "width": chat.width.rawValue,
            "sendShortcut": chat.sendShortcut.rawValue,
            "queuesFollowUps": chat.queuesFollowUps,
            "scrollsToLatestOnSend": chat.scrollsToLatestOnSend,
            "marksNewMessages": chat.marksNewMessages,
            "showsTurnFileChanges": chat.showsTurnFileChanges,
        ]
    }
}
