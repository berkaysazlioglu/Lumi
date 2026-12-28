import Foundation

/// Claude Code'da mesajı gönderen tuş (karar 214). Kullanıcı `keybindings.json`'da
/// Enter'ı satır sonuna bağladıysa `\r` mesajı göndermez; bağlanan tuş, terminal
/// kipinden bağımsız CSI-u biçimiyle yazılır. Dosya yalnız okunur; Claude gibi
/// katı ayrıştırılır, anlaşılmayan dosyada Enter kalır.
public enum ClaudeSubmitKey {
    public static let enter = "\r"
    private static let action = "chat:submit"
    private static let contexts: Set<String> = ["Chat", "Global"]
    private static let modifiers: [String: Int] = [
        "shift": 1, "alt": 2, "opt": 2, "option": 2, "meta": 2, "ctrl": 4, "control": 4,
        "cmd": 8, "command": 8, "super": 8, "win": 8,
    ]
    private static let namedKeys = ["enter": 13, "return": 13, "tab": 9, "space": 32]
    private static let printable = 0x21 ... 0x7E

    public static func sequence(keybindings: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: keybindings) as? [String: Any],
              let blocks = root["bindings"] as? [[String: Any]] else { return enter }
        var actions: [(input: String, action: String?)] = [(enter, action)]
        for block in blocks {
            guard let bindings = block["bindings"] as? [String: Any] else { return enter }
            guard contexts.contains(block["context"] as? String ?? "") else { continue }
            for (chord, bound) in bindings.sorted(by: { $0.key < $1.key }) {
                guard let input = input(for: chord) else { continue }
                actions.removeAll { $0.input == input }
                actions.append((input, bound as? String))
            }
        }
        let submits = actions.filter { $0.action == action }.map(\.input)
        return submits.contains(enter) ? enter : submits.first ?? enter
    }

    private static func input(for chord: String) -> String? {
        var parts = chord.trimmingCharacters(in: .whitespaces).lowercased().split(separator: "+").map(String.init)
        guard let key = parts.popLast() else { return nil }
        let bits = parts.map { modifiers[$0] }
        guard !bits.contains(nil) else { return nil }
        let mask = bits.compactMap { $0 }.reduce(0, |)
        let scalar = key.unicodeScalars.count == 1 ? key.unicodeScalars.first.map { Int($0.value) } : nil
        guard let code = namedKeys[key] ?? scalar.flatMap({ printable.contains($0) ? $0 : nil }) else { return nil }
        // Değiştiricisiz tuş prompt'a yazılırdı.
        if mask == 0 { return code == namedKeys["enter"] ? enter : nil }
        return "\u{1B}[\(code);\(mask + 1)u"
    }
}

/// `configDirectory`: terminalin Claude hesabı; `nil` = kullanıcının varsayılanı.
public protocol ClaudeSubmitKeyReading: Sendable {
    func submitSequence(configDirectory: String?) async -> String
}
