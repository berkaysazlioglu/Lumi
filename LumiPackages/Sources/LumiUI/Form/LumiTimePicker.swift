import SwiftUI

/// Tema uyumlu saat seçici: `[09 ⌄] : [30 ⌄]` (24 saat).
///
/// Native `DatePicker(.hourAndMinute)` sistem kabuğu, sistem mavisi segment
/// vurgusu ve yerel ayara göre değişen AM/PM düzeniyle Settings'in mono
/// formunda yabancı duruyordu. İki `LumiDropdown`'dan kurulur: saatler
/// 00–23, dakikalar beşer beşer (seçili değer beşin katı değilse — elle
/// düzenlenmiş config — o da listede kalır, seçim boş görünmez). Listeler
/// açılınca seçili satıra kayar.
struct LumiTimePicker: View {
    @Binding var hour: Int
    @Binding var minute: Int

    private static var fieldWidth: CGFloat { Theme.scaled(76) }

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            LumiDropdown(
                options: Self.hourOptions.map { .init(value: $0, label: Self.twoDigits($0)) },
                selection: $hour,
                isSearchable: false,
                listWidth: Self.fieldWidth
            )
            .frame(width: Self.fieldWidth)
            .accessibilityLabel("Hour")
            Text(":")
                .font(Theme.Typography.mono(.body, weight: .semibold))
                .foregroundStyle(Theme.textMuted)
                .accessibilityHidden(true)
            LumiDropdown(
                options: Self.minuteOptions(including: minute).map { .init(value: $0, label: Self.twoDigits($0)) },
                selection: $minute,
                isSearchable: false,
                listWidth: Self.fieldWidth
            )
            .frame(width: Self.fieldWidth)
            .accessibilityLabel("Minute")
        }
    }

    /// Dakika listesinin adımı.
    static let minuteStep = 5

    static let hourOptions = Array(0...23)

    /// Beşer dakikalık adımlar; `current` adımda değilse sıralı yerine eklenir.
    static func minuteOptions(including current: Int) -> [Int] {
        var minutes = Array(stride(from: 0, to: 60, by: minuteStep))
        if (0..<60).contains(current), !minutes.contains(current) {
            minutes.append(current)
            minutes.sort()
        }
        return minutes
    }

    static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}

#if DEBUG
#Preview("LumiTimePicker") {
    LumiTimePicker(hour: .constant(9), minute: .constant(7))
        .padding(Theme.Spacing.xxl)
        .background(Theme.bgSurface)
}
#endif
