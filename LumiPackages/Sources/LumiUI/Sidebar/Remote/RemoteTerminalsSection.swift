import LumiKit
import LumiState
import SwiftUI

/// Projects ▸ `Remote`: bağlanılabilen hub'lar ve terminalleri (karar 143). Proje
/// değildir: ⌃1–9 indekslemesine ve sürükle-bırak sırasına girmez. Hub yokken hiç
/// çizilmez; ilk hub Remote route'undan eklenir.
///
/// Birden çok hub aynı anda bağlı ve açık kalabilir; daraltma `LayoutStore`'dadır.
struct RemoteTerminalsSection: View {
    let searchText: String

    @Shell private var shell

    var body: some View {
        let search = RemoteTreeSearch(searchText)
        let hubs = shell.remoteController.hubs(matching: search)
        if !hubs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                header(count: hubs.count)
                if search.isActive || !isCollapsed {
                    ForEach(hubs) { hub in
                        RemoteHubGroup(hub: hub, search: search)
                    }
                    .padding(.leading, Theme.Spacing.sm)
                }
            }
            .padding(.bottom, Theme.Spacing.xs)
        }
    }

    private var isCollapsed: Bool { shell.layout.isSidebarRemoteCollapsed }

    private func header(count: Int) -> some View {
        SidebarSectionHeader(
            systemImage: TasksPanelSection.remote.icon,
            title: TasksPanelSection.remote.title,
            count: count,
            isCollapsed: isCollapsed,
            help: "Other Macs and their terminals",
            accessibilityLabel: isCollapsed ? "Show other Macs" : "Hide other Macs",
            onToggle: { shell.layout.toggleSidebarRemoteCollapsed() }
        ) {
            RemoteAddHubIconButton()
        }
    }
}
