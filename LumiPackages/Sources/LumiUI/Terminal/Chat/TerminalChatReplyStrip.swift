import LumiKit
import SwiftUI

/// Kutunun içinde, metnin üstünde: sıradaki mesajın cevap verdiği mesaj.
struct TerminalChatReplyStrip: View {
    let reply: TerminalChatReply
    let onShowOriginal: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "arrowshape.turn.up.left")
                .accessibilityHidden(true)
            (Text("Replying to ") + Text(reply.isOwn ? "your message" : reply.agentName).fontWeight(.semibold))
                .foregroundStyle(Theme.Chat.textPrimary)
                .fixedSize()
            Button(action: onShowOriginal) {
                HStack(spacing: Theme.Spacing.xs) {
                    Text(reply.excerpt).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "arrow.up.right").font(Theme.Chat.Dock.chevron).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the original message")
            Spacer(minLength: 0)
            TerminalChatIconButton(systemName: "xmark", label: "Cancel reply", size: .caption, action: onCancel)
        }
        .font(Theme.Chat.Dock.control)
        .foregroundStyle(Theme.Chat.textSecondary)
        .padding(.leading, Theme.Spacing.md)
        .padding(.trailing, Theme.Spacing.xs)
        .padding(.vertical, Theme.Spacing.xxs)
        .background(Theme.Chat.Dock.badge, in: RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius))
    }
}
