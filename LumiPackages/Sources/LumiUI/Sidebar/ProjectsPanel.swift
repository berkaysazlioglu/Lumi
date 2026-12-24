import LumiKit
import LumiState
import SwiftUI

/// Projects paneli (karar 48–51): proje → checkout (original / workspace) →
/// ajan satırları. Orca sidebar'ının sadeliği hedeftir: çalışan ve biten
/// ajanlar tek bakışta ayrışır, satırlar sağ tıkla yönetilir.
///
/// Panel yalnız state gösterir: proje listesi `ProjectWorkspaceStore`'dan,
/// canlı ajanlar `TerminalListStore`'dan okunur; her eylem bir store
/// intent'i ya da `ShellContext` koordinasyonudur.
public struct ProjectsPanel: View {
    @Shell private var shell
    @State private var searchText = ""
    @State private var isSearchVisible = false
    @FocusState private var focusedProjectAction: String?
    /// Sağ tık menüsü açık olan projenin yolu (karar 53 deseni).
    @State private var menuProjectPath: String?
    /// Proje seçici popover'ının hangi butona tutunduğu: ikisi aynı dialog
    /// durumunu paylaşır, aynı anda iki popover açılmasın.
    @State private var selectorAnchor = SelectorAnchor.header
    /// Karar 163: proje sırasının sürükleme oturumu (sol üst bölümle ortak bileşen).
    @State private var reorder = SidebarReorderController(scope: "projects")

