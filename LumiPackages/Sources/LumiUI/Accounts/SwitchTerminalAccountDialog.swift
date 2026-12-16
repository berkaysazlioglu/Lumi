import LumiKit
import LumiState
import SwiftUI

/// Karar 191: çalışan / karar bekleyen terminalin hesabını değiştirme onayı.
/// Claude'u yeniden başlatmak süren turn'ü keser; konuşma aynı kalır.
public struct SwitchTerminalAccountDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let dialog = shell.dialogs.switchTerminalAccountDialog {
            ConfirmDialog(
                icon: "person.crop.circle.badge.exclamationmark",
                iconColor: Theme.warning,
                title: "Switch Claude Account?",
                message: Self.message(dialog),
                note: dialog.terminalTitle,
                cancel: .init(title: "Cancel") { shell.dialogs.dismiss(.switchTerminalAccount(dialog)) },
                actions: [
                    .init(title: "Switch", kind: .primary) {
                        shell.dialogs.dismiss(.switchTerminalAccount(dialog))
                        Task {
                            await shell.claudeAccounts.switchTerminal(dialog.terminalID, to: dialog.target, in: shell.terminals)
                        }
                    },
                ]
            )
        }
    }

    static func message(_ dialog: SwitchTerminalAccountDialogState) -> String {
        "Claude is working in this terminal. Switching stops the current turn and restarts Claude as "
            + "\(dialog.targetLabel) in the same conversation. Other terminals keep their account."
    }
}

#if DEBUG
#Preview("SwitchTerminalAccountDialog") {
    let shell = ShellContext.preview()
    shell.dialogs.present(.switchTerminalAccount(SwitchTerminalAccountDialogState(
        terminalID: TerminalID(), terminalTitle: "Refactor auth", target: .systemDefault,
        targetLabel: "me@personal.dev (System default)"
    )))
    return SwitchTerminalAccountDialogOverlay().environment(shell).frame(width: 800, height: 500)
}
#endif
