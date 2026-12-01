import LumiKit
import LumiState
import SwiftUI

/// Claude hesabı silme onayı (karar 56 sertleştirmesi).
///
/// Silme geri alınamaz: hesabın Keychain kaydı ve yönetilen dosyaları gider,
/// hesabı geri eklemek için yeniden oturum açmak gerekir. Tek tıkla
/// tetiklenmemeli (proje geneli desen, karar 53'teki oturum silme gibi).
///
/// Lumi'nin ortak onay dialogu (`ConfirmDialog`, karar 118): native
/// `.bordered` / `.borderedProminent` kapsülleri Settings'in koyu dilinden
/// ayrışıyordu. Settings ▸ Accounts'tan açılınca Settings'in üstünde kalır.
public struct RemoveClaudeAccountDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let dialog = shell.dialogs.removeClaudeAccountDialog {
            ConfirmDialog(
                icon: "person.crop.circle.badge.minus",
                iconColor: Theme.error,
                title: "Remove Account",
                message: Self.message(dialog),
                note: dialog.account.email,
                cancel: .init(title: "Cancel") { shell.dialogs.dismiss(.removeClaudeAccount(dialog)) },
                actions: [
                    .init(title: "Remove", kind: .destructive) {
                        shell.dialogs.dismiss(.removeClaudeAccount(dialog))
                        Task { await shell.claudeAccounts.removeAccount(dialog.account) }
                    },
                ]
            )
            .disabled(shell.claudeAccounts.isBusy)
        }
    }

    static func message(_ dialog: RemoveClaudeAccountDialogState) -> String {
        let base = "Removes this account's credentials from Lumi's Keychain entry. "
            + "You'll need to sign in again to add it back."
        guard dialog.isActive else { return base }
        return base + " Claude goes back to your system login."
    }
}

#if DEBUG
#Preview("RemoveClaudeAccountDialog") {
    let shell = ShellContext.preview()
    shell.dialogs.present(.removeClaudeAccount(RemoveClaudeAccountDialogState(
        account: ClaudeAccount(
            id: UUID().uuidString, email: "dev@example.com",
            createdAt: .now, updatedAt: .now, lastAuthenticatedAt: .now
        ),
        isActive: true
    )))
    return RemoveClaudeAccountDialogOverlay().environment(shell).frame(width: 800, height: 500)
}
#endif
