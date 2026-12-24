import SwiftUI

/// Tema uyumlu açılır menü (Orca dropdown paritesi).
///
/// Native `Menu`/`NSMenu` sistem görünümüyle açılıyordu ve koyu panelin
/// içinde yabancı duruyordu (Explorer görünüm seçenekleri şikâyeti). Bu menü
/// `.popover` içinde kendi satırlarını çizer: eylem, onay işaretli toggle,
/// bölüm başlığı, ayraç ve alt menü. Renk ve ölçüler `PopoverMenuStyle`'dan gelir.
///
/// Alt menü (karar 93): satırın üstüne gelince sağda ikinci bir `PopoverMenu`
/// açılır; başka bir satıra gelinince kapanır. Satırdan çıkmak (alt menüye
/// geçmek) kapatmaz — alt popover ayrı bir penceredir.
struct PopoverMenu: View {
    enum Item {
        case action(String, icon: String? = nil, isDestructive: Bool = false, isEnabled: Bool = true, action: () -> Void)
        /// `font`: satır başlığını kendi yüzüyle çizer (font ailesi seçicisinin
        /// önizlemesi); `nil` → menünün yüzü.
        case toggle(String, isOn: Bool, isEnabled: Bool = true, font: Font? = nil, action: () -> Void)
        case section(String)
        case divider
        /// Tıklanamayan bilgi satırı (yükleniyor / hata / sonuç yok).
        case note(String)
        /// Hover'da sağda açılan alt menü; içindeki eylem ana menüyü de kapatır.
        case submenu(String, icon: String? = nil, isEnabled: Bool = true, items: [Item])
    }

    let items: [Item]
    /// Bir eylem seçilince popover'ı kapatmak için.
    var dismiss: () -> Void = {}
    /// `nil` → içerik kadar genişler (uzun dal adlarının kırpılmaması için).
    var width: CGFloat? = PopoverMenu.width

    static var width: CGFloat { Theme.scaled(220) }

    /// Açık alt menünün `items` içindeki konumu.
    @State private var openSubmenu: Int?
    @Environment(\.popoverMenuStyle) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxxs) {
            // Konum bazlı kimlik: menü içeriği sabit sırada gelir, ayraçların adı yok.
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                // Açık kimlik: saran `ScrollViewReader` seçili satıra kayabilsin
                // (`LumiDropdown`).
                row(item, index: index).id(index)
            }
        }
        .padding(Theme.Spacing.sm)
        .frame(width: width)
        .frame(minWidth: width == nil ? Self.width : nil, alignment: .leading)
        .background(style.background)
    }

    @ViewBuilder
    private func row(_ item: Item, index: Int) -> some View {
        switch item {
        case .submenu(let title, let icon, let isEnabled, let items):
            PopoverSubmenuRow(
                title: title, icon: icon, isEnabled: isEnabled,
                isOpen: Binding(
                    get: { openSubmenu == index },
                    set: { openSubmenu = $0 ? index : (openSubmenu == index ? nil : openSubmenu) }
                ),
                items: items, dismiss: dismiss
            )
        default:
            plainRow(item)
                .onHover { if $0 { openSubmenu = nil } }
        }
    }

    @ViewBuilder
    private func plainRow(_ item: Item) -> some View {
        switch item {
        case .submenu:
            EmptyView()
        case .action(let title, let icon, let isDestructive, let isEnabled, let action):
            PopoverMenuRow(
                title: title, icon: icon, trailingCheck: nil,
                isDestructive: isDestructive, isEnabled: isEnabled
            ) { dismiss(); action() }
        case .toggle(let title, let isOn, let isEnabled, let font, let action):
            PopoverMenuRow(
                title: title, icon: nil, trailingCheck: isOn,
                isDestructive: false, isEnabled: isEnabled, titleFont: font, action: action
            )
        case .section(let title):
            Text(style.uppercasesSections ? title.uppercased() : title)
                .font(style.sectionFont)
                .tracking(style.sectionTracking)
                .foregroundStyle(style.mutedText)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.sm)
                .padding(.bottom, Theme.Spacing.xxs)
        case .note(let text):
            Text(text)
                .font(style.noteFont)
                .foregroundStyle(style.mutedText)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
        case .divider:
            Rectangle()
                .fill(style.divider)
                .frame(height: Theme.Stroke.hairline)
                .padding(.vertical, Theme.Spacing.xs)
        }
    }
}

