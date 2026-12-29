import LumiKit
import LumiState
import SwiftUI

/// Hub'daki bir checkout ve ajanları. Uzak checkout'un sekmesi yoktur: satır tıklanmaz,
/// yeni terminal `+`'tan açılır.
struct RemoteCheckoutGroup: View {
    let hubId: String
    let checkout: RemoteCheckoutNode
    let title: String
    let agents: [RemoteSessionInfo]

    @Shell private var shell
    @State private var showsMenu = false

    var body: some View {
        let isCollapsed = shell.layout.isRemoteAgentListCollapsed(hubId: hubId, path: checkout.path)
        SidebarCheckoutCard {
            SidebarCheckoutRow(
                systemImage: checkout.isOriginal ? "house" : "arrow.triangle.branch",
                title: title,
                branch: checkout.branch,
                agentSummary: isCollapsed ? agentSummary : nil,
                help: checkout.path,
                accessibilityLabel: [title, checkout.branch].compactMap { $0 }.joined(separator: ", "),
                action: nil,
                menu: RemotePathMenu.menu(checkout.path, isPresented: $showsMenu)
            ) { _ in
                RemoteNewTerminalButton(hubId: hubId, checkoutPath: checkout.path)
            }
            .accessibilityAction(named: RemotePathMenu.title) { Pasteboard.copy(checkout.path) }
            if agents.count > 1 {
                SidebarAgentListToggle(count: agents.count, isCollapsed: isCollapsed) {
                    shell.layout.toggleRemoteAgentListCollapsed(hubId: hubId, path: checkout.path)
                }
            }
            if !isCollapsed || agents.count == 1 {
                ForEach(agents) { RemoteAgentRow(hubId: hubId, session: $0) }
            }
        }
    }

    /// Daraltılmış listenin özeti; tek ajan zaten listede görünür (`CheckoutRow` kuralı).
    private var agentSummary: SidebarAgentSummary? {
        guard agents.count > 1, let state = agents.map(\.activityState).min(by: { $0.sortRank < $1.sortRank }) else {
            return nil
        }
        return SidebarAgentSummary(state: state, count: agents.count)
    }
}

/// Checkout'un `+`'ı: hub'da yeni terminal (telefonla aynı seçenekler, karar 133).
struct RemoteNewTerminalButton: View {
    let hubId: String
    let checkoutPath: String

    @Shell private var shell
    @State private var showsMenu = false

    var body: some View {
        IconButton(
            systemName: "plus", label: "Open a terminal on the hub", side: Theme.Spacing.xl,
            role: .toggle, isActive: showsMenu
        ) {
            showsMenu.toggle()
        }
        .popover(isPresented: $showsMenu, arrowEdge: .bottom) {
            PopoverMenu(items: Self.items(start: start), dismiss: { showsMenu = false })
        }
    }

    private func start(_ kind: RemoteSessionKind) {
        Task { await shell.startRemoteSession(hubId: hubId, checkoutPath: checkoutPath, kind: kind) }
    }

    static func items(start: @escaping (RemoteSessionKind) -> Void) -> [PopoverMenu.Item] {
        let models: [PopoverMenu.Item] = ClaudeModelAlias.allCases.map { model in
            .action("New Claude · \(model.displayName)", icon: "cpu") { start(.claude(model: model)) }
        }
        return [.action("New Claude", icon: "sparkles") { start(.claude(model: nil)) }]
            + models
            + [.divider, .action("New Bash", icon: "terminal") { start(.shell) }]
    }
}

/// Uzak terminalin ajan satırı: tık Remote route'unda açar.
struct RemoteAgentRow: View {
    let hubId: String
    let session: RemoteSessionInfo

    @Shell private var shell
    @State private var showsMenu = false

    var body: some View {
        let isShown = shell.isRemoteSessionShown(ref)
        SidebarAgentRow(
            state: session.activityState,
            provider: session.provider,
            title: session.displayTitle,
            needsAttention: session.needsAttention(isShown: isShown),
            isSelected: isShown,
            lastActivityAt: session.lastActivityAt,
            onSelect: { shell.openRemoteSession(ref) },
            menu: SidebarRowMenu(isPresented: $showsMenu) {
                [.action(Self.closeTitle, icon: "xmark", isDestructive: true, action: close)]
            }
        )
        // Menü VoiceOver'dan açılmaz (karar 174).
        .accessibilityAction(named: Self.closeTitle, close)
    }

    private var ref: RemoteSessionRef { RemoteSessionRef(hubId: hubId, sessionId: session.id) }

    private func close() {
        Task { await shell.remoteController.closeSession(ref) }
    }

    private static let closeTitle = "Close Terminal"
}
