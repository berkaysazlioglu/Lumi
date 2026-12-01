import LumiKit
import LumiState
import SwiftUI

/// Proje / checkout sağ tık ▸ `Close All Sessions` onayı (karar 158–159).
/// Hedefin terminalleri (minimize edilmişler dahil) kapanır; çalışan ajanlar
/// da durur.
///
/// Lumi'nin ortak onay dialogu (`ConfirmDialog`, karar 118): koyu panel,
/// `LumiActionButton`'lar, Esc / dışarı tıklama iptal, Return onay — sistem
/// `.bordered` kapsülleri sol panelin öteki dialoglarından ayrışıyordu.
public struct CloseProjectSessionsDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let dialog = shell.dialogs.closeProjectSessionsDialog {
            ConfirmDialog(
                icon: "xmark.square",
                iconColor: Theme.error,
                title: "Close All Sessions",
                message: Self.message(dialog),
                cancel: .init(title: "Cancel", perform: shell.cancelCloseProjectSessions),
                actions: [.init(title: "Close All", kind: .destructive, perform: shell.confirmCloseProjectSessions)]
            )
        }
    }

    static func message(_ dialog: CloseProjectSessionsDialogState) -> String {
        let noun = dialog.sessionCount == 1 ? "terminal" : "terminals"
        let reach = switch dialog.target {
        case .project: " across all of its checkouts"
        case .checkout: ""
        }
        return "Closes \(dialog.sessionCount) \(noun) in “\(dialog.name)”\(reach), "
            + "including minimized ones. Running agents are stopped."
    }
}

#if DEBUG
#Preview("CloseProjectSessionsDialog") {
    let shell = ShellContext.preview()
    shell.dialogs.present(.closeProjectSessions(CloseProjectSessionsDialogState(
        target: .project("/tmp/word-puzzle"), name: "word-puzzle", sessionCount: 4
    )))
    return CloseProjectSessionsDialogOverlay().environment(shell).frame(width: 800, height: 500)
}
#endif
