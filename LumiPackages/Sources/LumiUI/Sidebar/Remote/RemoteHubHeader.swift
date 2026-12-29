import LumiKit
import SwiftUI

/// Hub başlığı satırı: cihaz ikonu · ad, sağda durum ve (bağlıyken) ağacın oku.
/// Proje başlığıyla aynı ailedendir: aynı yükseklik, hover zemini ve hover'da beliren
/// `⋯`. Düğme durum etiketinin yerini alır; yoksa dar panelde ada yer kalmazdı.
struct RemoteHubHeader: View {
    let name: String
    /// Adresle eklenen hub: aynı Mac sunucuda da görünüyorsa iki satır yan yanadır (karar 216).
    let isDirect: Bool
    let status: RemoteHubStatus
    /// `nil` → açılıp kapanan bir ağaç yok, ok çizilmez.
    let isCollapsed: Bool?
    let help: String
    /// `nil` → tıkın yapacağı iş yok: satır düğme değildir ve hover'da aydınlanmaz.
    let action: (() -> Void)?
    let showMenu: () -> Void

    @FocusState private var isMenuFocused: Bool

    var body: some View {
        HoverReader { isHovering in
            let showsMenuButton = isHovering || isMenuFocused
            SidebarRowButton(accessibilityLabel: "\(name), \(status.label)", action: action) {
                label(showsStatus: !showsMenuButton)
            }
            .background(isHovering && action != nil ? Theme.bgElevated : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
            .overlay(alignment: .trailing) {
                menuButton
                    .opacity(showsMenuButton ? 1 : 0)
                    .padding(.trailing, Self.trailingColumns)
            }
            .animation(Theme.Motion.quickEase, value: showsMenuButton)
        }
        .help(help)
    }

    private func label(showsStatus: Bool) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "desktopcomputer")
                .font(Theme.Typography.ui(.body))
                .foregroundStyle(isUnavailable ? Theme.textMuted : Theme.textSecondary)
                .accessibilityHidden(true)
            Text(name)
                .font(Theme.Typography.mono(.body, weight: .semibold))
                .foregroundStyle(isUnavailable ? Theme.textMuted : Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            if isDirect {
                Text("LAN")
                    .font(Theme.Typography.captionMono)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            Text(status.label)
                .font(Theme.Typography.captionMono)
                .foregroundStyle(status.tone == .refused ? Theme.error : Theme.textMuted)
                .fixedSize()
                .opacity(showsStatus ? 1 : 0)
        }
        .padding(.leading, Theme.Spacing.xs)
        .padding(.trailing, Self.trailingColumns + Theme.Spacing.xs)
        .overlay(alignment: .trailing) { trailingGlyphs }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: SidebarHeaderMetrics.rowHeight)
        .contentShape(Rectangle())
    }

    /// Durum göstergesi ve ok sabit kolonlardadır (ok yokken yeri boş kalır): hub'ların
    /// noktaları alt alta gelir.
    private var trailingGlyphs: some View {
        HStack(spacing: 0) {
            statusGlyph.frame(width: Self.statusColumn)
            Image(systemName: isCollapsed == true ? "chevron.right" : "chevron.down")
                .font(Theme.Typography.captionMono)
                .foregroundStyle(Theme.textMuted)
                .opacity(isCollapsed == nil ? 0 : 1)
                .frame(width: Theme.Spacing.xl)
        }
        .padding(.trailing, Theme.Spacing.xs)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var statusGlyph: some View {
        if status.isBusy {
            LumiSpinner(size: .caption, color: status.color, label: status.label)
        } else {
            Circle().fill(status.color).frame(width: Theme.Spacing.sm, height: Theme.Spacing.sm)
        }
    }

    private var menuButton: some View {
        IconButton(
            systemName: "ellipsis", label: "Hub actions for \(name)",
            size: .label, side: Theme.Spacing.xxl, action: showMenu
        )
        .focused($isMenuFocused)
    }

    /// Sunucudan görülen ve şu an kapalı olan hub: bağlanılamaz.
    private var isUnavailable: Bool { action == nil && status.tone == .inactive && !status.isBusy }

    private static var statusColumn: CGFloat { Theme.Spacing.xl }
    private static var trailingColumns: CGFloat { statusColumn + Theme.Spacing.xl + Theme.Spacing.xs }
}

#if DEBUG
#Preview("RemoteHubHeader") {
    let build = RemoteHubInfo(id: "build", name: "Build Mac", isOnline: true)
    let lan = RemoteHubInfo(id: "lan", name: "Studio", isOnline: false, address: "192.168.1.20:47600")
    VStack(spacing: Theme.Spacing.xxs) {
        RemoteHubHeader(name: "Build Mac", isDirect: false, status: .init(hub: build, link: .connected),
                        isCollapsed: false, help: "", action: {}, showMenu: {})
        RemoteHubHeader(name: "Studio", isDirect: true, status: .init(hub: lan, link: .disconnected),
                        isCollapsed: nil, help: "", action: {}, showMenu: {})
        RemoteHubHeader(name: "Studio", isDirect: true, status: .init(hub: lan, link: .waitingForHub),
                        isCollapsed: nil, help: "", action: nil, showMenu: {})
    }
    .padding(Theme.Spacing.lg)
    .frame(width: 300)
    .background(Theme.bgSurface)
}
#endif
