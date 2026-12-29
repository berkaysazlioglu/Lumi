import SwiftUI

/// Projects panelinin proje olmayan bölüm başlığı (`Other`): ikon · ad · sayı,
/// sağda aç/kapa oku. Başlığın tamamı açıp kapatır.
///
/// `accessory` okun soluna, başlık düğmesinin DIŞINA bindirilir: kendi tıkını
/// kendisi alır, çevresindeki boşluk başlığa kalır. Yazıya yer ayırmaz —
/// başlık kısa ve sabit bir metindir.
struct SidebarSectionHeader<Accessory: View>: View {
    private let systemImage: String
    private let title: String
    private let count: Int?
    private let isCollapsed: Bool
    private let help: String
    private let accessibilityLabel: String
    private let onToggle: () -> Void
    private let accessory: () -> Accessory

    init(
        systemImage: String,
        title: String,
        count: Int? = nil,
        isCollapsed: Bool,
        help: String,
        accessibilityLabel: String,
        onToggle: @escaping () -> Void,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.count = count
        self.isCollapsed = isCollapsed
        self.help = help
        self.accessibilityLabel = accessibilityLabel
        self.onToggle = onToggle
        self.accessory = accessory
    }

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: systemImage)
                    .foregroundStyle(Theme.textMuted)
                    .accessibilityHidden(true)
                Text(title)
                    .font(Theme.Typography.mono(.body, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                if let count {
                    Text("\(count)")
                        .font(Theme.Typography.captionMono)
                        .foregroundStyle(Theme.textMuted)
                }
                Spacer(minLength: 0)
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(Theme.Typography.captionMono)
                    .foregroundStyle(Theme.textMuted)
                    .frame(width: Self.chevronSide, height: Self.chevronSide)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.vertical, Theme.Spacing.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .overlay(alignment: .trailing) {
            accessory()
                .padding(.trailing, Self.chevronSide + Theme.Spacing.xs + Theme.Spacing.sm)
        }
    }

    private static var chevronSide: CGFloat { Theme.Spacing.xl }
}

#if DEBUG
#Preview("SidebarSectionHeader") {
    VStack(alignment: .leading, spacing: 0) {
        SidebarSectionHeader(
            systemImage: "tray", title: "Other", count: 2, isCollapsed: false,
            help: "Terminals outside projects", accessibilityLabel: "Hide", onToggle: {}
        ) {
            IconButton(systemName: "plus", label: "Add") {}
        }
    }
    .padding(Theme.Spacing.lg)
    .frame(width: 300)
    .background(Theme.bgSurface)
}
#endif
