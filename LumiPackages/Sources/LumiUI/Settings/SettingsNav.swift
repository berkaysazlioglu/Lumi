import SwiftUI

/// Settings panelinin sol dikey navigasyonu (Faz 7.3).
///
/// Karar 187 (Orca paritesi): sekmeler büyük harfli başlıkların altında
/// gruplanır (`SettingsTabGroup`); başlıksız `footer` grubu (About)
/// navigasyonun dibine sabittir. Gruplar küçük pencerede sığmazsa kayar,
/// dipteki grup yerinde kalır. Satırların üstünde imleç el olur.
struct SettingsNav: View {
    @Binding var selection: SettingsTab
    /// Dikkat noktası taşıyan sekmeler (karar 102: yeni sürüm → About).
    var badgedTabs: Set<SettingsTab> = []

    private var titledGroups: [SettingsTabGroup] {
        SettingsTabGroup.allCases.filter { $0.title != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Kaydırma yalnız sığmadığında (küçük pencere / büyük zoom).
            ViewThatFits(in: .vertical) {
                groups.frame(maxHeight: .infinity, alignment: .top)
                ScrollView { groups }
            }
            footer
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            ForEach(titledGroups, id: \.self) { group in
                groupView(group)
            }
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.xl)
    }

    private func groupView(_ group: SettingsTabGroup) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            if let title = group.title {
                Text(title.uppercased())
                    .font(Theme.Typography.mono(.label, weight: .semibold))
                    .tracking(Theme.Typography.sectionTracking)
                    .foregroundStyle(Theme.textMuted)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.bottom, Theme.Spacing.xs)
                    .accessibilityAddTraits(.isHeader)
            }
            items(group.tabs)
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Theme.border)
                .frame(height: Theme.Stroke.hairline)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                items(SettingsTabGroup.footer.tabs)
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.md)
        }
    }

    private func items(_ tabs: [SettingsTab]) -> some View {
        ForEach(tabs) { tab in
            SettingsNavItem(tab: tab, isActive: selection == tab, hasBadge: badgedTabs.contains(tab)) {
                selection = tab
            }
        }
    }
}

/// v1 `.settings-nav__item`: ikon + label; aktif soluk accent zemin + accent
/// metin + ince accent çerçeve (Orca `ring-1`).
private struct SettingsNavItem: View {
    let tab: SettingsTab
    let isActive: Bool
    let hasBadge: Bool
    let action: () -> Void

    var body: some View {
        HoverReader { isHovering in
            Button(action: action) {
                HStack(spacing: Theme.Spacing.md) {
                    Image(systemName: tab.icon)
                        .font(Theme.Typography.ui(.body))
                        .foregroundStyle(foreground(isHovering: isHovering))
                        .frame(width: Theme.Spacing.xl)
                        .accessibilityHidden(true)
                    Text(tab.title)
                        .font(Theme.Typography.mono(.base, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(foreground(isHovering: isHovering))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    if hasBadge {
                        Circle()
                            .fill(Theme.warning)
                            .frame(width: Theme.Spacing.sm, height: Theme.Spacing.sm)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .background(background(isHovering: isHovering))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
                .overlay {
                    if isActive {
                        RoundedRectangle(cornerRadius: Theme.Radius.md)
                            .stroke(Theme.accentVivid.opacity(0.25), lineWidth: Theme.Stroke.hairline)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
        }
        .accessibilityLabel(hasBadge ? "\(tab.title), update available" : tab.title)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    private func foreground(isHovering: Bool) -> Color {
        if isActive { return Theme.accentPrimary }
        return isHovering ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(isHovering: Bool) -> Color {
        if isActive { return Theme.accentVivid.opacity(0.1) }
        return isHovering ? Theme.bgElevated : Color.clear
    }
}

#if DEBUG
#Preview("SettingsNav") {
    SettingsNav(selection: .constant(.terminal), badgedTabs: [.about])
        .frame(width: 220, height: 560)
        .background(Theme.bgSurface)
}
#endif
