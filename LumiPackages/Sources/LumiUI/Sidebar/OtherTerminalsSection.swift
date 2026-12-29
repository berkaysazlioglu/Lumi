import LumiKit
import LumiState
import SwiftUI

/// Projects ▸ `Other` (karar 108): hiçbir projeye ait olmayan ("serbest")
/// terminaller, dizinlerine göre gruplanmış. Proje DEĞİLDİR — `+` yok, ⌃1–9
/// indekslemesine girmez, satır seçmek repo route'una değil All Terminals'a
/// gider (`ShellContext.focusAgent` → `NavigationStore.openTerminalSurface`).
/// Serbest terminal yokken hiç çizilmez.
struct OtherTerminalsSection: View {
    let searchText: String

    @Shell private var shell

    /// Karar 150 eki: `LayoutStore`'da — `@State`'te panel yeniden kurulunca
    /// ve her açılışta açık dönüyordu.
    private var isCollapsed: Bool { shell.layout.isSidebarOtherCollapsed }

    var body: some View {
        let groups = filteredGroups
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                header(count: groups.reduce(0) { $0 + $1.terminals.count })
                if !isCollapsed || !searchText.isEmpty {
                    ForEach(groups) { group in
                        LooseLocationRow(group: group)
                    }
                }
            }
            .padding(.bottom, Theme.Spacing.xs)
        }
    }

    private var filteredGroups: [LooseTerminalGroup] {
        let groups = shell.looseTerminalGroups
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return groups }
        return groups.filter { group in
            group.label.lowercased().contains(query)
                || group.terminals.contains { $0.displayTitle.lowercased().contains(query) }
        }
    }

    private func header(count: Int) -> some View {
        SidebarSectionHeader(
            systemImage: "tray",
            title: ProjectTree.otherTitle,
            count: count,
            isCollapsed: isCollapsed,
            help: "Terminals opened outside any project",
            accessibilityLabel: isCollapsed ? "Show terminals outside projects" : "Hide terminals outside projects",
            onToggle: { shell.layout.toggleSidebarOtherCollapsed() }
        )
    }
}

/// `Other` altındaki tek dizin: `~/Desktop` satırı + o dizindeki ajanlar.
private struct LooseLocationRow: View {
    let group: LooseTerminalGroup

    @Shell private var shell
    @State private var showsMenu = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
            ForEach(agents, id: \.meta.id) { agent in
                AgentRow(agent: agent) { shell.focusAgent(agent.meta) }
            }
        }
        .padding(.vertical, Theme.Spacing.xxs)
    }

    private var agents: [AgentRow.Model] {
        AgentRow.Model.sorted(
            group.terminals,
            terminals: shell.terminals,
            byStatus: shell.settings.current.sidebarAgentsSortedByStatus
        )
    }

    private var row: some View {
        SidebarLocationRow(
            label: group.label,
            help: group.path,
            accessibilityLabel: "Show terminals in \(group.label)",
            action: { shell.navigation.setRoute(AllTerminalsRoute.route) },
            menu: SidebarRowMenu(isPresented: $showsMenu) { menuItems }
        )
    }

    private var menuItems: [PopoverMenu.Item] {
        let provider = shell.settings.current.aiProvider
        return [
            .action("New \(provider.displayName) Here", icon: "plus") {
                shell.looseTerminals.select(group.path)
                shell.navigation.setRoute(AllTerminalsRoute.route)
                shell.spawnTerminal(in: .all, command: provider.launchCommand)
            },
            .divider,
            .action("Reveal in Finder", icon: "folder") { shell.actions.revealPath(group.path) },
            .action("Copy Path", icon: "doc.on.doc") { Pasteboard.copy(group.path) },
        ]
    }
}
