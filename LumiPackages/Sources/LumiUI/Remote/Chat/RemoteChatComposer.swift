import AppKit
import LumiState
import SwiftUI

/// Uzak chat'in mesaj kutusu (karar 143 ek).
///
/// Metin alanı ortak `ComposerTextView`'dır (↩ gönderir, ⇧↩ alt satır). Taslak oturumda durur
/// (`RemoteChatSession.composerDraft`) — terminaller arasında gidip gelince kaybolmaz —
/// ve yalnız bu görünüm okur: tuş vuruşu mesaj listesini yeniden çizdirmez.
struct RemoteChatComposer: View {
    let chat: RemoteChatSession
    let style: RemoteChatStyle
    /// Gönderimden sonra (liste dibe dönsün diye).
    var onSend: () -> Void = {}

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.md) {
            ZStack(alignment: .topLeading) {
                ComposerTextView(
                    text: Binding(get: { chat.composerDraft }, set: { chat.composerDraft = $0 }),
                    font: style.nsFont(),
                    maxLines: Self.maxLines,
                    onSubmit: submit,
                    onEscape: interrupt)
                    .fixedSize(horizontal: false, vertical: true)
                if chat.composerDraft.isEmpty {
                    Text("Message Claude…  (⇧↩ new line, Esc to interrupt)")
                        .font(style.font())
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
            }
            .padding(Theme.Spacing.md)
            .background(Theme.bgElevated, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
            IconButton(systemName: "arrow.up", label: "Send", size: .body, side: Theme.Row.control) { submit() }
                .disabled(!canSend)
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.md)
        .background(Theme.bgSurface)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
        }
    }

    private var canSend: Bool {
        !chat.composerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submit() {
        guard canSend else { return }
        chat.send(chat.composerDraft)
        chat.composerDraft = ""
        onSend()
    }

    /// Esc yalnız koşan turn'ü keser; boştayken tuş sisteme kalır.
    private func interrupt() -> Bool {
        guard chat.status.working else { return false }
        chat.interrupt()
        return true
    }

    private static let maxLines = 8
}
