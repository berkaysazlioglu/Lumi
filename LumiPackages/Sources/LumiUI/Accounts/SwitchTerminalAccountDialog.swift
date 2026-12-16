import LumiKit
import LumiState
import SwiftUI

/// Karar 191 (+ eki): terminalin Claude hesabını değiştirme dialogu. Her
/// geçişte sorulur: aynı konuşmaya devam mı (`--resume`), yeni oturum mu.
/// Devam edilecek konuşma yoksa yalnız geçiş onaylatılır; task'e bağlı
/// terminalde yeni oturum sunulmaz; turn sürüyorsa aynı dialogda uyarı satırı.
public struct SwitchTerminalAccountDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let dialog = shell.dialogs.switchTerminalAccountDialog {
            ConfirmDialog(
                icon: "person.crop.circle",
                iconColor: dialog.isBusy ? Theme.warning : Theme.accentPrimary,
                title: Self.title(dialog),
                message: Self.message(dialog),
                note: Self.note(dialog),
                cancel: .init(title: "Cancel") { shell.dialogs.dismiss(.switchTerminalAccount(dialog)) },
                actions: Self.choices(dialog).map { choice in
                    .init(title: choice.title, kind: choice.isPrimary ? .primary : .secondary) {
                        shell.dialogs.dismiss(.switchTerminalAccount(dialog))
                        Task {
                            await shell.claudeAccounts.switchTerminal(
                                dialog.terminalID, to: dialog.target, continuesSession: choice.continuesSession,
                                in: shell.terminals
                            )
                        }
                    }
                }
            )
        }
    }

    /// Bir buton: başlık + devam mı/yeni mi. Soldan sağa; sonuncusu birincil.
    struct Choice: Equatable {
        let title: String
        let continuesSession: Bool
        let isPrimary: Bool
    }

    static func choices(_ dialog: SwitchTerminalAccountDialogState) -> [Choice] {
        guard dialog.canContinue else {
            return [Choice(title: "Switch", continuesSession: false, isPrimary: true)]
        }
        let resume = Choice(title: "Continue Session", continuesSession: true, isPrimary: true)
        guard dialog.offersNewSession else { return [resume] }
        return [Choice(title: "New Session", continuesSession: false, isPrimary: false), resume]
    }

    static func title(_ dialog: SwitchTerminalAccountDialogState) -> String {
        "Switch to \(dialog.targetLabel)?"
    }

    static func message(_ dialog: SwitchTerminalAccountDialogState) -> String {
        guard dialog.canContinue else { return "Claude restarts in this terminal with this account." }
        let resume = "Continue Session keeps this conversation going on this account."
        guard dialog.offersNewSession else {
            return resume + " New Session isn't offered: this terminal works on a task, "
                + "and a fresh conversation would lose its context."
        }
        return resume + " New Session starts a fresh conversation; the current one stays in Agent History."
    }

    static func note(_ dialog: SwitchTerminalAccountDialogState) -> String {
        dialog.isBusy ? "Claude is working — switching stops the current turn." : dialog.terminalTitle
    }
}

#if DEBUG
#Preview("SwitchTerminalAccountDialog") {
    let shell = ShellContext.preview()
    shell.dialogs.present(.switchTerminalAccount(SwitchTerminalAccountDialogState(
        terminalID: TerminalID(), terminalTitle: "Refactor auth", target: .systemDefault,
        targetLabel: "me@personal.dev", isBusy: true
    )))
    return SwitchTerminalAccountDialogOverlay().environment(shell).frame(width: 800, height: 500)
}
#endif
