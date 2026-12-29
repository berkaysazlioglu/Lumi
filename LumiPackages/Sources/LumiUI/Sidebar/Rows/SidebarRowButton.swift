import SwiftUI

/// Sidebar satırının birincil eylemi. `action == nil` iken satır düğme
/// değildir: tık yutulmaz, erişilebilirlikte düz bir öğe olarak okunur.
struct SidebarRowButton<Label: View>: View {
    let accessibilityLabel: String
    let action: (() -> Void)?
    @ViewBuilder let label: () -> Label

    var body: some View {
        if let action {
            Button(action: action, label: label)
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabel)
        } else {
            label()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
        }
    }
}
