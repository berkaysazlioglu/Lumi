import SwiftUI

/// Top bar'daki gösterge çipi: glyph + kısa değer ("15%", "$1.69").
///
/// Kullanım (karar 32) ve DeepSeek bakiye (karar 75) göstergeleri aynı çipi
/// ayrı ayrı çiziyordu ve ikisi de `.plain` butondu — bar'daki diğer her
/// kontrol hover'da aydınlanırken bu ikisi tıklanabilir olduklarını
/// söylemiyordu. Hover'da zemin bir ton yükselir, çerçeve belirginleşir.
struct TopBarIndicatorChip<Glyph: View>: View {
    let text: String
    let tint: Color
    @ViewBuilder let glyph: () -> Glyph

    var body: some View {
        HoverReader { isHovering in
            // 5pt: ölçek dışı ara değer (v1 paritesi korunuyor).
            HStack(spacing: Theme.scaled(5)) {
                glyph()
                Text(text)
                    // 11.5pt → ölçekte `label` (11); yuvarlama asla büyütmez.
                    .font(Theme.Typography.mono(.label, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .frame(height: TopBarMetrics.controlHeight)
            .background(isHovering ? Theme.bgDeep : Theme.bgElevated)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md)
                    .stroke(isHovering ? Theme.textMuted : Theme.border, lineWidth: Theme.Stroke.hairline)
            )
            .contentShape(Rectangle())
        }
    }
}

/// Gösterge popover'larının manuel yenileme butonu.
///
/// `IconButton` değil: yükleme sırasında ikonun yerini bir `ProgressView`
/// alır. Anti-spam beklemesi (`availableAt`) bittiği an kendini yeniden
/// çizer — `canRefresh` zamana bağlıdır ama zaman gözlemlenmez; popover
/// açıkken buton bekleme dolduktan sonra da soluk kalıyordu.
struct IndicatorRefreshButton: View {
    let isLoading: Bool
    /// Beklemenin bittiği an; bekleme yoksa nil.
    let availableAt: Date?
    /// Verilen anda yenilenebilir mi (store'un `canRefresh(at:)`'i).
    let canRefresh: (Date) -> Bool
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        TimelineView(.explicit(availableAt.map { [$0] } ?? [])) { context in
            // Tik anında `context.date` tam olarak `availableAt`'tir (erken
            // gelen bir çizim yeniden tik üretmez, butonu soluk bırakırdı);
            // ilk çizimde ise duvar saati geçerlidir.
            button(isEnabled: canRefresh(max(context.date, Date())))
        }
    }

    private func button(isEnabled: Bool) -> some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(Theme.Typography.ui(.body, weight: .semibold))
                }
            }
            .frame(width: TopBarMetrics.controlHeight, height: TopBarMetrics.controlHeight)
            .foregroundStyle(isEnabled ? Theme.accentPrimary : Theme.textMuted)
            .background(Theme.bgSurface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel)
        .help(helpText(isEnabled: isEnabled))
    }

    private func helpText(isEnabled: Bool) -> String {
        if isEnabled { return "Refresh" }
        return isLoading ? "Refreshing…" : "Too frequent — wait a bit"
    }
}
