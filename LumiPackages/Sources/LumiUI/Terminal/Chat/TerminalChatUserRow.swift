import LumiKit
import LumiState
import SwiftUI

/// Kullanıcının mesajı (karar 214): sağda, sütunun en fazla %80'i kadar balon —
/// görseller, sonra markdown metin. Altındaki eylem satırının yeri hep ayrılıdır,
/// içeriği hover'da belirir.
struct TerminalChatUserRow: View {
    let entry: TerminalChatEntry
    let highlight: MarkdownTextHighlight?
    let documents: TerminalChatDocumentCache
    let columnWidth: CGFloat

    @State private var hover = TerminalChatRowHover()

    var body: some View {
        VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
            bubble
                .frame(maxWidth: columnWidth * Theme.Chat.bubbleWidthRatio, alignment: .trailing)
                .opacity(entry.isPending ? Theme.Chat.pendingOpacity : 1)
            if entry.isPending {
                if entry.isSteer { steerCaption }
            } else {
                TerminalChatUserActions(entry: entry, hover: hover)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .contentShape(Rectangle())
        .onHover { hover.isHovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(entry.isPending ? "You, sending" : "You")
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            if !entry.images.isEmpty {
                TerminalChatImageTiles(images: entry.images, badges: entry.inlineImageNumbers)
            }
            if !entry.text.isEmpty {
                TerminalChatUserText(entry: entry, highlight: highlight, documents: documents)
            }
        }
        .padding(.horizontal, Theme.Chat.bubblePaddingX)
        .padding(.vertical, Theme.Chat.bubblePaddingY)
        .background(Theme.Chat.bubble, in: RoundedRectangle(cornerRadius: Theme.Chat.bubbleRadius))
        .overlay { TerminalChatFlashRing(entryID: entry.id) }
    }

    /// Süren tura gönderilen mesajı ajan henüz okumadı.
    private var steerCaption: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "clock").accessibilityHidden(true)
            Text("Waiting to be read")
        }
        .font(Theme.Chat.caption)
        .foregroundStyle(Theme.Chat.textMuted)
    }
}

/// Balonun metni. Uzun mesaj katlanır; yerleşen metin zaten sığıyorsa katlanmaz.
private struct TerminalChatUserText: View {
    let entry: TerminalChatEntry
    let highlight: MarkdownTextHighlight?
    let documents: TerminalChatDocumentCache

    @Shell private var shell

    var body: some View {
        if TerminalChatMessageFold.isCandidate(entry.text) {
            TerminalChatDisclosure(key: TerminalChatRowKey.make(entry, "full")) { isOpen in
                if isOpen.wrappedValue || hasMatch {
                    VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
                        text
                        if !hasMatch { toggle("Show less", isOpen) }
                    }
                } else {
                    ChatHeightProposal(height: Theme.Chat.bubbleFoldHeight) {
                        ViewThatFits(in: .vertical) {
                            text
                            folded(isOpen)
                        }
                    }
                }
            }
        } else {
            text
        }
    }

    /// Katlı metindeki arama eşleşmesi görünür olmalı.
    private var hasMatch: Bool {
        guard let highlight else { return false }
        return entry.text.range(of: highlight.needle, options: highlight.options) != nil
    }

    private var text: some View {
        MarkdownBlocksView(
            blocks: documents.document(for: entry, parser: shell.markdownParser).blocks,
            context: .chatBubble(shell.highlighter, highlight: highlight, memoryKey: entry.id)
        )
    }

    private func folded(_ isOpen: Binding<Bool>) -> some View {
        let height = Theme.Chat.bubbleFoldHeight - Theme.Chat.rowHeight - Theme.Spacing.xs
        return VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
            text
                .frame(height: height, alignment: .top)
                .clipped()
                .mask {
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: Theme.Chat.bubbleFoldFade)
                    }
                }
                .contentShape(Rectangle())
            toggle("Show full message", isOpen)
        }
    }

    private func toggle(_ title: String, _ isOpen: Binding<Bool>) -> some View {
        TerminalChatGhostButton(title: title) { isOpen.wrappedValue.toggle() }
            .padding(.trailing, -Theme.Spacing.sm)
    }
}

/// Tek çocuğuna genişlikle birlikte sabit bir yükseklik önerir: `ViewThatFits`
/// "bu yüksekliğe sığıyor mu" sorusunu yerleşimin içinde, ek bir çizim turu
/// (ve sıçrama) olmadan yanıtlar.
struct ChatHeightProposal: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: height))
    }
}

private struct TerminalChatUserActions: View {
    let entry: TerminalChatEntry
    let hover: TerminalChatRowHover

    @Shell private var shell
    @Environment(\.chatTerminalID) private var terminalID

    /// Alt ajanın konuşmasına cevap verilmez, geri sarılmaz.
    private var isReadOnly: Bool { terminalID.map(shell.terminalChat.isReadOnlyConversation) ?? true }

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if !entry.copyText.isEmpty {
                TerminalChatCopyButton(text: entry.copyText, label: "Copy message")
                if let terminalID, !isReadOnly {
                    TerminalChatActionButton(systemName: "arrowshape.turn.up.left", label: "Reply") {
                        shell.terminalChat.reply(to: entry.id, in: terminalID)
                    }
                }
            }
            if let timestamp = entry.timestamp { TerminalChatTimestamp(date: timestamp) }
            // Karar 211: ajanın listesi mesajı metninden bulur.
            if let terminalID, !isReadOnly, !entry.copyText.isEmpty {
                TerminalChatActionButton(systemName: "clock.arrow.circlepath", label: "Rewind to here") {
                    let store = shell.terminalChat
                    Task { await store.beginRewind(to: entry.id, in: terminalID) }
                }
            }
        }
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
        .frame(height: Theme.Chat.rowHeight)
        // Son simge balonun kenarına hizalanır.
        .padding(.trailing, -Theme.Chat.actionRowInset)
        .opacity(hover.isHovering ? 1 : 0)
        .animation(Theme.Motion.quickEase, value: hover.isHovering)
    }
}
