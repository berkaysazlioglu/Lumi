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
        return TerminalChatToolCall(
            id: id,
            name: displayName(name),
            label: label(name: name, fields: fields, filePath: filePath),
            filePath: filePath,
            detail: detail(fields: fields, filePath: filePath)
        )
    }

    /// Açılan satırda gösterilen tam girdi: dosya yolu, komut/desen/URL'nin
    /// tamamı; tanınan anahtar yoksa basit değerler `anahtar: değer` olarak.
    static func detail(fields: [String: Any], filePath: String?) -> String {
        if let filePath { return filePath }
        if let key = ClaudeContentBlockDecoding.primaryInputKeys.first(where: { fields[$0] is String }),
           let value = fields[key] as? String {
            return TerminalChatText.clipped(value, limit: maxDetailLength)
        }
        let lines = fields.keys.sorted().compactMap { key -> String? in
            switch fields[key] {
            case let value as String: return "\(key): \(value)"
            case let value as NSNumber: return "\(key): \(value)"
            default: return nil
            }
        }
        return TerminalChatText.clipped(lines.joined(separator: "\n"), limit: maxDetailLength)
    }

    /// `mcp__server__tool` → `tool`; yerleşik araçlar olduğu gibi.
    public static func displayName(_ name: String) -> String {
        guard name.hasPrefix(mcpPrefix) else { return name }
        let tool = name.components(separatedBy: "__").last ?? name
        return tool.isEmpty ? name : tool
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
        let key = ClaudeContentBlockDecoding.primaryInputKeys.first { fields[$0] is String }
        guard let key, let value = fields[key] as? String else { return "" }
        return shorten(firstLine(value))
    }

    /// Ardışık çağrıların başlığı: son çağrı + adım sayısı (1'den fazlaysa).
    public static func groupTitle(_ calls: [TerminalChatToolCall]) -> (name: String, label: String, steps: Int)? {
        guard let last = calls.last else { return nil }
        return (last.name, last.label, calls.count)
    }

    private static func firstLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func shorten(_ text: String) -> String {
        guard text.count > maxLabelLength else { return text }
        return String(text.prefix(maxLabelLength)) + "…"
    }
}
