import Foundation

/// Chat composer'ının `/` menüsündeki komut (karar 196): Claude Code'un
/// yerleşik komutu ya da oturumun bildirdiği skill / özel komut.
public struct TerminalChatSlashCommand: Sendable, Equatable, Identifiable {
    /// Komutun sonucu nerede görünür.
    public enum Surface: Sendable, Equatable {
        /// Transkripte düşer — chat'te okunur.
        case chat
        /// Claude'un TUI'sinde bir ekran/seçici açar — terminalde sürdürülür.
        case terminal
    }

    /// Baştaki `/` olmadan (`compact`, `figma:figma-use`).
    public let name: String
    public let summary: String
    /// Argüman ipucu: `<name>` zorunlu, `[instructions]` isteğe bağlı; `nil` = argümansız.
    public let argumentHint: String?
    public let surface: Surface
    public let isSkill: Bool

    public init(
        name: String,
        summary: String,
        argumentHint: String? = nil,
        surface: Surface = .chat,
        isSkill: Bool = false
    ) {
        self.name = name
        self.summary = summary
        self.argumentHint = argumentHint
        self.surface = surface
        self.isSkill = isSkill
    }

    public var id: String { name }
    /// Argümansız gönderilemez (`/add-dir <path>`).
    public var requiresArgument: Bool { argumentHint?.hasPrefix("<") == true }
    /// Kullanıcının yazdığı biçim: `/compact`.
    public var typed: String { "/" + name }
}

/// `/` menüsünün kataloğu ve eşleştirmesi — saf.
public enum TerminalChatSlashCommands {
    public static let compactName = "compact"
    /// Yan soru (karar 211): cevabı transkripte yazılmaz, chat kendi panelinde gösterir.
    public static let sideQuestionName = "btw"
    /// Argümansız çağrıldığında TUI'de seçici açan komutlar.
    private static let pickerWithoutArguments: Set<String> = ["model", "effort"]

    /// Claude Code'un chat'ten anlamlı çalışan yerleşik komutları. Sonucu
    /// transkripte düşenler `chat`, TUI ekranı açanlar `terminal` yüzeyindedir.
    public static let builtIn: [TerminalChatSlashCommand] = [
        .init(name: "compact", summary: "Summarize the conversation to free up context", argumentHint: "[instructions]"),
        .init(name: "clear", summary: "Start a new conversation"),
        .init(name: sideQuestionName, summary: "Ask a side question without adding to the conversation", argumentHint: "[question]"),
        .init(name: "model", summary: "Switch the model", argumentHint: "[name]"),
        .init(name: "effort", summary: "Set how much effort Claude puts into replies", argumentHint: "[level]"),
        .init(name: "context", summary: "Show what is using the context window"),
        .init(name: "cost", summary: "Show token usage and cost for this session"),
        .init(name: "init", summary: "Create a CLAUDE.md for this project"),
        .init(name: "review", summary: "Review a pull request", argumentHint: "[pr]"),
        .init(name: "security-review", summary: "Review pending changes for security issues"),
        .init(name: "add-dir", summary: "Add a working directory", argumentHint: "<path>"),
        .init(name: "usage", summary: "Show plan usage limits", surface: .terminal),
        .init(name: "status", summary: "Show version, account and connectivity", surface: .terminal),
        .init(name: "config", summary: "Open Claude Code settings", surface: .terminal),
        .init(name: "resume", summary: "Resume another conversation", surface: .terminal),
        .init(name: "rewind", summary: "Restore the conversation or code to an earlier point", surface: .terminal),
        .init(name: "memory", summary: "Edit memory files", surface: .terminal),
        .init(name: "permissions", summary: "Manage tool permission rules", surface: .terminal),
        .init(name: "mcp", summary: "Manage MCP servers", surface: .terminal),
        .init(name: "agents", summary: "Manage subagents", surface: .terminal),
        .init(name: "hooks", summary: "Manage hooks", surface: .terminal),
        .init(name: "plugin", summary: "Manage plugins", surface: .terminal),
        .init(name: "export", summary: "Export the conversation", surface: .terminal),
        .init(name: "doctor", summary: "Check the Claude Code installation", surface: .terminal),
        .init(name: "help", summary: "Show help", surface: .terminal),
    ]

    /// Menünün tamamı: yerleşikler + oturumun skill'leri (aynı adlı skill yerleşiği ezmez).
    public static func catalog(skills: [TerminalChatSkill]) -> [TerminalChatSlashCommand] {
        let builtInNames = Set(builtIn.map(\.name))
        let extras = skills.filter { !builtInNames.contains($0.name) }.map {
            TerminalChatSlashCommand(name: $0.name, summary: $0.summary, isSkill: true)
        }
        return builtIn + extras
    }

    /// Taslak bir komut adı yazımıysa (`/`, `/co`) eşleşen komutlar; değilse
    /// `nil` (menü kapalı). Ad yazımı ilk boşlukta biter. Sıra: adı sorguyla
    /// başlayanlar, sonra adında (plugin önekinden sonra dahil) geçenler.
    public static func matches(draft: String, in catalog: [TerminalChatSlashCommand]) -> [TerminalChatSlashCommand]? {
        guard draft.hasPrefix("/"), !draft.contains(where: \.isWhitespace) else { return nil }
        let query = draft.dropFirst().lowercased()
        guard !query.isEmpty else { return catalog }
        let prefixed = catalog.filter { $0.name.lowercased().hasPrefix(query) }
        let contained = catalog.filter {
            let name = $0.name.lowercased()
            return !name.hasPrefix(query) && name.contains(query)
        }
        return prefixed + contained
    }

    /// Gönderilen metin bir slash komutuysa adı ve argümanı.
    public static func parse(_ text: String) -> (name: String, args: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), trimmed.count > 1 else { return nil }
        let body = trimmed.dropFirst()
        let name = body.prefix { !$0.isWhitespace }
        guard !name.isEmpty else { return nil }
        let args = body.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(name), args)
    }

    /// Bu metin gönderilince Claude'un TUI'sinde bir ekran açılır mı — chat
    /// onu gösteremez, görünüm terminale döner.
    public static func opensTerminalScreen(_ text: String) -> Bool {
        guard let command = parse(text) else { return false }
        let name = command.name.lowercased()
        // Chat'in kendi paneli açılamadıysa yan soru TUI'nin panelinde cevaplanır.
        if name == sideQuestionName { return true }
        if pickerWithoutArguments.contains(name) { return command.args.isEmpty }
        return builtIn.first { $0.name == name }?.surface == .terminal
    }
}
