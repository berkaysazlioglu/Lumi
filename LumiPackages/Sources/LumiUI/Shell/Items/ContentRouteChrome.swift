import LumiKit
import LumiState
import SwiftUI

/// Repo-dışı route'ların ortak kabuk parçaları: top bar başlığı ve
/// route'un görünümü kurulamadığında çizilen yer tutucu.

/// Route'un görünümü kurulamadığında (feature store'u yok — önizleme ya da
/// yarım kompozisyon) çizilir. Eski hâli "<Route> is coming soon" diyordu:
/// karar 55'in yer tutucusuydu, Tasks (karar 137), Remote (karar 143) ve
/// Prompts (karar 152) geldikten sonra yanıltıcı kaldı.
public struct RouteUnavailableView: View {
    let title: String

    public init(title: String) {
        self.title = title
    }

    public var body: some View {
        EmptyStatePlaceholder("\(title) isn't available right now", density: .full)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bgDeep)
    }
}

/// Repo-dışı bir route'un orta bölgedeki başlığı (karar 55; karar 103'te All
/// Terminals, karar 135'te Custom View da kullanır).
public struct RouteTitleToolbarItem: View {
    let title: String
    let icon: String

    public init(title: String, icon: String) {
        self.title = title
        self.icon = icon
    }

    public var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(Theme.Typography.ui(.label))
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.Typography.mono(.body, weight: .semibold))
        }
        .foregroundStyle(Theme.textSecondary)
        .frame(height: TopBarMetrics.controlHeight)
    }
}

public extension ToolbarItemDescriptor {
    /// Bir route'un başlık öğesi: yalnız o route aktifken görünür; kimlik
    /// `route.<route id>`'dir. Grid ayarı ve `New <Provider>` terminal
    /// yüzeyine bağlı olduğundan bu route'larda zaten bar'dan düşer.
    ///
    /// Tasks / Remote / Prompts / All Terminals aynı sekiz satırı ayrı ayrı
    /// yazıyordu; kural (bölge, sıra, görünürlük kapısı) artık tek yerde.
    static func routeTitle(
        for route: ContentRouteID, title: String, icon: String, dropsWhenNarrow: Bool = false
    ) -> ToolbarItemDescriptor {
        ToolbarItemDescriptor(
            id: ToolbarItemID("route.\(route.rawValue)"),
            region: .center,
            order: ShellToolbarItems.Order.routeTitle,
            isVisible: { $0.navigation.activeRoute == .content(route) },
            dropsWhenNarrow: dropsWhenNarrow,
            makeView: { AnyView(RouteTitleToolbarItem(title: title, icon: icon)) }
        )
    }
}

#if DEBUG
#Preview("RouteUnavailableView") {
    RouteUnavailableView(title: "Tasks")
        .frame(width: 640, height: 360)
}
#endif
