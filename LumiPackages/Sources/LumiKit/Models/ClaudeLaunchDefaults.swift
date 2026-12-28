/// Claude Code'un `--effort` seviyeleri (karar 208). Değerler CLI'ın kabul
/// ettikleridir; tanımadığı değerde claude uyarıp kendi varsayılanına düşer.
public enum ClaudeEffortLevel: String, Codable, Sendable, Equatable, CaseIterable {
    // Sıra seçicilerin sırasıdır.
    case low
    case medium
    case high
    case xhigh
    case max

    public var displayName: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "XHigh"
        case .max: "Max"
        }
    }

    private static let announcement = "Set effort level to "

    /// `/effort` çıktısı: `Set effort level to high (saved as your default…)` →
    /// `high`. Tanınmayan seviye (`auto`) `nil`.
    public static func announced(in text: String) -> ClaudeEffortLevel? {
        guard let start = text.range(of: announcement) else { return nil }
        return ClaudeEffortLevel(rawValue: text[start.upperBound...].prefix(while: \.isLetter).lowercased())
    }
}

/// Yeni Claude terminallerinin varsayılan modeli ve effort'u (karar 208).
///
/// `nil` alan "seçilmedi" demektir: bayrak eklenmez, Claude Code kendi
/// varsayılanıyla açılır (bugünkü davranış). Komut aynı bayrağı zaten
/// taşıyorsa (New Claude ▸ Fable → `--model fable`) o kazanır.
public struct ClaudeLaunchDefaults: Sendable, Equatable {
    public var model: ClaudeModelAlias?
    public var effort: ClaudeEffortLevel?

    public static let none = ClaudeLaunchDefaults()

    public init(model: ClaudeModelAlias? = nil, effort: ClaudeEffortLevel? = nil) {
        self.model = model
        self.effort = effort
    }

    /// Komuta eklenecek bayraklar, her biri önünde boşlukla; komutta zaten
    /// olan bayrak (`--model x` ya da `--model=x`) tekrarlanmaz.
    public func flagsSuffix(for command: String) -> String {
        let tokens = command.split(whereSeparator: \.isWhitespace).map(String.init)
        var suffix = ""
        if let model, !Self.contains("--model", in: tokens) {
            suffix += " --model \(model.rawValue)"
        }
        if let effort, !Self.contains("--effort", in: tokens) {
            suffix += " --effort \(effort.rawValue)"
        }
        return suffix
    }

    private static func contains(_ flag: String, in tokens: [String]) -> Bool {
        tokens.contains { $0 == flag || $0.hasPrefix(flag + "=") }
    }
}
