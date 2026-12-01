import SwiftUI

/// Tema uyumlu sayı adımlayıcı: `[ − | 13 px | + ]`.
///
/// Native `Stepper` sistem okları ve sistem mavisi basılı vurgusuyla Settings'in
/// koyu formunda yabancı duruyordu; değer etiketi de oklardan kopuk, ayrı bir
/// metin olarak yüzüyordu. Bu kontrol `LumiTextInput` / `LumiDropdown` ile aynı
/// kabuğu çizer (bgDeep, hairline kenarlık, `Theme.Radius.md`, aynı yükseklik);
/// uçlarda ilgili buton pasifleşir. VoiceOver'a tek ayarlanabilir öğe olarak
/// görünür (yukarı / aşağı kaydırma değeri değiştirir).
struct LumiStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    /// Değerin gösterimi (ör. `"13 px"`).
    var format: (Int) -> String = { "\($0)" }
    /// VoiceOver etiketi ve buton ipuçlarının öznesi.
    let label: String

    @Environment(\.isEnabled) private var isEnabled

    private static var buttonWidth: CGFloat { Theme.Row.control }
    /// "24 px" sığsın ve değer değişince kontrol genişliği oynamasın.
    private static var valueMinWidth: CGFloat { Theme.scaled(44) }

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", help: "Decrease \(label.lowercased())", delta: -step)
            separator
            Text(format(value))
                .font(Theme.Typography.bodyMono)
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .frame(minWidth: Self.valueMinWidth)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.md)
            separator
            stepButton("plus", help: "Increase \(label.lowercased())", delta: step)
        }
        // Butonlar ve ayraçlar değer metninin yüksekliğine uzar.
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.bgDeep)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(Theme.border, lineWidth: Theme.Stroke.hairline)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: apply(step)
            case .decrement: apply(-step)
            @unknown default: break
            }
        }
    }

    private var separator: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(width: Theme.Stroke.hairline)
            .frame(maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    private func stepButton(_ symbol: String, help: String, delta: Int) -> some View {
        let canStep = LumiStepper.stepped(value, by: delta, in: range) != value
        return Button { apply(delta) } label: {
            Image(systemName: symbol)
                .font(Theme.Typography.ui(.label, weight: .semibold))
                .frame(width: Self.buttonWidth)
                .frame(maxHeight: .infinity)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.textSecondary,
            hoverForeground: Theme.textPrimary,
            background: .clear,
            hoverBackground: Theme.bgElevated,
            cornerRadius: Theme.Radius.none
        ))
        .disabled(!canStep)
        // Uçtaki buton soluklaşır; kontrolün tamamı pasifse kabuk zaten soluk.
        .opacity(canStep || !isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .help(help)
    }

    private func apply(_ delta: Int) {
        let next = Self.stepped(value, by: delta, in: range)
        if next != value { value = next }
    }

    /// Bir adım sonrası değer, aralığa kırpılmış (saf). Aralık dışındaki bir
    /// başlangıç değeri (elle düzenlenmiş config) ilk adımda aralığa döner.
    static func stepped(_ value: Int, by delta: Int, in range: ClosedRange<Int>) -> Int {
        min(max(value + delta, range.lowerBound), range.upperBound)
    }
}

#if DEBUG
#Preview("LumiStepper") {
    VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
        LumiStepper(value: .constant(13), range: 10...24, format: { "\($0) px" }, label: "Font size")
        LumiStepper(value: .constant(10), range: 10...24, format: { "\($0) px" }, label: "At minimum")
        LumiStepper(value: .constant(13), range: 10...24, label: "Disabled").disabled(true)
    }
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
