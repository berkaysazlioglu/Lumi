import LumiKit
import LumiState
import SwiftUI

/// Mesaj kutusundaki ekler: görseller 56pt küçük resim, diğer dosyalar adlı çip;
/// sağ üst köşede kaldır düğmesi.
struct TerminalChatAttachmentRow: View {
    let attachments: [TerminalChatComposer.Attachment]
    let onRemove: (UUID) -> Void

    var body: some View {
        FlowLayout(spacing: Theme.Spacing.md) {
            ForEach(attachments) { attachment in
                Group {
                    if attachment.isImage { image(attachment) } else { file(attachment) }
                }
                .overlay(alignment: .topTrailing) { remove(attachment) }
            }
        }
    }

    private func image(_ attachment: TerminalChatComposer.Attachment) -> some View {
        TerminalChatImageView(
            image: TerminalChatImage(id: attachment.id.uuidString, candidatePaths: [attachment.path]),
            maxWidth: Theme.Chat.attachmentSide,
            maxHeight: Theme.Chat.attachmentSide
        )
    }

    private func file(_ attachment: TerminalChatComposer.Attachment) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "doc")
                .foregroundStyle(Theme.Chat.textMuted)
                .accessibilityHidden(true)
            Text(attachment.name)
                .foregroundStyle(Theme.Chat.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(Theme.Chat.Dock.control)
        .padding(.horizontal, Theme.Spacing.md)
        .frame(maxWidth: Theme.Chat.taskChipMaxWidth)
        .frame(height: Theme.Chat.Dock.controlSide)
        .background(Theme.Chat.Dock.badge, in: RoundedRectangle(cornerRadius: Theme.Radius.lg))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .strokeBorder(Theme.Chat.Dock.separator, lineWidth: Theme.Stroke.hairline)
        )
        .help(attachment.path)
    }

    private func remove(_ attachment: TerminalChatComposer.Attachment) -> some View {
        let side = Theme.Chat.Dock.attachmentRemoveSide
        return Button { onRemove(attachment.id) } label: {
            Image(systemName: "xmark")
                .font(Theme.Chat.Dock.chevron)
                .frame(width: side, height: side)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textStrong,
            hoverForeground: Theme.Chat.accentForeground,
            background: Theme.Chat.Dock.track,
            hoverBackground: Theme.Chat.accent,
            cornerRadius: side / 2
        ))
        .offset(x: Theme.Spacing.sm, y: -Theme.Spacing.sm)
        .help("Remove attachment")
        .accessibilityLabel("Remove \(attachment.name)")
    }
}
