import LumiState
import SwiftUI

/// Sohbetin sonuna dönen yuvarlak düğme (karar 214); yalnız dipten belirgin
/// uzaktayken görünür.
struct TerminalChatJumpButton: View {
    let navigator: TerminalChatNavigator
    /// Pencere eski bir yerde: sohbetin sonu listede bile değil.
    let hasLaterRows: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if navigator.isFarFromEnd || hasLaterRows {
                button.transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: Theme.Chat.jumpRise)))
            }
        }
        .animation(Theme.Motion.quickEase, value: navigator.isFarFromEnd || hasLaterRows)
    }

    private var button: some View {
        Button(action: action) {
            Image(systemName: "arrow.down")
                .font(Theme.Typography.ui(.base, weight: .medium))
                .frame(width: Theme.Chat.jumpSide, height: Theme.Chat.jumpSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.railText,
            hoverForeground: Theme.Chat.railText,
            background: Theme.Chat.surface,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Chat.jumpSide / 2
        ))
        .overlay(Circle().strokeBorder(Theme.Chat.floatingBorder, lineWidth: Theme.Stroke.hairline).allowsHitTesting(false))
        .shadow(color: .black.opacity(Theme.Chat.floatingShadowOpacity), radius: Theme.Spacing.xs, y: Theme.Stroke.hairline)
        .help("Jump to latest")
        .accessibilityLabel("Jump to latest")
    }
}

/// Metin kompozitörün üstünde zemine karışır. Düz zemin üstünde maskeyle aynı
/// görünür ama kaydırırken yeniden çizilmez.
struct TerminalChatBottomFade: View {
    var body: some View {
        LinearGradient(
            colors: [Theme.Chat.background.opacity(0), Theme.Chat.background], startPoint: .top, endPoint: .bottom
        )
        .frame(height: Theme.Chat.fadeHeight)
        .padding(.trailing, Theme.Chat.scrollerLane)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Okur yokken gelenlerin başladığı yer.
struct TerminalChatNewMarkerRow: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            Text("NEW")
                .font(Theme.Typography.ui(.label, weight: .semibold))
                .tracking(Theme.Typography.sectionTracking)
                .fixedSize()
            Rectangle()
                .fill(Theme.Chat.unread.opacity(Self.lineOpacity))
                .frame(height: Theme.Stroke.hairline)
        }
        .foregroundStyle(Theme.Chat.unread)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("New messages")
    }

    private static let lineOpacity = 0.5
}

/// Kullanıcı yazmaya başlayınca "NEW" çizgisini kaldırır. Taslağı yalnız bu boş
/// görünüm okur: tuş vuruşu listeyi çizdirmez.
struct TerminalChatDraftWatch: View {
    let composer: TerminalChatComposer
    let onTyping: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: composer.draft) { onTyping() }
            .accessibilityHidden(true)
    }
}
