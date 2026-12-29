import SwiftUI

/// Bölümün altındaki dizin satırı: klasör ikonu + kısaltılmış yol.
struct SidebarLocationRow: View {
    let label: String
    let help: String
    let accessibilityLabel: String
    /// `nil` → satır tıklanmaz ve hover zemini çizilmez.
    let action: (() -> Void)?
    var menu: SidebarRowMenu?

    var body: some View {
        HoverReader { isHovering in
            let isHighlighted = isHovering && action != nil
            SidebarRowButton(accessibilityLabel: accessibilityLabel, action: action) {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "folder")
                        .foregroundStyle(Theme.textMuted)
                        .accessibilityHidden(true)
                    Text(label)
                        .font(Theme.Typography.labelMono)
                        .foregroundStyle(isHighlighted ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.leading, Theme.Spacing.xl)
                .padding(.trailing, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.xs)
                .background(isHighlighted ? Theme.bgElevated : Color.clear)
                .contentShape(Rectangle())
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .help(help)
        .sidebarRowMenu(menu)
    }
}

#if DEBUG
#Preview("SidebarLocationRow") {
    SidebarLocationRow(label: "~/Desktop", help: "~/Desktop", accessibilityLabel: "Show terminals in ~/Desktop", action: {})
        .padding(Theme.Spacing.lg)
        .frame(width: 300)
        .background(Theme.bgSurface)
}
#endif
