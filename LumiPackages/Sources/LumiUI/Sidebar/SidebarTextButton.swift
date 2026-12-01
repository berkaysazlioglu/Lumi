import SwiftUI

/// Projects panelinin satır içi küçük metin butonu (`Show`, `Open`, `Retry`,
/// `Dismiss` …): satırın mono dilinde, hover zeminli. Sistem butonları dar
/// panelde gri kapsüller olarak taşıyordu; `LumiActionButton` ise modal
/// ölçüsündedir. Birincil eylem accent renktedir.
struct SidebarTextButton: View {
    let title: String
    var isPrimary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Typography.captionMono)
                .lineLimit(1)
                .padding(.horizontal, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.xxs)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: isPrimary ? Theme.accentPrimary : Theme.textSecondary,
            hoverForeground: Theme.textPrimary,
            cornerRadius: Theme.Radius.sm
        ))
    }
}

#if DEBUG
#Preview("SidebarTextButton") {
    HStack(spacing: Theme.Spacing.xs) {
        SidebarTextButton(title: "Open", isPrimary: true) {}
        SidebarTextButton(title: "Dismiss") {}
    }
    .padding(Theme.Spacing.lg)
    .background(Theme.bgSurface)
}
#endif
