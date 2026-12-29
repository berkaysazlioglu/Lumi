import LumiKit
import LumiState
import SwiftUI

/// Checkout satırı + ajan listesi (karar 51, Orca `WorktreeCard` sadeliği).
///
/// Satır: ikon · ad · (`primary` rozeti | branch) · sağda toplu durum.
/// Altında birden fazla ajan varsa "N agents" daraltıcısı, tek ajan doğrudan.
struct CheckoutRow: View {
    let checkout: Checkout
    @Shell private var shell

    var body: some View {
        // Ajan modeli bir kez kurulur: satırın özeti, "N agents" ve liste aynı
        // diziyi okur (eskiden her erişim süzüp yeniden sıralıyordu).
        let agents = agentModels
        SidebarCheckoutCard(isActive: isActive) {
            CheckoutTitleRow(checkout: checkout, isActive: isActive, agentSummary: collapsedSummary(agents))
            agentList(agents)
        }
    }

    /// Liste daraltıldığında satırda toplu durum + sayı. Tek ajan daraltmaya
    /// rağmen listede görünür; özet onu tekrarlamaz.
    private func collapsedSummary(_ agents: [AgentRow.Model]) -> SidebarAgentSummary? {
        guard isAgentListCollapsed, agents.count > 1, let lead = Self.mostUrgent(agents) else { return nil }
        return SidebarAgentSummary(state: lead.state, count: agents.count)
    }

    /// Daraltılmış listenin toplu durumu: en acil ajan (dikkat > çalışan >
    /// biten). Karar 160'tan beri liste kart sırasındadır; ilk satır artık
    /// en acil olanı söylemiyor.
    static func mostUrgent(_ agents: [AgentRow.Model]) -> AgentRow.Model? {
        agents.min { $0.state.sortRank < $1.state.sortRank }
    }

    // MARK: - Ajanlar

    @ViewBuilder
    private func agentList(_ agents: [AgentRow.Model]) -> some View {
        if agents.count > 1 {
            SidebarAgentListToggle(count: agents.count, isCollapsed: isAgentListCollapsed) {
                shell.layout.toggleSidebarAgentListCollapsed(checkout.path)
            }
        }
        if !isAgentListCollapsed || agents.count == 1 {
            ForEach(agents, id: \.meta.id) { agent in
                AgentRow(agent: agent) { shell.focusAgent(agent.meta) }
            }
        }
    }

    /// Karar 150: daraltma durumu `LayoutStore`'da tutulur ve `ui-state`'e iner.
    private var isAgentListCollapsed: Bool {
        shell.layout.isSidebarAgentListCollapsed(checkout.path)
    }

    private var agentModels: [AgentRow.Model] {
        AgentRow.Model.sorted(
            shell.terminals.terminals(in: checkout.path),
            terminals: shell.terminals,
            byStatus: shell.settings.current.sidebarAgentsSortedByStatus
        )
    }

    private var isActive: Bool { shell.navigation.activeRepoPath == checkout.path }
}

/// Yerel checkout'un satırı: `SidebarCheckoutRow`'u kabuğun durumuyla besler.
/// Karttan ayrıdır ki dal, sekme ve görünüm ayarı değişimleri yalnız satırı
/// uyandırsın, ajan listesi yeniden kurulmasın.
private struct CheckoutTitleRow: View {
    let checkout: Checkout
    let isActive: Bool
    let agentSummary: SidebarAgentSummary?
    @Shell private var shell
    @State private var showsMenu = false

    var body: some View {
        let identity = identity
        SidebarCheckoutRow(
            systemImage: systemImage,
            title: identity.title,
            branch: identity.branch,
            isActive: isActive,
            isMissing: isMissing,
            agentSummary: agentSummary,
            help: checkout.path,
            accessibilityLabel: "Open \(checkout.actionTitle)",
            action: { shell.navigation.openTab(checkout.path) },
            menu: SidebarRowMenu(isPresented: $showsMenu) { menuItems }
        ) { isHovering in
            // Karar 55: top bar tab şeridi kalktı; sekme kapatma satırın
            // kendisinde yaşar (yalnız açık bir sekmede, hover/aktifken).
            if isOpenTab {
                closeTabButton.opacity(isHovering || isActive ? 1 : 0)
            }
        }
    }

    /// Proje ikonu proje satırındadır (karar 120 eki); kök checkout sabit `house`.
    private var systemImage: String {
        switch checkout {
        case .original: "house"
        case .workspace: "arrow.triangle.branch"
        }
    }

    private var closeTabButton: some View {
        IconButton(
            systemName: "xmark",
            label: "Close \(checkout.actionTitle) tab",
            size: .micro,
            side: Theme.Spacing.xl,
            role: .destructive
        ) {
            shell.requestCloseTab(checkout.path, repoName: checkout.actionTitle)
        }
    }

    // MARK: - Menü

