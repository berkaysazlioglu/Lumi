import SwiftUI

/// Composer'ın üstünde yüzen `/` ve `@` menülerinin ortak kutusu (karar 214):
/// kutuyla aynı genişlik, seçili satır görünür kalır. Tuşlar metin alanından
/// gelir (`ComposerTextView.onMenuKey`); tık odağı metinden almaz.
struct TerminalChatPickerMenu<Rows: View>: View {
    let label: String
    /// Seçili satırın kimliği.
    let selectedID: String?
    @ViewBuilder let rows: Rows

    @Environment(\.chatCardHeight) private var cardHeight

    /// Alçak kartta menü kartın üstünden taşmasın.
    private static var cardRatio: CGFloat { 0.5 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) { rows }
                    .padding(Theme.Spacing.xs)
            }
            .frame(maxHeight: min(Theme.Chat.Dock.menuMaxHeight, (cardHeight ?? .infinity) * Self.cardRatio))
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: selectedID) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
        .dockPanelChrome()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

struct TerminalChatPickerRow<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        // Hover seçimi DEĞİŞTİRMEZ: ↑↓ listeyi kaydırırken imlecin altından
        // geçen satır klavye seçimini çalardı.
        HoverReader { isHovering in
            Button(action: action) {
                content
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isSelected || isHovering ? Theme.Chat.menuHover : .clear,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.lg)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
