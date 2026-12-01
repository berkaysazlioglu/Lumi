import LumiKit
import LumiState

/// Checkout kapatma akışları ve onayları: tab kapatma guard'ı (karar 59/66),
/// `Close All Sessions` (karar 158–159), workspace silme / unutma (karar 51).
/// Her biri iki store'a dokunur — dialog sunumu `DialogRouter`'da, yürütme
/// `NavigationStore` / `TerminalListStore` / `ProjectWorkspaceStore`'da.
extension ShellContext {
    // MARK: - Tab kapatma guard'ı

    /// Close-tab guard'ı: minimize edilmiş terminali olan tab dialog'suz
    /// kapanmaz (navigation sorar, dialogs sunar).
    public func requestCloseTab(_ repoPath: String, repoName: String) {
        guard let minimizedCount = navigation.requestCloseTab(repoPath) else { return }
        dialogs.present(.closeTab(CloseTabDialogState(
            repoPath: repoPath,
            repoName: repoName,
            minimizedCount: minimizedCount
        )))
    }

    public func confirmCloseTab() {
        guard let dialog = dialogs.closeTabDialog else { return }
        dialogs.dismiss()
        guard dialog.isProject else {
            navigation.closeTab(dialog.repoPath)
            return
        }
        guard let project = repos.repo(at: dialog.repoPath) else { return }
        Task { await removeSidebarProject(project) }
    }

    public func cancelCloseTab() {
        guard dialogs.closeTabDialog != nil else { return }
        dialogs.dismiss()
    }

    // MARK: - Close All Sessions (karar 158–159)

    /// Projenin (kök + workspace/worktree checkout'ları) minimize edilmişler
    /// dahil bütün terminalleri. Serbest terminaller projeye ait sayılmaz.
    public func projectTerminals(of projectPath: String) -> [TerminalMeta] {
        projectCheckouts(of: projectPath).flatMap { terminals.terminals(in: $0) }
    }

    /// Canlı ajanları da öldürdüğü için her zaman onay ister; terminali
    /// olmayan projede hiçbir şey yapmaz (menü öğesi zaten kapalıdır).
    public func requestCloseProjectSessions(_ project: Repo) {
        let count = projectTerminals(of: project.path).count
        guard count > 0 else { return }
        dialogs.present(.closeProjectSessions(CloseProjectSessionsDialogState(
            target: .project(project.path), name: project.name, sessionCount: count
        )))
    }

    /// Karar 159: aynı onay tek bir checkout (kök / workspace / worktree) için.
    public func requestCloseCheckoutSessions(path: String, name: String) {
        let count = terminals.terminals(in: path).count
        guard count > 0 else { return }
        dialogs.present(.closeProjectSessions(CloseProjectSessionsDialogState(
            target: .checkout(path), name: name, sessionCount: count
        )))
    }

    /// Küme onay anında yeniden çözülür — dialog açıkken doğan terminal de
    /// kapanır, çoktan kapanmış olan yeniden kapatılmaya çalışılmaz.
    public func confirmCloseProjectSessions() {
        guard let dialog = dialogs.closeProjectSessionsDialog else { return }
        dialogs.dismiss(.closeProjectSessions(dialog))
        for meta in sessions(of: dialog.target) {
            terminals.close(meta.id)
        }
    }

    public func cancelCloseProjectSessions() {
        if case .closeProjectSessions = dialogs.active { dialogs.dismiss() }
    }

    private func sessions(of target: CloseProjectSessionsDialogState.Target) -> [TerminalMeta] {
        switch target {
        case .project(let path): projectTerminals(of: path)
        case .checkout(let path): terminals.terminals(in: path)
        }
    }

    // MARK: - Workspace silme / unutma (karar 51)

    /// Silme onayı: canlı oturum sayısı dialogda gösterilir; store'un önceki
    /// hata/force durumu sıfırlanır.
    public func requestDeleteWorkspace(_ workspace: ProjectWorkspace) {
        workspaces.beginDeleteFlow()
        dialogs.present(.deleteWorkspace(DeleteWorkspaceDialogState(
            workspace: workspace, sessionCount: terminals.terminals(in: workspace.path).count
        )))
    }

    /// Onay: önce sekme kapanır (terminaller ölür, cache'ler boşalır), sonra
    /// SCM/klasör/kayıt silinir. Hata dialogu açık bırakır ve kullanıcı
    /// ikinci denemede `Force Delete` görebilir.
    public func confirmDeleteWorkspace(force: Bool) async {
        guard let dialog = dialogs.deleteWorkspaceDialog else { return }
        let path = dialog.workspace.path
        // closeTab terminalleri zaten öldürür; sekme yoksa yalnız terminaller.
        if navigation.openTabs.contains(path) { navigation.closeTab(path) } else { terminals.closeAll(in: path) }
        if await workspaces.deleteWorkspace(dialog.workspace, force: force) {
            dialogs.dismiss(.deleteWorkspace(dialog))
        }
    }

    public func cancelDeleteWorkspace() {
        if case .deleteWorkspace = dialogs.active { dialogs.dismiss() }
    }

    /// Eksik (diskte olmayan) workspace kaydını listeden düşürür.
    public func forgetWorkspace(_ workspace: ProjectWorkspace) async {
        if navigation.openTabs.contains(workspace.path) { navigation.closeTab(workspace.path) }
        await workspaces.forgetWorkspace(workspace)
    }
}
