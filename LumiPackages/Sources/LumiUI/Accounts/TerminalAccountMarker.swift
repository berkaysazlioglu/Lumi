import LumiKit
import LumiState
import SwiftUI

/// Terminalin Claude hesabı (karar 190 görünürlük, karar 191 değiştirme).
///
/// En az bir yönetilen hesap varken:
/// - Lumi'nin doğrudan açtığı Claude terminalinde **hesap kontrolü**: kişi
///   glifi (terminalin hesabı yeni terminallerinkinden farklıysa vurgulu,
///   aynıysa soluk), tıklanınca o terminalin hesabını değiştiren menü.
/// - Diğer terminallerde (Bash, Codex, elle başlatılmış / özel model claude'u)
///   yalnız hesap farklıysa pasif glif — ortamları Lumi'nin değildir.
/// Tek hesapta (yalnız System default) hiçbir şey çizilmez.
struct TerminalAccountMarker: View {
    let meta: TerminalMeta
    var size: Theme.Typography.Size = .caption
    @Shell private var shell
    @State private var isOpen = false

    private var store: ClaudeAccountStore { shell.claudeAccounts }
    private var isDifferent: Bool { store.isTerminalAccountDifferent(configDirectory: meta.claudeConfigDir) }

    var body: some View {
        if let label = store.terminalAccountLabel(configDirectory: meta.claudeConfigDir) {
            if store.canSwitchAccount(of: meta) {
                control(label: label)
            } else if isDifferent {
                Image(systemName: "person.crop.circle")
                    .font(Theme.Typography.ui(size, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
                    .help("Claude account: \(label) — differs from the account for new terminals")
                    .accessibilityLabel("Claude account \(label)")
            }
        }
    }

    private func control(label: String) -> some View {
        IconButton(
            systemName: isDifferent ? "person.crop.circle.fill" : "person.crop.circle",
            label: "Claude account: \(label)",
            size: size,
            role: .toggle,
            isActive: isOpen || isDifferent
        ) { isOpen.toggle() }
            .help(isDifferent
                ? "Claude account: \(label) — differs from the account for new terminals"
                : "Claude account: \(label)")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                PopoverMenu(
                    items: TerminalAccountMenu.items(for: meta, shell: shell, dismiss: { isOpen = false }),
                    dismiss: { isOpen = false },
                    width: nil
                )
            }
    }
}

/// Terminal hesabı menüsü — kart header'ı ve Projects ajan satırı aynı
/// satırları çizer (karar 191).
@MainActor
enum TerminalAccountMenu {
    static func items(for meta: TerminalMeta, shell: ShellContext, dismiss: @escaping () -> Void) -> [PopoverMenu.Item] {
        let store = shell.claudeAccounts
        let current = store.terminalSelection(of: meta)
        let choices: [ClaudeAccountSelection] = [.systemDefault] + store.accounts.map { .account($0.id) }
        var items: [PopoverMenu.Item] = [.section("This terminal's Claude account")]
        for choice in choices {
            let reason = store.switchUnavailableReason(choice)
            items.append(.toggle(store.label(for: choice), isOn: choice == current, isEnabled: reason == nil) {
                dismiss()
                shell.requestTerminalAccountSwitch(meta.id, to: choice)
            })
            if let reason, choice != current { items.append(.note(reason)) }
        }
        items += [
            .note("Claude restarts in the same conversation."),
            .divider,
            .action("Manage Accounts…", icon: "gearshape") {
                dismiss()
                shell.dialogs.openSettings(tab: SettingsTab.accounts.rawValue)
            },
        ]
        return items
    }
}

extension ShellContext {
    /// Karar 191: terminalin hesabını değiştirir. Turn sürüyorsa ya da karar
    /// bekliyorsa (yeniden başlatma onu keser) önce onay sorulur.
    func requestTerminalAccountSwitch(_ id: TerminalID, to selection: ClaudeAccountSelection) {
        guard let meta = terminals.liveMeta(id), claudeAccounts.terminalSelection(of: meta) != selection else { return }
        guard terminals.isBusyForRestart(id) else {
            Task { await claudeAccounts.switchTerminal(id, to: selection, in: terminals) }
            return
        }
        dialogs.present(.switchTerminalAccount(SwitchTerminalAccountDialogState(
            terminalID: id, terminalTitle: meta.displayTitle,
            target: selection, targetLabel: claudeAccounts.label(for: selection)
        )))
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
