import LumiKit
import SwiftUI

/// Hub'ın `Proje → Checkout → Ajan` ağacı ve projesiz terminalleri. Arama süzgecinden
/// geçmiş anlık görüntüyü çizer; arama sürerken daraltmalar geçici olarak açık sayılır.
struct RemoteHubTree: View {
    let hubId: String
    let snapshot: RemoteHubSnapshot
    let isSearching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            ForEach(snapshot.projects) { project in
                RemoteProjectGroup(hubId: hubId, project: project, snapshot: snapshot, isSearching: isSearching)
            }
            if !snapshot.others.isEmpty {
                RemoteOtherSection(hubId: hubId, snapshot: snapshot, isSearching: isSearching)
            }
        }
    }
}

/// Uzak proje: yerelle aynı başlık, menüde yalnız yol (uzak proje yönetimi yok).
private struct RemoteProjectGroup: View {
    let hubId: String
    let project: RemoteProjectNode
    let snapshot: RemoteHubSnapshot
    let isSearching: Bool

    @Shell private var shell
    @State private var showsMenu = false

    var body: some View {
        let isCollapsed = shell.layout.isRemoteProjectCollapsed(hubId: hubId, path: project.path)
        VStack(alignment: .leading, spacing: 0) {
            SidebarProjectHeader(
                icon: project.icon.flatMap(ProjectIcon.init(persisted:)) ?? .default,
                name: project.name,
                color: project.color.flatMap(ProjectColor.init(rawValue:)),
                isCollapsed: isCollapsed,
                onToggle: { shell.layout.toggleRemoteProjectCollapsed(hubId: hubId, path: project.path) },
                menu: RemotePathMenu.menu(project.path, isPresented: $showsMenu)
            )
            .accessibilityAction(named: RemotePathMenu.title) { Pasteboard.copy(project.path) }
            if isSearching || !isCollapsed {
                ForEach(project.checkouts) { checkout in
                    RemoteCheckoutGroup(
                        hubId: hubId, checkout: checkout, title: project.title(of: checkout),
                        agents: snapshot.sessions(of: checkout.agentIds))
                }
            }
        }
        .padding(.bottom, Theme.Spacing.xs)
    }
}

/// Hub'ın hiçbir projeye ait olmayan terminalleri, dizinlerine göre (karar 108).
private struct RemoteOtherSection: View {
    let hubId: String
    let snapshot: RemoteHubSnapshot
    let isSearching: Bool

    @Shell private var shell

    var body: some View {
        let isCollapsed = shell.layout.isRemoteOtherCollapsed(hubId: hubId)
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(
                systemImage: "tray",
                title: ProjectTree.otherTitle,
                count: snapshot.others.reduce(0) { $0 + $1.agentIds.count },
                isCollapsed: isCollapsed,
                help: "Terminals opened outside any project",
                accessibilityLabel: isCollapsed ? "Show terminals outside projects" : "Hide terminals outside projects",
                onToggle: { shell.layout.toggleRemoteOtherCollapsed(hubId: hubId) }
            )
            if isSearching || !isCollapsed {
                ForEach(snapshot.others) { group in
                    RemoteLocationGroup(hubId: hubId, group: group, agents: snapshot.sessions(of: group.agentIds))
                }
            }
        }
    }
}

private struct RemoteLocationGroup: View {
    let hubId: String
    let group: RemoteOtherGroup
    let agents: [RemoteSessionInfo]

    @State private var showsMenu = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarLocationRow(
                label: group.label, help: group.path, accessibilityLabel: group.label, action: nil,
                menu: RemotePathMenu.menu(group.path, isPresented: $showsMenu)
            )
            .accessibilityAction(named: RemotePathMenu.title) { Pasteboard.copy(group.path) }
            ForEach(agents) { RemoteAgentRow(hubId: hubId, session: $0) }
        }
        .padding(.vertical, Theme.Spacing.xxs)
    }
}

/// Uzak satırların ortak menüsü: hub'daki yol.
@MainActor
enum RemotePathMenu {
    static let title = "Copy Path"

    static func menu(_ path: String, isPresented: Binding<Bool>) -> SidebarRowMenu {
        SidebarRowMenu(isPresented: isPresented) {
            [.action(title, icon: "doc.on.doc") { Pasteboard.copy(path) }]
        }
    }
}
