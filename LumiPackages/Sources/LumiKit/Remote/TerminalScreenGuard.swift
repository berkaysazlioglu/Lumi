import Foundation

/// Uzaktan yazımın güvenlik kapısı (karar 215). Yerel chat her yazımdan hemen önce
/// ekranı okur; uzakta o ekran ağ gecikmesi kadar eskidir ve arada açılan bir izin
/// menüsünü Enter cevaplardı. Controller yazarken ne gördüğünü söyler, hub aynı
/// kuralı kendi canlı ekranına uygular; ikisi farklıysa hiçbir bayt yazılmaz.
public enum TerminalScreenGuard: Codable, Sendable, Equatable {
    case unknown
    /// Klavye ajanın mesaj kutusunda.
    case prompt
    /// Klavye başka bir ekranda.
    case blocked
    /// Numaralı menü açık; soru, açıklama ve seçenekleriyle.
    case menu(String)

    public static func read(_ screen: TerminalScreen, provider: AgentProvider?) -> Self {
        let isCodex = provider == .codex
        switch isCodex ? CodexScreen.promptLine(in: screen) : ClaudePromptScreen.promptLine(in: screen) {
        case .unknown: return .unknown
        case .empty, .draft: return .prompt
        case .blocked:
            guard let menu = isCodex ? CodexScreen.menu(in: screen) : TerminalScreenMenu.parse(screen.lines) else { return .blocked }
            return .menu(([menu.title, menu.context] + menu.options.map { "\($0.number).\($0.label)" }).joined(separator: "\n"))
        }
    }
}
