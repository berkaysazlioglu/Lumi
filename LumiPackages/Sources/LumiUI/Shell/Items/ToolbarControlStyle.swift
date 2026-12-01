import SwiftUI

/// Üretim bölgesinin çerçeveli/dolgusuz kontrol dili — `Files` (karar 107),
/// `Start App` / `Actions` (karar 96) ve `Edit` (karar 97) aynı dili konuşur,
/// mor birincil CTA (New <Provider>) ile yarışmaz. Üç öğe aynı etiketi, hover
/// stilini ve çerçeveyi ayrı ayrı yazıyordu; ölçüler burada tek yerdedir.
enum ToolbarControlStyle {
    /// Hover'da yükselen zemin, çerçevenin köşesiyle aynı yarıçap.
    ///
    /// `accent` verilirse (Edit modundaki `Done`) etiket o renkte kalır. Renk
    /// stile verilmelidir: `HoverButtonStyle` ön planı etiketin İÇİNDE
    /// uyguladığı için butonun dışındaki `.foregroundStyle` hiç görünmüyordu.
    static func outlined(accent: Color? = nil) -> HoverButtonStyle {
        HoverButtonStyle(
            foreground: accent ?? Theme.textSecondary,
            hoverForeground: accent ?? Theme.textPrimary,
            hoverBackground: Theme.bgElevated,
            cornerRadius: Theme.Radius.md
        )
    }
}

/// Kontrolün etiketi: ikon + (yoğunluk izin veriyorsa) metin + (açılır
/// listeyse) chevron. Metin düştüğünde anlam `help`/`accessibilityLabel`'da
/// kalır — çağıran ikisini de verir.
struct ToolbarControlLabel: View {
    let icon: String
    let title: String
    var showsTitle = true
    var hasChevron = false

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(Theme.Typography.ui(.caption, weight: .semibold))
                .accessibilityHidden(true)
            if showsTitle {
                Text(title)
                    .font(Theme.Typography.mono(.label, weight: .medium))
                    .lineLimit(1)
            }
            if hasChevron {
                ToolbarChevron()
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(height: TopBarMetrics.controlHeight)
        .contentShape(Rectangle())
    }
}

/// Açılır listeyi işaret eden küçük chevron.
struct ToolbarChevron: View {
    var body: some View {
        Image(systemName: "chevron.down")
            .font(Theme.Typography.ui(.micro, weight: .bold))
            .accessibilityHidden(true)
    }
}

extension View {
    /// Kontrolün hairline çerçevesi; tıklamayı yutmaz.
    func toolbarControlOutline(_ color: Color = Theme.border) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .strokeBorder(color, lineWidth: Theme.Stroke.hairline)
                .allowsHitTesting(false)
        )
    }
}
