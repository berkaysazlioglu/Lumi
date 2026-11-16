import LumiKit
import LumiState
import SwiftUI

/// Proje sağ tık ▸ `Close All Sessions` onayı (karar 158). Projenin bütün
/// checkout'larındaki terminaller (minimize edilmişler dahil) kapanır;
/// çalışan ajanlar da durur.
public struct CloseProjectSessionsDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let dialog = shell.dialogs.closeProjectSessionsDialog {
            ModalOverlay(onDismiss: shell.cancelCloseProjectSessions) {
                Panel(variant: .modal) {
                    content(dialog).padding(Theme.Spacing.xxl).frame(width: Self.width)
                }
            }
        }
    }

    private static var width: CGFloat { Theme.scaled(440) }

    private func content(_ dialog: CloseProjectSessionsDialogState) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            Text("Close All Sessions")
                .font(Theme.Typography.titleMono)
                .foregroundStyle(Theme.textPrimary)
            Text(Self.message(dialog))
                .font(Theme.Typography.bodyMono)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 0)
                Button("Cancel", action: shell.cancelCloseProjectSessions).buttonStyle(.bordered)
                Button("Close All", action: shell.confirmCloseProjectSessions)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.error)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    static func message(_ dialog: CloseProjectSessionsDialogState) -> String {
        let noun = dialog.sessionCount == 1 ? "terminal" : "terminals"
        return "Closes \(dialog.sessionCount) \(noun) in “\(dialog.projectName)” across all of its checkouts, "
            + "including minimized ones. Running agents are stopped."
    }
}

#if DEBUG
#Preview("CloseProjectSessionsDialog") {
    let shell = ShellContext.preview()
    shell.dialogs.present(.closeProjectSessions(CloseProjectSessionsDialogState(
        projectPath: "/tmp/word-puzzle", projectName: "word-puzzle", sessionCount: 4
    )))
    return CloseProjectSessionsDialogOverlay().environment(shell).frame(width: 800, height: 500)
}
#endif
