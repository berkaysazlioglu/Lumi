import SwiftUI

/// Segmented seçim grubu (v1 `.settings-theme-btn` grubu): pasif bgDeep, aktif
/// accent kenarlık + accent metin + soluk accent zemin; disabled %40 soluk.
struct LumiSegmented<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let label: String
        var isEnabled = true
        var id: String { label }
    }

    let options: [Option]
    @Binding var selection: Value

    private static var activeBackground: Color { Theme.accentVivid.opacity(0.1) }

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            ForEach(options) { option in
                segment(option)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func segment(_ option: Option) -> some View {
        let isActive = selection == option.value
        return Button {
            if option.isEnabled { selection = option.value }
        } label: {
            Text(option.label)
                .font(Theme.Typography.bodyMono)
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.vertical, Theme.Spacing.md)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.md)
                        .stroke(
                            isActive ? Theme.accentVivid : Theme.border,
                            lineWidth: Theme.Stroke.hairline
                        )
                )
        }
        // Seçili olmayan seçenek hover'da aydınlanır (önceden tepkisizdi);
        // pasif seçenek `HoverButtonStyle` gereği aydınlanmaz.
        .buttonStyle(HoverButtonStyle(
            foreground: isActive ? Theme.accentPrimary : Theme.textSecondary,
            hoverForeground: isActive ? Theme.accentPrimary : Theme.textPrimary,
            background: isActive ? Self.activeBackground : Theme.bgDeep,
            hoverBackground: isActive ? Self.activeBackground : Theme.bgElevated,
            cornerRadius: Theme.Radius.md
        ))
        .disabled(!option.isEnabled)
        .opacity(option.isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

#if DEBUG
#Preview("LumiSegmented") {
    LumiSegmented(
        options: [
            .init(value: "auto", label: "Auto"),
            .init(value: "fit", label: "Fit"),
            .init(value: "scroll", label: "Scroll", isEnabled: false),
        ],
        selection: .constant("auto")
    )
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
