import Foundation

/// Araç çağrısının chat'teki kısa hâli (karar 192, Claude desktop app'in soluk
/// `Read  1.png` satırı): dosya araçlarında dosya adı, Bash'te komut, arama
/// araçlarında desen; uzun argüman kısaltılır. Tam girdi (`detail`) ve çıktı
/// yalnız satır açılınca görünür (karar 196).
public enum TerminalChatToolSummary {
    /// Etiketin en fazla karakter sayısı (sonuna `…` eklenir).
    static let maxLabelLength = 80
    /// Açılan satırdaki tam girdinin üst sınırı.
    static let maxDetailLength = 4_000
    private static let mcpPrefix = "mcp__"
    private static let mcpSeparator = "__"
    /// Kullanıcıya soru soran araçlar — iki ajandaki adlarıyla.
    private static let questionTools: Set<String> = ["AskUserQuestion", "request_user_input"]

    private static let fileTools: Set<String> = [
        "Read", "Edit", "Write", "MultiEdit", "NotebookEdit", "NotebookRead",
    ]
    private static let fileKeys = ["file_path", "notebook_path"]

    /// Görselin özgün dosyası sayılabilecek uzantılar (`Read` bir PDF ya da
    /// notebook okuduğunda dosya görselin kendisi değildir).
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "heic",
    ]

    public static func call(id: String, name: String, input: Any?) -> TerminalChatToolCall {
        let fields = input as? [String: Any] ?? [:]
        let filePath = fileTools.contains(name)
            ? fileKeys.lazy.compactMap { fields[$0] as? String }.first
            : nil
        let server = serverName(name)
        return TerminalChatToolCall(
            id: id,
            name: displayName(name),
            label: label(name: name, fields: fields, filePath: filePath),
            filePath: filePath,
            detail: detail(name: name, fields: fields, filePath: filePath),
            category: .of(toolName: name, server: server),
            server: server,
            summary: name == "Bash" ? (fields["description"] as? String).flatMap(nonEmptyLine) : nil
        )
    }

    /// Çağrı kullanıcıya soru mu soruyor (kendi satırında durur).
    public static func isQuestion(_ call: TerminalChatToolCall) -> Bool {
        questionTools.contains(call.name)
    }

    /// Açılan satırda gösterilen tam girdi: dosya yolu, komut/desen/URL'nin
    /// tamamı; tanınan anahtar yoksa basit değerler `anahtar: değer` olarak.
    static func detail(name: String = "", fields: [String: Any], filePath: String?) -> String {
        if let filePath { return filePath }
        if questionTools.contains(name) { return questions(fields).joined(separator: "\n") }
        if let key = ClaudeContentBlockDecoding.primaryInputKeys.first(where: { fields[$0] is String }),
           let value = fields[key] as? String {
            return TerminalChatText.clipped(value, limit: maxDetailLength)
        }
        return TerminalChatText.clipped(scalarFields(fields).joined(separator: "\n"), limit: maxDetailLength)
    }

    private static func scalarFields(_ fields: [String: Any]) -> [String] {
        fields.keys.sorted().compactMap { key in
            switch fields[key] {
            case let value as String: "\(key): \(value)"
            case let value as NSNumber: "\(key): \(value)"
            default: nil
            }
        }
    }

    private static func questions(_ fields: [String: Any]) -> [String] {
        (fields["questions"] as? [[String: Any]] ?? []).compactMap { $0["question"] as? String }
    }

    /// `mcp__server__tool` → `tool`; yerleşik araçlar olduğu gibi.
    public static func displayName(_ name: String) -> String {
        guard name.hasPrefix(mcpPrefix) else { return name }
        let tool = name.components(separatedBy: mcpSeparator).last ?? name
        return tool.isEmpty ? name : tool
    }

    /// `mcp__linear__list_issues` → `linear`; yerleşik araçta `nil`.
    public static func serverName(_ name: String) -> String? {
        guard name.hasPrefix(mcpPrefix) else { return nil }
        let parts = name.dropFirst(mcpPrefix.count).components(separatedBy: mcpSeparator)
        guard parts.count > 1, let server = parts.first, !server.isEmpty else { return nil }
        return server
    }

    /// Dosya yolu görselin kendisi mi (uzantıya göre).
    public static func isImagePath(_ path: String) -> Bool {
        imageExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    static func label(name: String, fields: [String: Any], filePath: String?) -> String {
        if let filePath { return shorten((filePath as NSString).lastPathComponent) }
        if name == "Bash", let command = fields["command"] as? String {
            return shorten(firstLine(command))
        }
        if questionTools.contains(name) { return shorten(firstLine(questions(fields).first ?? "")) }
        let key = ClaudeContentBlockDecoding.primaryInputKeys.first { fields[$0] is String }
        guard let key, let value = fields[key] as? String else {
            return shorten(firstLine(scalarFields(fields).joined(separator: ", ")))
        }
        return shorten(firstLine(value))
    }

    private static func firstLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func nonEmptyLine(_ text: String) -> String? {
        let line = firstLine(text)
        return line.isEmpty ? nil : line
    }

    private static func shorten(_ text: String) -> String {
        guard text.count > maxLabelLength else { return text }
        return String(text.prefix(maxLabelLength)) + "…"
    }
}