    /// Karar 96: Start App ve `Actions` top bar'a taşındı; menüde yalnız
    /// checkout eylemleri kalır.
    private var menuItems: [PopoverMenu.Item] {
        switch checkout {
        case .original(let repo):
            var items: [PopoverMenu.Item] = [
                .action("Create Workspace…", icon: "plus", isEnabled: !shell.workspaces.isCreating) {
                    shell.dialogs.present(.createWorkspace(projectPath: repo.path))
                },
            ]
            if isOpenTab {
                items.append(.action("Close Tab", icon: "xmark") { shell.requestCloseTab(repo.path, repoName: repo.name) })
            }
            items += [
                .action("Reveal in Finder", icon: "folder") { shell.actions.revealPath(repo.path) },
                .action("Copy Path", icon: "doc.on.doc") { Pasteboard.copy(repo.path) },
                .divider,
                closeSessionsItem,
            ]
            return items
        case .workspace(let workspace):
            var items: [PopoverMenu.Item] = [
                .action("Open", icon: "arrow.up.forward.square", isEnabled: !isMissing) {
                    shell.navigation.openTab(workspace.path)
                },
            ]
            if isOpenTab {
                items.append(.action("Close Tab", icon: "xmark") {
                    shell.requestCloseTab(workspace.path, repoName: workspace.name)
                })
            }
            items += [
                .action("Reveal in Finder", icon: "folder", isEnabled: !isMissing) { shell.actions.revealPath(workspace.path) },
                .action("Copy Path", icon: "doc.on.doc") { Pasteboard.copy(workspace.path) },
                .divider,
                closeSessionsItem,
                // Karar 115: yönetilen kök dışındaki worktree'yi Lumi silmez.
                isMissing || shell.workspaces.isExternal(workspace)
                    ? .action("Remove from List", icon: "minus.circle") { Task { await shell.forgetWorkspace(workspace) } }
                    : .action(
                        "Delete Workspace…", icon: "trash", isDestructive: true,
                        isEnabled: !shell.workspaces.isDeleting
                    ) { shell.requestDeleteWorkspace(workspace) },
            ]
            return items
        }
    }

    /// Karar 159: yalnız BU checkout'un terminalleri, onayla.
    private var closeSessionsItem: PopoverMenu.Item {
        .action(
            "Close All Sessions", icon: "xmark.square", isDestructive: true,
            isEnabled: !shell.terminals.terminals(in: checkout.path).isEmpty
        ) {
            shell.requestCloseCheckoutSessions(path: checkout.path, name: identity.title)
        }
    }

    // MARK: - Türevler

    private var identity: CheckoutIdentity { checkout.identity(in: shell) }

    /// Checkout açık bir sekme mi (kapatma yalnız o zaman anlamlı).
    private var isOpenTab: Bool { shell.navigation.openTabs.contains(checkout.path) }

    private var isMissing: Bool {
        if case .workspace(let workspace) = checkout { return shell.workspaces.isMissing(workspace) }
        return false
    }
}

/// Yerel terminalin ajan satırı: `SidebarAgentRow` + terminalin menüsü, Custom
/// View rozeti ve hesap ipucu.
struct AgentRow: View {
    let agent: Model
    let onSelect: () -> Void
    @Shell private var shell
    @State private var showsMenu = false

    var body: some View {
        SidebarAgentRow(
            state: agent.state,
            provider: agent.meta.provider,
            title: agent.meta.displayTitle,
            needsAttention: agent.needsAttention,
            lastActivityAt: agent.meta.lastActivityAt,
            onSelect: onSelect,
            menu: SidebarRowMenu(isPresented: $showsMenu) { menuItems },
            labelModifier: AgentAccountHelp(configDirectory: agent.meta.claudeConfigDir)
        ) {
            viewMembershipBadge
        }
    }

    private var menuItems: [PopoverMenu.Item] {
        [.action("Focus Session", icon: "scope", action: onSelect)]
            // Karar 135
            + CustomViewMenuItems.items(for: agent.meta.id, shell: shell, dismiss: { showsMenu = false })
            + accountMenuItems
            + [
                .divider,
                .action("Close Session", icon: "xmark", isDestructive: true) { shell.terminals.close(agent.meta.id) },
            ]
    }

    /// Karar 191: terminalin Claude hesabını değiştiren alt menü.
    private var accountMenuItems: [PopoverMenu.Item] {
        guard shell.claudeAccounts.canSwitchAccount(of: agent.meta) else { return [] }
        let items = TerminalAccountMenu.items(for: agent.meta, shell: shell, dismiss: { showsMenu = false })
        return [.submenu("Claude Account", icon: "person.crop.circle", items: items)]
    }

    /// Karar 135: ajan bir ya da daha çok Custom View'ın üyesiyse soluk view
    /// glifi; ipucu view adlarını sayar.
    @ViewBuilder
    private var viewMembershipBadge: some View {
        let names = shell.terminals.customViews(containing: agent.meta.id).map(\.name)
        if !names.isEmpty {
            Image(systemName: CustomViewRoute.icon)
                .font(Theme.Typography.ui(.caption))
                .foregroundStyle(Theme.textMuted)
                .help("In \(names.joined(separator: ", "))")
                .accessibilityLabel("In views \(names.joined(separator: ", "))")
        }
    }
}

/// Karar 190: satırın tooltip'i terminalin Claude hesabını söyler.
private struct AgentAccountHelp: ViewModifier {
    let configDirectory: String?
    @Shell private var shell

    func body(content: Content) -> some View {
        content.terminalAccountHelp(configDirectory, store: shell.claudeAccounts)
    }
}

#if DEBUG
#Preview("CheckoutRow") {
    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
        CheckoutRow(checkout: .original(Repo(name: "Lumi", path: "/Users/preview/Projects/lumi", isGitRepo: true, source: .standalone)))
        CheckoutRow(checkout: .workspace(ProjectWorkspace(
            projectPath: "/Users/preview/Projects/lumi", path: "/Users/preview/lumi/workspaces/lumi/review",
            name: "review", branch: "feat/review", scm: .git
        )))
    }
    .padding(Theme.Spacing.lg)
    .frame(width: 300)
    .background(Theme.bgSurface)
    .environment(\.shell, ShellContext.preview())
}
#endif
