import LumiKit
import LumiState
import SwiftUI

/// Agent History oturum silme onayı (karar 53). Log ve alt ajan kayıtları
/// çöp kutusuna taşınır; oturum artık resume edilemez.
///
/// Lumi'nin ortak onay dialogu (`ConfirmDialog`, karar 118) üzerinde: koyu
/// panel, `LumiActionButton`'lar, Esc iptal / Return onay. Eskiden native
/// `.bordered` düğmeli ayrı bir panel çiziyordu. Uçuştaki aktarım sürerken
/// onay `AgentHistoryStore.deleteSession`ın kapısında reddedilir, dialog açık
/// kalır.
public struct DeleteAgentSessionDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let dialog = shell.dialogs.deleteAgentSessionDialog {
            ConfirmDialog(
                icon: "trash",
                iconColor: Theme.error,
                title: "Delete Session",
                message: Self.message(dialog.entry),
                note: dialog.entry.title,
                cancel: .init(title: "Cancel", perform: shell.cancelDeleteAgentSession),
                actions: [
                    .init(title: "Delete", kind: .destructive) {
                        Task { await shell.confirmDeleteAgentSession() }
                    },
                ]
            )
        }
    }

    static func message(_ entry: AgentHistoryEntry) -> String {
        var parts = ["Moves this \(entry.provider.rawValue.capitalized) session log to the Trash. It can no longer be resumed."]
        if !entry.subagents.isEmpty {
            parts.append("\(entry.subagents.count) subagent \(entry.subagents.count == 1 ? "transcript" : "transcripts") will be removed too.")
        }
        return parts.joined(separator: " ")
    }
}

#if DEBUG
#Preview("DeleteAgentSessionDialog") {
    let shell = ShellContext.preview()
    shell.dialogs.present(.deleteAgentSession(DeleteAgentSessionDialogState(
        entry: AgentHistoryEntry(provider: .claude, sessionID: "abc", title: "Fix flaky tests", updatedAt: .now, logPath: "/tmp/abc.jsonl"),
        projectPath: "/tmp"
    )))
    return DeleteAgentSessionDialogOverlay().environment(shell).frame(width: 800, height: 500)
}
#endif
