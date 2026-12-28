import Foundation

/// Claude Code'un izin modu (karar 211). Ham değerler hook gövdesinin ve
/// transkriptin `permission_mode` alanıdır.
public enum ClaudePermissionMode: String, Codable, Sendable, Equatable, CaseIterable {
    case manual = "default"
    case acceptEdits
    case plan
    case auto
    case bypassPermissions
    case dontAsk

    /// ⇧⇥'nin dolaştığı, her oturumda sunulabilen modlar.
    public static let switchable: [ClaudePermissionMode] = [.manual, .acceptEdits, .plan, .auto]

    public var displayName: String {
        switch self {
        case .manual: "Manual"
        case .acceptEdits: "Accept edits"
        case .plan: "Plan"
        case .auto: "Auto"
        case .bypassPermissions: "Bypass permissions"
        case .dontAsk: "Don't ask"
        }
    }

    /// TUI'nin alt satırındaki yazı (`⏵⏵ accept edits on`).
    private var footer: String {
        switch self {
        case .manual: "manual mode on"
        case .acceptEdits: "accept edits on"
        case .plan: "plan mode on"
        case .auto: "auto mode on"
        case .bypassPermissions: "bypass permissions on"
        case .dontAsk: "don't ask on"
        }
    }

    private static let footerSymbols: Set<Character> = ["⏸", "⏵"]
    private static let footerLines = 4

    /// Ekranın altındaki mod satırı; izin menüsü açıkken görünmez → `nil`.
    public static func onScreen(_ lines: [String]) -> ClaudePermissionMode? {
        for line in lines.reversed().lazy.map({ $0.trimmingCharacters(in: .whitespaces) })
            .filter({ !$0.isEmpty }).prefix(footerLines) {
            guard let first = line.first, footerSymbols.contains(first) else { continue }
            if let mode = allCases.first(where: { line.contains($0.footer) }) { return mode }
        }
        return nil
    }
}
