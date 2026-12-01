import LumiState
import SwiftUI

/// Codex hesabı silme onayı (karar 78) — Claude hesabınınkiyle aynı
/// `ConfirmDialog` (karar 118); Settings ▸ Accounts'tan açılınca Settings'in
/// üstünde kalır.
public struct RemoveCodexAccountDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let dialog = shell.dialogs.removeCodexAccountDialog {
            ConfirmDialog(
                icon: "person.crop.circle.badge.minus",
                iconColor: Theme.error,
                title: "Remove Codex Account",
                message: Self.message(dialog),
                note: dialog.account.email,
                cancel: .init(title: "Cancel") { shell.dialogs.dismiss(.removeCodexAccount(dialog)) },
                actions: [
                    .init(title: "Remove", kind: .destructive) {
                        shell.dialogs.dismiss(.removeCodexAccount(dialog))
                        Task { await shell.codexAccounts.removeAccount(dialog.account) }
                    },
                ]
            )
            .disabled(shell.codexAccounts.isBusy)
        }
    }

    static func message(_ dialog: RemoveCodexAccountDialogState) -> String {
        let base = "Removes this isolated Codex login and its local account home. "
            + "You'll need to sign in again to add it back."
        return dialog.isActive ? base + " New Codex terminals go back to your system login." : base
    }
}
