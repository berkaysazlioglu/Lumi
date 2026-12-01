import LumiKit
import LumiState

/// Kabuk düzeyindeki onay akışları: güncelleme kurulumu (karar 118) ve Agent
/// History oturum silme (karar 53).
extension ShellContext {
    // MARK: - Güncelleme (karar 118)

    public enum InstallUpdateChoice {
        case cancel
        /// `Install on Quit` — ya da zaten seçiliyse geri alma.
        case toggleInstallOnQuit
        case restartNow
    }

    /// Kart ve alt bar segmentinin `Restart to Update`'i: kapanınca ölecek
    /// terminal sayısını dialog açıldığı an sabitler.
    public func requestInstallUpdate() {
        guard let staged = appUpdate.stagedUpdate else { return }
        dialogs.present(.installUpdate(InstallUpdateDialogState(
            version: staged.release.version.description,
            terminalCount: terminals.totalCount,
            isScheduledOnQuit: appUpdate.installTiming == .onQuit
        )))
    }

    public func resolveInstallUpdate(_ choice: InstallUpdateChoice) {
        guard let state = dialogs.installUpdateDialog else { return }
        dialogs.dismiss(.installUpdate(state))
        switch choice {
        case .cancel:
            break
        case .toggleInstallOnQuit:
            if state.isScheduledOnQuit {
                appUpdate.cancelScheduledInstall()
            } else {
                appUpdate.installOnQuit()
            }
        case .restartNow:
            Task { await appUpdate.restartNow() }
        }
    }

    // MARK: - Agent History oturum silme (karar 53)

    public func requestDeleteAgentSession(_ entry: AgentHistoryEntry, projectPath: String) {
        dialogs.present(.deleteAgentSession(DeleteAgentSessionDialogState(entry: entry, projectPath: projectPath)))
    }

    public func confirmDeleteAgentSession() async {
        guard let dialog = dialogs.deleteAgentSessionDialog else { return }
        if await agentHistory.deleteSession(dialog.entry, projectPath: dialog.projectPath) {
            dialogs.dismiss(.deleteAgentSession(dialog))
        }
    }

    public func cancelDeleteAgentSession() {
        if case .deleteAgentSession = dialogs.active { dialogs.dismiss() }
    }
}
