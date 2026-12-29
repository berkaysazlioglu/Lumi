import LumiKit
import SwiftUI

/// Başlık satırlarının ortak ölçüsü: proje ve hub başlığı aynı yüksekliktedir.
enum SidebarHeaderMetrics {
    /// Eylem düğmesinin kenarı + üstte ve altta nefes payı.
    static var rowHeight: CGFloat { Theme.Spacing.xxl + Theme.Spacing.xxs * 2 }
}

/// Proje başlığında `⋯`'dan sonra gelen eylem düğmesi.
struct SidebarHeaderAction: Identifiable {
    let systemName: String
    /// Erişilebilirlik etiketi ve ipucu.
    let label: String
    var isEnabled = true
    let perform: () -> Void

    var id: String { systemName }
}

/// Proje başlığı satırı: ikon · ad · renk noktası, hover'da (ya da klavye
/// odağında) beliren eylemler, sağda aç/kapa oku. Yalnız değer ve closure alır;
/// yerel projeler (`ProjectsPanel`) ve uzak hub ağacı aynı satırı çizer.
///
/// `handle`: satırın zemininden hemen sonra, sağ tık yakalayıcısının ve menü
/// çapasının içinde uygulanan modifier — yerelde sürükleme tutamacı
/// (karar 163). Dıştan uygulansaydı tutamacın açılıp kapanması satırın
/// kimliğini (hover, odak, açık menü) sıfırlardı.
struct SidebarProjectHeader<Handle: ViewModifier>: View {
    private let icon: ProjectIcon
    private let name: String
    private let color: ProjectColor?
    private let isCollapsed: Bool
    private let onToggle: () -> Void
    private let actions: [SidebarHeaderAction]
    private let menu: SidebarRowMenu?
    private let handle: Handle

    @FocusState private var focusedAction: String?

    /// `menu` verilirse sağ tıkta ve eylemlerin başındaki `⋯` düğmesinde açılır.
    init(
        icon: ProjectIcon,
        name: String,
        color: ProjectColor? = nil,
        isCollapsed: Bool,
        onToggle: @escaping () -> Void,
        actions: [SidebarHeaderAction] = [],
        menu: SidebarRowMenu? = nil,
        handle: Handle = EmptyModifier()
    ) {
        self.icon = icon
        self.name = name
        self.color = color
        self.isCollapsed = isCollapsed
        self.onToggle = onToggle
        self.actions = actions
        self.menu = menu
        self.handle = handle
    }

    private static var menuActionID: String { "menu" }

    var body: some View {
        HoverReader { isHovering in
            HStack(spacing: 0) {
                title
                actionButtons(isVisible: isHovering || focusedAction != nil)
                chevron
            }
            // Ajan satırlarıyla aynı hover zemini: satırın tıklanabilir (ve
            // sürüklenebilir) olduğu imleç gelince belli olur.
            .background(isHovering ? Theme.bgElevated : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
            .modifier(handle)
        }
        .sidebarRowMenu(menu)
    }

    /// Düğme değil: `Button` fareyi izleyip başlığın sürüklenmesini
    /// engelliyordu (`sidebarRowAction`).
    private var title: some View {
        HStack(spacing: Theme.Spacing.sm) {
            ProjectIconView(icon: icon, size: .body, color: Theme.accentPrimary)
            Text(name)
                .font(Theme.Typography.mono(.body, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let color {
                ProjectColorDot(color: Theme.projectColor(color))
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, Theme.Spacing.xs)
        .padding(.trailing, Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: SidebarHeaderMetrics.rowHeight)
        .sidebarRowAction(perform: onToggle)
        .accessibilityLabel("Toggle workspaces for \(name)")
    }

    private func actionButtons(isVisible: Bool) -> some View {
        HStack(spacing: Theme.Spacing.xxs) {
            if let menu {
                IconButton(
                    systemName: "ellipsis", label: "Project actions for \(name)",
                    size: .label, side: Theme.Spacing.xxl
                ) {
                    menu.present()
                }
                .focused($focusedAction, equals: Self.menuActionID)
            }
            ForEach(actions) { action in
                IconButton(
                    systemName: action.systemName, label: action.label,
                    size: .label, side: Theme.Spacing.xxl, action: action.perform
                )
                .disabled(!action.isEnabled)
                .focused($focusedAction, equals: action.id)
            }
        }
        .opacity(isVisible ? 1 : 0)
        .animation(Theme.Motion.quickEase, value: isVisible)
    }

    private var chevron: some View {
        Button(action: onToggle) {
            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                .font(Theme.Typography.captionMono)
                .foregroundStyle(Theme.textMuted)
                .frame(width: Theme.Spacing.xl)
                .padding(.leading, Theme.Spacing.sm)
                .padding(.trailing, Theme.Spacing.xs)
                .frame(height: SidebarHeaderMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }
}

#if DEBUG
#Preview("SidebarProjectHeader") {
    VStack(spacing: Theme.Spacing.xxs) {
        SidebarProjectHeader(icon: .default, name: "Lumi", color: .teal, isCollapsed: false, onToggle: {})
        SidebarProjectHeader(
            icon: .emoji("🚀"), name: "Rocket", isCollapsed: true, onToggle: {},
            actions: [SidebarHeaderAction(systemName: "plus", label: "Create workspace for Rocket") {}],
            menu: SidebarRowMenu(isPresented: .constant(false)) { [] }
        )
    }
    .padding(Theme.Spacing.lg)
    .frame(width: 300)
    .background(Theme.bgSurface)
}
#endif
