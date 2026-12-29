import SwiftUI

/// Remote chat'inin satır içi küçük metin butonu: turn şeridinde `Stop`, listenin
/// başında `Load earlier messages`.
///
/// Sistem `.borderless` / `.plain` butonları hover, basılı ve pasif durumu
/// göstermiyor, `.borderless` metni sistem vurgusuyla çiziyordu. Bu buton
/// durumlarını `HoverButtonStyle`'dan alır (karar 168); pasifken
/// `Theme.Interaction.disabledOpacity` ile soluklaşır. `LumiActionButton`
/// modal ölçüsündedir — ince şeritleri büyütürdü.
struct RemoteTextButton: View {
    enum Kind {
        /// Öne çıkan eylem: accent metin.
        case primary
        /// Kesen / durduran eylem: kırmızı metin, hover'da kırmızı zemin.
        case destructive
    }

    let title: String
    let kind: Kind
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Typography.mono(.label, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.xxs)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: foreground,
            hoverForeground: hoverForeground,
            background: .clear,
            hoverBackground: hoverBackground,
            cornerRadius: Theme.Radius.sm
        ))
        .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
    }

    private static let destructiveHoverOpacity = 0.2

    private var foreground: Color {
        switch kind {
        case .primary: Theme.accentPrimary
        case .destructive: Theme.error
        }
    }

    private var hoverForeground: Color {
        kind == .destructive ? Theme.error : Theme.textPrimary
    }

    private var hoverBackground: Color {
        kind == .destructive ? Theme.error.opacity(Self.destructiveHoverOpacity) : Theme.bgElevated
    }
}

#if DEBUG
#Preview("RemoteTextButton") {
    HStack(spacing: Theme.Spacing.md) {
        RemoteTextButton(title: "Load earlier messages", kind: .primary) {}
        RemoteTextButton(title: "Stop", kind: .destructive) {}
        RemoteTextButton(title: "Stopping…", kind: .destructive) {}.disabled(true)
    }
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
