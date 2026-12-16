import LumiKit
import LumiState
import SwiftUI

/// Settings ▸ Accounts (karar 56, karar 190 ile): Claude hesaplarını ekle,
/// yeniden doğrula, sil ve yeni terminallerin hesabını seç.
///
/// Hesap eklemek ZORUNLU değildir — Lumi hiç hesap eklenmemişken kullanıcının
/// kendi `~/.claude` oturumuyla ("System default") çalışır.
struct AccountsSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .accounts

    @Shell private var shell

    init() {}

    private var store: ClaudeAccountStore { shell.claudeAccounts }

    var body: some View {
        SettingsPage(
            tab: Self.tab,
            description: "Switch between Claude and Codex logins without signing in again."
        ) {
            SettingsSection(title: "Claude", icon: "person.crop.circle") {
                InfoCard(
                    "Optional. Each account signs in inside its own folder and its login never leaves it; "
                        + "your own Claude login is not touched. Settings, plugins and chat history are shared. "
                        + ClaudeAccountText.selectionNotice
                )
                .padding(.bottom, Theme.Spacing.xxl)
                cliWarning
                environmentWarning
                addRow
                    .padding(.bottom, Theme.Spacing.lg)
                accountList
            }
            CodexAccountsSettingsSection()
        }
        .task { await store.load() }
    }

    /// Ortamdaki bir auth değişkeni switch'i etkisiz kılıyorsa sebebini
    /// söyle (karar 56): CLI o değişkeni gördüğünde Keychain'e hiç bakmaz.
    @ViewBuilder
    private var environmentWarning: some View {
        let keys = ClaudeAuthEnvironment.conflicts()
        if !keys.isEmpty {
            let isSingle = keys.count == 1
            InfoCard(
                "\(keys.joined(separator: ", ")) \(isSingle ? "is" : "are") set in Lumi's environment. "
                    + "The Claude CLI prefers \(isSingle ? "it" : "them") over the account you pick here, "
                    + "so switching has no effect until you unset \(isSingle ? "it" : "them"). The same "
                    + "applies to values exported from your shell profile, which Lumi cannot see."
            )
            .padding(.bottom, Theme.Spacing.lg)
        }
    }

    /// Kurulu Claude Code hesap ayrımını desteklemiyorsa (karar 190).
    @ViewBuilder
    private var cliWarning: some View {
        if let issue = store.cliIssue {
            InfoCard(issue)
                .padding(.bottom, Theme.Spacing.lg)
        }
    }

    // MARK: - Ekleme

    private var addRow: some View {
        HStack(spacing: Theme.Spacing.md) {
            LumiBrowseButton(icon: "plus", label: "Add Account") {
                Task { await store.addAccount() }
            }
            .settingsEnabled(!store.isBusy)
            if store.isSigningIn {
                LumiSpinner()
                Text("Finish the sign-in in your browser…")
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.textMuted)
                // Cancel yeniden doğrulamada da görünür: tarayıcı akışı yarıda
                // kalırsa `isBusy` login timeout'u dolana kadar bütün satırları
                // kilitli tutuyor, kullanıcı hesap değiştiremiyordu.
                LumiBrowseButton(icon: "xmark", label: "Cancel") {
                    Task { await store.cancelPendingLogin() }
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Liste

    private var accountList: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            ClaudeAccountRow(
                title: ClaudeAccountText.systemDefaultTitle,
                subtitle: store.systemDefaultEmail ?? ClaudeAccountText.systemDefaultSubtitle,
                isActive: store.isActive(.systemDefault),
                isWorking: store.activity == .switching(to: .systemDefault),
                isDisabled: store.isBusy
            ) {
                Task { await store.select(.systemDefault) }
            }
            ForEach(store.accounts) { account in
                row(for: account)
            }
        }
    }

    private func row(for account: ClaudeAccount) -> some View {
        let status = store.status(of: account)
        return ClaudeAccountRow(
            title: account.email,
            subtitle: ClaudeAccountText.subtitle(for: account),
            isActive: store.isActive(.account(account.id)),
            isWorking: isWorking(account),
            isDisabled: store.isBusy,
            statusText: ClaudeAccountText.statusText(status),
            isSelectable: status == .ready,
            action: { Task { await store.select(.account(account.id)) } },
            trailing: {
                HStack(spacing: Theme.Spacing.xs) {
                    IconButton(systemName: "arrow.clockwise", label: "Re-authenticate") {
                        Task { await store.reauthenticate(account) }
                    }
                    IconButton(systemName: "trash", label: "Remove", role: .destructive) {
                        // Geri alınamaz: onay dialogundan geçer (karar 56).
                        shell.dialogs.present(.removeClaudeAccount(
                            RemoveClaudeAccountDialogState(
                                account: account,
                                isActive: store.isActive(.account(account.id)),
                                runningTerminalCount: store.runningTerminalCount(
                                    of: account, in: shell.terminals.terminals
                                )
                            )
                        ))
                    }
                }
                // IconButton pasif hâlini kendisi soluklaştırır (Theme.Interaction).
                .disabled(store.isBusy)
            }
        )
    }

    private func isWorking(_ account: ClaudeAccount) -> Bool {
        switch store.activity {
        case .switching(to: .account(account.id)),
             .reauthenticating(accountID: account.id),
             .removing(accountID: account.id):
            return true
        default:
            return false
        }
    }

}

#if DEBUG
#Preview("Accounts") {
    SettingsTabPreview(.accounts)
}
#endif
