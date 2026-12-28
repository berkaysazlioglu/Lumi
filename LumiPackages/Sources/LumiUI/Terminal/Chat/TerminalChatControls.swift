import LumiKit
import LumiState
import SwiftUI

/// Chat'in alt yüzeylerinin ortak küçük kontrolleri (karar 211, 214): Orca'nın
/// nötr dilinde — birincil düğme beyaza yakın, gerisi soluk zeminli.

/// Kart ve satır içi metin düğmesi.
struct TerminalChatTextButton: View {
    enum Kind {
        case primary
        /// Kabartılmış gri zemin.
        case secondary
        /// Zeminsiz; hover'da belirir.
        case ghost
    }

    let title: String
    var icon: String?
    var kind = Kind.secondary
    var isTall = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.xs) {
                if let icon {
                    Image(systemName: icon)
                        .font(Theme.Chat.caption)
                        .accessibilityHidden(true)
                }
                Text(title).lineLimit(1)
            }
            .font(Theme.Chat.Dock.control.weight(.medium))
            .padding(.horizontal, isTall ? Theme.Spacing.lg : Theme.Spacing.md)
            .frame(height: isTall ? Theme.Chat.Dock.controlSide : Theme.Chat.Dock.chipHeight)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: foreground,
            hoverForeground: kind == .primary ? Theme.Chat.accentForeground : Theme.Chat.textStrong,
            background: background,
            hoverBackground: kind == .primary ? Theme.Chat.accent.opacity(Self.primaryHoverOpacity) : Theme.Chat.hover,
            cornerRadius: Theme.Radius.lg
        ))
        .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .fixedSize()
    }

    private static let primaryHoverOpacity = 0.9

    private var foreground: Color {
        switch kind {
        case .primary: Theme.Chat.accentForeground
        case .secondary: Theme.Chat.textStrong
        case .ghost: Theme.Chat.textSecondary
        }
    }

    private var background: Color {
        switch kind {
        case .primary: Theme.Chat.accent
        case .secondary: Theme.Chat.Dock.button
        case .ghost: .clear
        }
    }
}

/// Zeminsiz kare ikon düğmesi; hover'da gri zemin.
struct TerminalChatIconButton: View {
    let systemName: String
    let label: String
    var side: CGFloat = Theme.Chat.Dock.toolSide
    var size: Theme.Typography.Size = .body
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(Theme.Typography.ui(size, weight: .medium))
                .frame(width: side, height: side)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textMuted,
            hoverForeground: Theme.Chat.textStrong,
            background: .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Radius.lg
        ))
        .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Kart içi metin girişi; 1…`maxLines` satır büyür, ↩ gönderir.
struct TerminalChatField: View {
    let placeholder: String
    @Binding var text: String
    let onSubmit: () -> Void

    var body: some View {
        TextField("", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .labelsHidden()
            .accessibilityLabel(placeholder)
            .foregroundStyle(Theme.Chat.textStrong)
            .lineLimit(1...Theme.Chat.fieldMaxLines)
            .onSubmit(onSubmit)
            .chatPlaceholder(placeholder, isShown: text.isEmpty)
            .font(Theme.Chat.body)
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.md)
            .background(Theme.Chat.Dock.field, in: RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius)
                    .strokeBorder(Theme.Chat.Dock.fieldBorder, lineWidth: Theme.Stroke.hairline)
            )
    }
}

/// Composer'ın üstündeki bildirim kutusu.
struct TerminalChatNotice: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Theme.Chat.error)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(Theme.Chat.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            TerminalChatIconButton(systemName: "xmark", label: "Dismiss", side: Theme.Chat.Dock.glyphColumn, size: .caption, action: onDismiss)
        }
        .font(Theme.Chat.Dock.control)
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.sm)
        .background(Theme.Chat.popover, in: RoundedRectangle(cornerRadius: Theme.Radius.lg))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .strokeBorder(Theme.Chat.error.opacity(Self.borderOpacity), lineWidth: Theme.Stroke.hairline)
        )
        .accessibilityElement(children: .contain)
    }

    private static let borderOpacity = 0.3
}

/// İçeriği kadar yüksek, `maxHeight`'tan sonra kayan alan. Küçük kartta
/// (grid) sınır kartın boyuyla iner: kart taşmaz, butonlar ekranda kalır.
struct TerminalChatBoundedScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content

    @Environment(\.chatCardHeight) private var cardHeight

    var body: some View {
        ScrollView(.vertical) { content }
            .frame(maxHeight: min(maxHeight, (cardHeight ?? .infinity) * Theme.Chat.boundedScrollFraction))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Chat stilinde markdown (plan, yan sorunun cevabı).
struct TerminalChatMarkdown: View {
    let id: String
    let text: String
    let documents: TerminalChatDocumentCache

    @Shell private var shell

    var body: some View {
        MarkdownBlocksView(
            blocks: documents.document(id: id, text: text, parser: shell.markdownParser).blocks,
            context: context,
            spacing: Theme.Spacing.md
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var context: MarkdownRenderContext {
        var context = MarkdownRenderContext(highlighter: shell.highlighter)
        context.size = .body
        context.style = .chat
        context.showsCodeCopy = true
        return context
    }
}

extension View {
    /// Composer ve kart kutusu: 14pt köşe, `#272727` zemin, ince kenarlık.
    /// `joinsAbove`: üstündeki kutuya yapışıktır, üst köşeleri düzdür.
    func composerChrome(border: Color = Theme.Chat.composerBorder, joinsAbove: Bool = false) -> some View {
        let radius = Theme.Chat.Dock.radius
        let top = joinsAbove ? Theme.Radius.none : radius
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: radius, bottomTrailingRadius: radius, topTrailingRadius: top
        )
        return background(Theme.Chat.composer, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: Theme.Stroke.hairline))
    }

    /// Metin alanının ipucu yazısı. Sisteminki pencere görünümüne göre
    /// renklenir, chat zeminine göre değil.
    func chatPlaceholder(_ text: String, isShown: Bool) -> some View {
        background(alignment: .leading) {
            if isShown {
                Text(text)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Yüzen menü ve panellerin kutusu.
    func dockPanelChrome() -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius)
        return background(Theme.Chat.popover, in: shape)
            .overlay(shape.strokeBorder(Theme.Chat.Dock.separator, lineWidth: Theme.Stroke.hairline))
            .shadow(color: .black.opacity(Theme.Chat.Dock.shadowOpacity), radius: Theme.Spacing.lg, y: Theme.Spacing.xs)
    }
}

// MARK: - Satırların ait olduğu terminal

private struct ChatTerminalIDKey: EnvironmentKey {
    static let defaultValue: TerminalID? = nil
}

private struct ChatCardHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// Chat görünümünün yüksekliği.
    var chatCardHeight: CGFloat? {
        get { self[ChatCardHeightKey.self] }
        set { self[ChatCardHeightKey.self] = newValue }
    }

    /// Chat satırının terminali. Satıra closure geçmek SwiftUI'ın eşit satırı
    /// atlamasını bozardı; eylemler bu kimlikle store'dan yürür.
    var chatTerminalID: TerminalID? {
        get { self[ChatTerminalIDKey.self] }
        set { self[ChatTerminalIDKey.self] = newValue }
    }
}
