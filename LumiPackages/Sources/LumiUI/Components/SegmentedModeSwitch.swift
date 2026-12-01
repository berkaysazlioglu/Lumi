import SwiftUI

/// Tam genişlikte, eşit bölmeli mod anahtarı (Orca `ToggleGroup` paritesi).
///
/// Native segmented `Picker` panelin koyu zemininde açık gri bir kutu gibi
/// duruyordu; bu anahtar tema token'larıyla çizilir: kap `bgElevated`,
/// seçili bölme `bgDeep` + `textPrimary`, diğerleri `textSecondary`.
/// Explorer (Names/Contents) ve Source Control (Changes/History) paylaşır.
struct SegmentedModeSwitch<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var help: ((Option) -> String)? = nil
    var accessibilityLabel = "Mode"

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            ForEach(options, id: \.self) { option in
                segment(option)
            }
        }
        .padding(Theme.Spacing.xxs)
        .background(Theme.bgElevated)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    /// Seçili olmayan bölme hover'da aydınlanır — modülün diğer
    /// kontrolleriyle aynı geri bildirim (önceden tepkisizdi).
    private func segment(_ option: Option) -> some View {
        let isActive = selection == option
        return Button { selection = option } label: {
            Text(title(option))
                .font(Theme.Typography.ui(.label, weight: isActive ? .medium : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.xs)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: isActive ? Theme.textPrimary : Theme.textSecondary,
            hoverForeground: Theme.textPrimary,
            // Seçili olmayanın hover'ı yalnız metindir: zemin seçili bölmenin
            // dilidir, hover'da onu taklit etmek seçim sanılırdı.
            background: isActive ? Theme.bgDeep : .clear,
            hoverBackground: isActive ? Theme.bgDeep : .clear,
            cornerRadius: Theme.Radius.sm
        ))
        .help(help?(option) ?? title(option))
        .accessibilityLabel(help?(option) ?? title(option))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}

#if DEBUG
#Preview("SegmentedModeSwitch") {
    SegmentedModeSwitch(
        options: ["Names", "Contents"],
        selection: .constant("Contents"),
        title: { $0 }
    )
    .frame(width: 280)
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
