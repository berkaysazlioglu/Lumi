import LumiKit
import LumiState
import SwiftUI

/// Terminalin Claude hesabını görünür kılar (karar 190 — "iki hesap
/// karışmasın" kullanıcıya da görünsün).
///
/// En az bir yönetilen hesap varken: terminalin hesabı yeni terminallerin
/// hesabından FARKLIYSA kimlik ikonunun yanında göze batmayan bir kişi
/// glifi çizilir; her durumda tooltip (`.help`) hesabın e-postasını söyler.
/// Tek hesapta (yalnız System default) hiçbir şey çizilmez ve tooltip eklenmez.
struct TerminalAccountMarker: View {
    let configDirectory: String?
    var size: Theme.Typography.Size = .caption
    @Shell private var shell

    private var store: ClaudeAccountStore { shell.claudeAccounts }

    var body: some View {
        if let label = store.terminalAccountLabel(configDirectory: configDirectory),
           store.isTerminalAccountDifferent(configDirectory: configDirectory) {
            Image(systemName: "person.crop.circle")
                .font(Theme.Typography.ui(size, weight: .medium))
                .foregroundStyle(Theme.textMuted)
                .help("Claude account: \(label) — differs from the account for new terminals")
                .accessibilityLabel("Claude account \(label)")
        }
    }
}

extension View {
    /// Terminalin Claude hesabını tooltip olarak ekler (hesap ayrımı yokken no-op).
    func terminalAccountHelp(_ configDirectory: String?, store: ClaudeAccountStore) -> some View {
        modifier(TerminalAccountHelp(label: store.terminalAccountLabel(configDirectory: configDirectory)))
    }
}

private struct TerminalAccountHelp: ViewModifier {
    let label: String?

    func body(content: Content) -> some View {
        if let label {
            content.help("Claude account: \(label)")
        } else {
            content
        }
    }
}
