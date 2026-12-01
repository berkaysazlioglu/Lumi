import Foundation
import LumiKit
import LumiState

/// Proje gezinmesi ve yaşam döngüsü: kök/proje ekleme, projeye gitme,
/// Projects'ten kaldırma, workspace açma ve hızlı komutlar (karar 65/66/92/
/// 93/119).
extension ShellContext {
    // MARK: - Ekleme

    /// Karar 119: klasör seçtirip `additionalPaths`'e `root` olarak ekler
    /// (alt klasörleri repo olarak taranır).
    public func addProjectRoot() async {
        await addProjectPath(type: .root)
    }

    /// Klasör seçtirip `additionalPaths`'e ekler; sonuç toast'la söylenir —
    /// All Terminals'tan eklenen kök orta alanda iz bırakmaz, aynı klasörün
    /// ikinci kez seçilmesi de sessizce yok sayılırdı.
    public func addProjectPath(type: AdditionalPath.PathType) async {
        guard let path = await actions.chooseFolder() else { return }
        let name = (path as NSString).lastPathComponent
        if settings.current.additionalPaths.contains(where: { AdditionalPath.isSameFolder($0.path, path) }) {
            toasts.show(.info, title: "\(name) is already added")
            return
        }
        settings.addAdditionalPath(path, type: type)
        toasts.show(
            .success,
            title: "Added \(name)",
            message: type == .root ? "Add its projects from the Projects panel" : ""
        )
    }

    public func addSidebarProject(_ project: Repo) async {
        if await workspaces.addProject(project) {
            dialogs.dismiss(.sidebarProjectSelector)
        }
    }

    /// ⌘O'nun hedefi (karar 65): projeye GİT.
    ///
    /// Projects listesinde yoksa önce eklenir — "açtığın şeyi Projects'te
    /// görürsün" kuralı buradan gelir; eskiden ⌘O görünmeyen bir tab
    /// yaratıyordu ve o repo'ya bir daha ⌘O ile dönülemiyordu (seçici açık
    /// tab'ları dışlıyordu). Zaten ekliyse yalnız geçilir.
    ///
    /// Açılan checkout, o projede en son kullanılandır (`checkoutToOpen`);
    /// hiç kullanılmamışsa projenin kendi kökü.
    public func goToProject(_ project: Repo) async {
        if !workspaces.sidebarProjectPaths.contains(project.path) {
            _ = await workspaces.addProject(project)
        }
        navigation.openTab(navigation.checkoutToOpen(in: project.path))
    }

    // MARK: - Kaldırma (karar 65/66)

    /// ⇧⌘W (karar 66): aktif checkout'un PROJESİNİ Projects'ten kaldırır.
    ///
    /// ⌘W'ye değil ayrı bir korda bağlıdır — kaldırma kalıcı kullanıcı verisine
    /// dokunur ve projenin TÜM checkout'larını kapatır; ⌘W ise refleks bir tuş.
    public func requestCloseActiveProject() {
        guard let checkout = activeRepoPath,
              let projectPath = navigation.projectPath(containing: checkout),
              let project = repos.repo(at: projectPath)
        else { return }
        requestRemoveProject(project)
    }

    /// Kaldırmanın TEK kapısı: sağ tık menüsü de ⇧⌘W de buradan geçer.
    ///
    /// Minimize terminal varsa önce onay sorulur. Karar 65'te kaldırma açık
    /// checkout'ları kapatmaya başlamıştı ama `closeTab`'ı doğrudan çağırıp
    /// `requestCloseTab` guard'ını ATLIYORDU — görünmeyen bir terminal
    /// sessizce ölüyordu. Guard artık projenin tüm checkout'ları üzerinden
    /// toplanır.
    public func requestRemoveProject(_ project: Repo) {
        let minimized = projectCheckouts(of: project.path)
            .reduce(0) { $0 + terminals.minimizedTerminals(in: $1).count }
        guard minimized > 0 else {
            Task { await removeSidebarProject(project) }
            return
        }
        dialogs.present(.closeTab(CloseTabDialogState(
            repoPath: project.path,
            repoName: project.name,
            minimizedCount: minimized,
            isProject: true
        )))
    }

    /// Projects'ten çıkarma (karar 65): açık checkout'ları da KAPATIR.
    ///
    /// Projects tek gezinme evreni olduğu için, listeden çıkan bir projenin
    /// açık kalan checkout'una ulaşmanın yolu kalmazdı — ne panelde görünür,
    /// ne indeksli kısayolda, ne ⌘O'da. Açık terminalleri de serbest bırakır.
    /// Aktif checkout en son kapanır (`closeTabs`): kardeş checkout'lar ara
    /// adımda öne alınıp izlenmez.
    public func removeSidebarProject(_ project: Repo) async {
        navigation.closeTabs(projectCheckouts(of: project.path))
        await workspaces.removeProject(project)
    }

    /// Projenin checkout'ları: kök + yönetilen workspace/worktree'ler.
    func projectCheckouts(of projectPath: String) -> [String] {
        [projectPath] + workspaces.workspaces(for: projectPath).map(\.path)
    }

    // MARK: - Workspace ve hızlı komutlar

    public func startWorkspaceCreation() {
        guard workspaces.startCreation(projects: repos.repos) else { return }
        if case .createWorkspace = dialogs.active { dialogs.dismiss() }
    }

    public func openCreatedWorkspace(_ workspace: ProjectWorkspace, agent: WorkspaceAgent) {
        if case .createWorkspace = dialogs.active { dialogs.dismiss() }
        navigation.openTab(workspace.path)
        if agent != .none {
            terminals.spawn(in: workspace.path, command: agent.command, task: workspace.name)
        }
    }

    /// Karar 92: hızlı komutu checkout'ta yeni bir terminalde çalıştırır —
    /// script checkout'a göre çözülüp dosyaya yazılır, checkout sekmesi açılır
    /// ve terminale `sh <dosya>` girilir. Terminal komut bitince açık kalır.
    public func runQuickCommand(_ command: ProjectQuickCommand, context: QuickCommandContext) async {
        guard let line = await quickCommands.prepareRun(command, context: context) else { return }
        navigation.openTab(context.path)
        terminals.spawn(in: context.path, command: line, task: command.name)
    }

    /// Karar 93: `Start App` terminal açmadan, Lumi'den kopuk başlar; çıktı
    /// log dosyasına gider ve yolu bilgi toast'ında söylenir.
    public func startApp(_ command: ProjectQuickCommand, context: QuickCommandContext) async {
        guard let logPath = await quickCommands.launchInBackground(command, context: context) else { return }
        toasts.show(.info, title: "Starting \(context.name)", message: "Output: \(logPath)")
    }
}