private struct PopoverMenuRow: View {
    let title: String
    let icon: String?
    /// `nil` → eylem satırı; değer → toggle satırı (işaret sağda).
    let trailingCheck: Bool?
    let isDestructive: Bool
    let isEnabled: Bool
    /// Başlığın kendi yüzü (font önizlemesi); `nil` → satırın yüzü.
    var titleFont: Font?
    let action: () -> Void

    @Environment(\.popoverMenuStyle) private var style

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.sm) {
                if let icon {
                    Image(systemName: icon)
                        .font(Theme.Typography.ui(.label))
                        .frame(width: Theme.Row.iconColumn)
                        .accessibilityHidden(true)
                }
                // `.font(nil)` ortam yüzünü silerdi: varsayılan satırın kendisi.
                Text(title)
                    .font(titleFont ?? style.rowFont)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let trailingCheck {
                    Image(systemName: "checkmark")
                        .font(Theme.Typography.ui(.caption, weight: .bold))
                        .opacity(trailingCheck ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .font(style.rowFont)
            .padding(.horizontal, Theme.Spacing.md)
            .frame(height: style.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            HoverButtonStyle(
                foreground: isDestructive ? style.destructive : style.text,
                hoverForeground: isDestructive ? style.destructive : style.text,
                background: .clear,
                hoverBackground: style.rowHover,
                cornerRadius: style.rowRadius
            )
        )
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .accessibilityAddTraits(trailingCheck == true ? .isSelected : [])
    }
}

/// Alt menü satırı: sağda chevron; hover ya da tık alt menüyü açar ve açıkken
/// satır vurgulu kalır.
private struct PopoverSubmenuRow: View {
    let title: String
    let icon: String?
    let isEnabled: Bool
    @Binding var isOpen: Bool
    let items: [PopoverMenu.Item]
    let dismiss: () -> Void

    @Environment(\.popoverMenuStyle) private var style

    var body: some View {
        HoverReader { isHovering in
            Button { isOpen = true } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    if let icon {
                        Image(systemName: icon)
                            .font(Theme.Typography.ui(.label))
                            .frame(width: Theme.Row.iconColumn)
                            .accessibilityHidden(true)
                    }
                    Text(title).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(Theme.Typography.ui(.caption, weight: .bold))
                        .foregroundStyle(style.mutedText)
                        .accessibilityHidden(true)
                }
                .font(style.rowFont)
                .foregroundStyle(style.text)
                .padding(.horizontal, Theme.Spacing.md)
                .frame(height: style.rowHeight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((isOpen || isHovering) && isEnabled ? style.rowHover : .clear)
                .clipShape(RoundedRectangle(cornerRadius: style.rowRadius))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onChange(of: isHovering) { _, hovering in
                if hovering && isEnabled { isOpen = true }
            }
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .popover(isPresented: $isOpen, arrowEdge: .trailing) {
            PopoverMenu(items: items, dismiss: dismiss)
        }
        .accessibilityLabel("\(title) submenu")
    }
}

#if DEBUG
#Preview("PopoverMenu") {
    PopoverMenu(items: [
        .action("New File…", icon: "doc.badge.plus", action: {}),
        .action("New Folder…", icon: "folder.badge.plus", action: {}),
        .section("View Mode"),
        .toggle("Unity Assets only", isOn: true, action: {}),
        .toggle("Show Dotfiles", isOn: false, action: {}),
        .divider,
        .action("Reveal Project in Finder", icon: "folder", action: {}),
    ])
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