    private enum SelectorAnchor { case header, startButton }

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(
                title: "Projects", titleSize: .base, count: .neutral(filteredProjects.count),
                disclosure: .none, onToggle: nil
            ) {
                searchButton
                addProjectButton
            }
            .padding(.bottom, isSearchVisible ? Theme.Spacing.sm : Theme.Spacing.xs)
            if isSearchVisible {
                // Büyüteç alanı açınca odak doğrudan alandadır; Esc aramayı
                // temizleyip kapatır (eskiden önce alana tıklamak gerekiyordu).
                LumiTextInput(text: $searchText, placeholder: "Search projects and workspaces", autofocus: true)
                    .onExitCommand(perform: closeSearch)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .padding(.bottom, Theme.Spacing.sm)
            }
            startButton
            projectList
        }
        .padding(Theme.Spacing.lg)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: shell.workspaces.hasBackgroundOperation) { _, active in
            if active { searchText = "" }
        }
        .animation(Theme.Motion.quickEase, value: isSearchVisible)
    }

    private var projectList: some View {
        let projects = filteredProjects
        let order = projects.map(\.path)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    if projects.isEmpty, !searchText.isEmpty {
                        emptyState
                    }
                    ForEach(projects) { project in
                        projectGroup(project)
                    }
                    // Karar 108: projesiz terminaller en altta; proje değildir,
                    // ⌃1–9 indekslemesine girmez.
                    OtherTerminalsSection(searchText: searchText)
                }
                // Sıra değişince (telefondan, `Move ▸` menüsünden) gruplar kayarak
                // yer değiştirir; sürükle-bırakta satır bırakıldığı yerde belirir.
                .animation(reorder.reorderAnimation, value: order)
            }
            .sidebarReorderContainer(reorder, order: order) { path, target in
                Task { await shell.workspaces.moveProject(path, onto: target) }
            } onScroll: { step in
                withAnimation(Theme.Motion.quickEase) {
                    proxy.scrollTo(step.id, anchor: step.edge == .top ? .top : .bottom)
                }
            }
        }
    }

    /// Proje grubu: başlık + açıksa checkout'lar. Sıralamada grubun tamamı tek
    /// satırdır (karar 163); tutamaç başlıktır.
    private func projectGroup(_ project: Repo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            projectRow(project)
            if isExpanded(project) {
                CheckoutRow(checkout: .original(project))
                ForEach(shell.workspaces.workspaces(for: project.path)) { workspace in
                    if shell.workspaces.lastCreated?.path != workspace.path || !operationBelongs(to: project) {
                        CheckoutRow(checkout: .workspace(workspace))
                    }
                }
                if operationBelongs(to: project) { WorkspaceOperationRow() }
                HiddenWorktreesRow(projectPath: project.path)
            }
        }
        .padding(.bottom, Theme.Spacing.xs)
        .sidebarReorderFrame(project.path)
    }

    /// Aramada kapalıdır (karar 132 paritesi): süzülmüş liste gerçek komşuları
    /// gizler, bırakılan yer kullanıcının gördüğü yer olmazdı.
    private var isReorderEnabled: Bool {
        searchQuery.isEmpty && shell.workspaces.addedProjects.count > 1
    }

    private func dragPreview(_ project: Repo) -> some View {
        let appearance = shell.settings.current.appearance(ofProject: project.path)
        return SidebarDragPreview(title: project.name) {
            ProjectIconView(icon: appearance.resolvedIcon, size: .body, color: Theme.accentPrimary)
            if let color = appearance.color {
                ProjectColorDot(color: Theme.projectColor(color))
            }
        }
    }

    // MARK: - Üst şerit

    private var searchButton: some View {
        IconButton(
            systemName: isSearchVisible ? "xmark" : "magnifyingglass",
            label: isSearchVisible ? "Close project search" : "Search projects"
        ) {
            if isSearchVisible { closeSearch() } else { isSearchVisible = true }
        }
    }

    private func closeSearch() {
        searchText = ""
        isSearchVisible = false
    }

    private var addProjectButton: some View {
        IconButton(systemName: "plus", label: "Add project") {
            toggleProjectSelector(from: .header)
        }
        .popover(isPresented: selectorBinding(for: .header)) {
            projectSelector
        }
    }

    /// Karar 119: listenin başındaki başlangıç butonu — yalnız Projects
    /// boşken. Settings'te hiç kök/repo yolu yoksa ilk kökü ekler; yol varsa
    /// proje seçiciyi açar.
    @ViewBuilder
    private var startButton: some View {
        if shell.workspaces.addedProjects.isEmpty {
            if shell.settings.current.additionalPaths.isEmpty {
                LumiBrowseButton(icon: "folder.badge.plus", label: "Add Project Root", isFullWidth: true) {
                    Task { await shell.addProjectRoot() }
                }
                .padding(.bottom, Theme.Spacing.sm)
            } else {
                LumiBrowseButton(icon: "plus", label: "Add Project", isFullWidth: true) {
                    toggleProjectSelector(from: .startButton)
                }
                .popover(isPresented: selectorBinding(for: .startButton)) {
                    projectSelector
                }
                // Proje dışarıdan (⌘O, telefon) eklenince buton açık popover'ıyla
                // birlikte gider ama binding `false` yazılmaz — dialog `active`
                // kalır, girdi bloklu sayılır ve başlıktaki `+` ilk tıkta kapatır.
                .onDisappear {
                    if selectorAnchor == .startButton { shell.dialogs.dismiss(.sidebarProjectSelector) }
                }
                .padding(.bottom, Theme.Spacing.sm)
            }
        }
    }

    private func toggleProjectSelector(from anchor: SelectorAnchor) {
        selectorAnchor = anchor
        shell.dialogs.setPresented(.sidebarProjectSelector, !shell.dialogs.isPresenting(.sidebarProjectSelector))
    }

    private func selectorBinding(for anchor: SelectorAnchor) -> Binding<Bool> {
        Binding(
            get: { selectorAnchor == anchor && shell.dialogs.isPresenting(.sidebarProjectSelector) },
            set: { shell.dialogs.setPresented(.sidebarProjectSelector, $0) }
        )
    }

    private var projectSelector: some View {
        RepoSelectorView(
            groups: shell.repos.groupedRepos,
            excludedRepoPaths: Set(shell.workspaces.sidebarProjectPaths + shell.workspaces.records.map(\.path)),
            collapsedGroups: Binding(
                get: { shell.dialogs.collapsedRepoGroups },
                set: { shell.dialogs.collapsedRepoGroups = $0 }
            )
        ) { repo in
            Task { await shell.addSidebarProject(repo) }
        }
    }

    // MARK: - Türevler

    private var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredProjects: [Repo] {
        let query = searchQuery
        let projects = shell.workspaces.addedProjects
        guard !query.isEmpty else { return projects }
        return projects.filter { project in
            project.name.lowercased().contains(query) || shell.workspaces.workspaces(for: project.path).contains {
                $0.name.lowercased().contains(query) || $0.branch.lowercased().contains(query)
            }
        }
    }

    private var emptyState: some View {
        // Arama dışındaki boş hâli `startButton` karşılar (karar 119).
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.textMuted)
            Text("No matching projects")
                .font(Theme.Typography.labelMono)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xxl)
    }

    private func isExpanded(_ project: Repo) -> Bool {
        !shell.layout.isSidebarProjectCollapsed(project.path) || !searchText.isEmpty || operationBelongs(to: project)
    }

    private func operationBelongs(to project: Repo) -> Bool {
        shell.workspaces.hasBackgroundOperation && shell.workspaces.selectedProjectPath == project.path
    }

    // MARK: - Proje satırı

    private func projectRow(_ project: Repo) -> some View {
        HoverReader { isHovering in
            projectRowContent(project, isHovering: isHovering)
        }
        // Native `contextMenu` koyu panelde sistem görünümüyle çıkıyordu;
        // menü Lumi'nin kendi `PopoverMenu`suyla çizilir (karar 53 deseni).
        .onRightClick { menuProjectPath = project.path }
        .popover(
            isPresented: Binding(
                get: { menuProjectPath == project.path },
                set: { if !$0 { menuProjectPath = nil } }
            ),
            arrowEdge: .bottom
        ) {
            PopoverMenu(items: menuItems(project), dismiss: { menuProjectPath = nil })
        }
    }

    private func menuItems(_ project: Repo) -> [PopoverMenu.Item] {
        Self.projectMenuItems(project, shell: shell, isOperationRunning: operationBelongs(to: project))
    }

    /// Eylem düğmesinin kenarı + üstte ve altta nefes payı.
    private static var projectRowHeight: CGFloat { Theme.Spacing.xxl + Theme.Spacing.xxs * 2 }

    private func projectRowContent(_ project: Repo, isHovering: Bool) -> some View {
        let actionFocusPrefix = project.path + "#"
        let showsActions = isHovering || focusedProjectAction?.hasPrefix(actionFocusPrefix) == true
        return HStack(spacing: 0) {
            // Düğme değil: `Button` fareyi izleyip başlığın sürüklenmesini
            // engelliyordu (`sidebarRowAction`).
            HStack(spacing: Theme.Spacing.sm) {
                ProjectIconView(
                    icon: shell.settings.current.appearance(ofProject: project.path).resolvedIcon,
                    size: .body, color: Theme.accentPrimary
                )
                Text(project.name)
                    .font(Theme.Typography.mono(.body, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let color = shell.settings.current.appearance(ofProject: project.path).color {
                    ProjectColorDot(color: Theme.projectColor(color))
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, Theme.Spacing.xs)
            .padding(.trailing, Theme.Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.projectRowHeight)
            .sidebarRowAction { toggleProject(project) }
            .accessibilityLabel("Toggle workspaces for \(project.name)")
            HStack(spacing: Theme.Spacing.xxs) {
                IconButton(
                    systemName: "ellipsis", label: "Project actions for \(project.name)",
                    size: .label, side: Theme.Spacing.xxl
                ) {
                    menuProjectPath = project.path
                }
                .focused($focusedProjectAction, equals: actionFocusPrefix + "menu")
                IconButton(
                    systemName: "plus", label: "Create workspace for \(project.name)",
                    size: .label, side: Theme.Spacing.xxl
                ) {
                    shell.dialogs.present(.createWorkspace(projectPath: project.path))
                }
                .disabled(shell.workspaces.isCreating)
                .focused($focusedProjectAction, equals: actionFocusPrefix + "create")
            }
            .opacity(showsActions ? 1 : 0)
            .animation(Theme.Motion.quickEase, value: showsActions)
            Button { toggleProject(project) } label: {
                Image(systemName: shell.layout.isSidebarProjectCollapsed(project.path) ? "chevron.right" : "chevron.down")
                    .font(Theme.Typography.captionMono)
                    .foregroundStyle(Theme.textMuted)
                    .frame(width: Theme.Spacing.xl)
                    .padding(.leading, Theme.Spacing.sm)
                    .padding(.trailing, Theme.Spacing.xs)
                    .frame(height: Self.projectRowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        // Ajan satırlarıyla aynı hover zemini: satırın tıklanabilir (ve
        // sürüklenebilir) olduğu imleç gelince belli olur.
        .background(isHovering ? Theme.bgElevated : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        // Karar 163: başlık tutulup sürüklenince proje yeniden sıralanır.
        .sidebarReorderHandle(project.path, isEnabled: isReorderEnabled) { dragPreview(project) }
    }

    /// Karar 150: daraltma durumu `LayoutStore`'da tutulur ve `ui-state`'e iner.
    private func toggleProject(_ project: Repo) {
        shell.layout.toggleSidebarProjectCollapsed(project.path)
    }
}

#if DEBUG
#Preview("ProjectsPanel") {
    ProjectsPanel()
        .frame(width: 280, height: 420)
        .background(Theme.bgSurface)
        .environment(\.shell, ShellContext.preview())
}
#endif
