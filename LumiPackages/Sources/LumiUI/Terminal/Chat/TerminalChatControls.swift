import LumiKit
import LumiState
import SwiftUI

/// Chat kartlarının ortak küçük kontrolleri (karar 211) — Claude app dilinde.

/// Kart içi metin düğmesi.
struct TerminalChatTextButton: View {
    let title: String
    var isPrimary = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Chat.meta.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: isPrimary ? Theme.Chat.accentForeground : Theme.Chat.textPrimary,
            hoverForeground: isPrimary ? Theme.Chat.accentForeground : Theme.Chat.textPrimary,
            background: isPrimary ? Theme.Chat.accent : Theme.Chat.hover,
            hoverBackground: isPrimary ? Theme.Chat.accent : Theme.Chat.composerBorder,
            cornerRadius: Theme.Radius.md
        ))
        .opacity(isEnabled ? 1 : Theme.Chat.disabledSendOpacity)
        .fixedSize()
    }
}

/// Seçilebilir satır (izin seçeneği, soru şıkkı).
struct TerminalChatOptionRow: View {
    let title: String
    var detail = ""
    var icon: String?
    let isPrimary: Bool
    let action: () -> Void

    var body: some View {
        HoverReader { isHovering in
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    if let icon {
                        Image(systemName: icon)
                            .font(Theme.Chat.meta)
                            .foregroundStyle(isPrimary ? Theme.Chat.accent : Theme.Chat.textMuted)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: Theme.Spacing.xxxs) {
                        Text(title)
                            .font(Theme.Chat.meta.weight(.medium))
                            .foregroundStyle(Theme.Chat.textPrimary)
                        if !detail.isEmpty, detail != title {
                            Text(detail)
                                .font(Theme.Chat.caption)
                                .foregroundStyle(Theme.Chat.textMuted)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .background(
                    isHovering ? Theme.Chat.composerBorder : Theme.Chat.hover,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.md)
                )
                .overlay {
                    if isPrimary {
                        RoundedRectangle(cornerRadius: Theme.Radius.md)
                            .strokeBorder(Theme.Chat.accent, lineWidth: Theme.Stroke.hairline)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityAddTraits(isPrimary ? .isSelected : [])
    }
}

/// Kart içi tek alanlı metin girişi; 1…4 satır büyür, ↩ gönderir.
struct TerminalChatField: View {
    let placeholder: String
    @Binding var text: String
    let onSubmit: () -> Void

    var body: some View {
        TextField("", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .labelsHidden()
            .accessibilityLabel(placeholder)
            .foregroundStyle(Theme.Chat.textPrimary)
            .lineLimit(1...Theme.Chat.fieldMaxLines)
            .onSubmit(onSubmit)
            // Sistem ipucu yazısı pencere görünümüne göre renklenir, chat zeminine göre değil.
            .background(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(Theme.Chat.textMuted)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            .font(Theme.Chat.meta)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .background(Theme.Chat.background, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md)
                    .strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline)
            )
    }
}

/// Hata / bilgi satırı.
struct TerminalChatNotice: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Theme.Chat.error)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(Theme.Chat.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            IconButton(systemName: "xmark", label: "Dismiss", size: .caption, action: onDismiss)
        }
        .font(Theme.Chat.meta)
    }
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
    /// Composer kutusu: yuvarlak köşe, koyu gri zemin, ince kenarlık.
    func composerChrome(border: Color = Theme.Chat.composerBorder) -> some View {
        background(Theme.Chat.composer, in: RoundedRectangle(cornerRadius: Theme.Chat.composerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Chat.composerRadius)
                    .strokeBorder(border, lineWidth: Theme.Stroke.hairline)
            )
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
