import LumiKit
import LumiState
import SwiftUI

/// Chat satırı (karar 154, 192, 214): kullanıcı sağda koyu gri balon, ajan solda
/// balonsuz markdown; ajanın yaptıkları tek satırlık soluk metindir. Vurgu
/// renkle değil parlaklıkla verilir, kutuya yalnız kod, çıktı, fark ve
/// bildirimler girer.
struct TerminalChatRow: View {
    let entry: TerminalChatEntry
    /// Komşulara bağlı çizim rolü; liste hesaplar (`TerminalChatRowRole.roles`).
    var role = TerminalChatRowRole()
    let highlight: MarkdownTextHighlight?
    let isCurrentMatch: Bool
    let documents: TerminalChatDocumentCache
    /// Okuma sütununun genişliği — balon bunun en fazla %80'i.
    let columnWidth: CGFloat

    var body: some View {
        if entry.kind == .message, entry.author == .user {
            // Balon halkasını kendi çizer.
            TerminalChatUserRow(entry: entry, highlight: tintedHighlight, documents: documents, columnWidth: columnWidth)
        } else {
            // Listenin gittiği satır (arka plan görevi, cevap verilen mesaj) kısa süre vurgulanır.
            row.overlay {
                TerminalChatFlashRing(entryID: entry.id, radius: Theme.Chat.rowRadius, outset: Theme.Spacing.sm)
            }
        }
    }

    @ViewBuilder
    private var row: some View {
        switch entry.kind {
        case .message:
            TerminalChatAnswerRow(entry: entry, answer: role.answer, highlight: tintedHighlight, documents: documents)
        case .tools where TerminalChatQuestionRow.question(in: entry) != nil:
            TerminalChatQuestionRow(entry: entry, isTrailing: role.isTrailing)
        case .tools:
            TerminalChatToolRow(entry: entry, role: role, documents: documents)
        case .reasoning:
            TerminalChatReasoningRow(entry: entry, documents: documents)
        case .agent:
            TerminalChatAgentCard(entry: entry, documents: documents)
        case .command:
            TerminalChatCommandRow(entry: entry, columnWidth: columnWidth)
        case .notice:
            TerminalChatNoticeRow(entry: entry)
        case .report:
            TerminalChatReportRow(entry: entry, documents: documents)
        case .compaction:
            TerminalChatCompactionRow(entry: entry, documents: documents)
        case .turnBar:
            if let turn = entry.turn { TerminalChatTurnBar(turn: turn) }
        case .changedFiles:
            if let files = entry.changedFiles { TerminalChatChangedFilesCard(entry: entry, files: files) }
        case .alert:
            if let alert = entry.alert { TerminalChatAlertRow(entry: entry, alert: alert) }
        case .divider:
            if let divider = entry.divider { TerminalChatDividerRow(divider: divider) }
        }
    }

    private var tintedHighlight: MarkdownTextHighlight? {
        guard var highlight else { return nil }
        highlight.color = isCurrentMatch ? Theme.Chat.findCurrentMatch : Theme.Chat.findMatch
        return highlight
    }
}

/// Satırın hover'ı ayrı bir gözlemlenebilir nesnededir: imleç mesajın üstünden
/// geçerken yalnız alttaki eylemler çizilir, mesajın metni değil.
@MainActor @Observable
final class TerminalChatRowHover {
    var isHovering = false
}

/// Ajanın cevabı. Biten turun son cevabının altında eylemler durur; sohbetin
/// son cevabında hep görünürler, saat her zaman yalnız hover'dadır.
struct TerminalChatAnswerRow: View {
    let entry: TerminalChatEntry
    let answer: TerminalChatRowRole.Answer
    let highlight: MarkdownTextHighlight?
    let documents: TerminalChatDocumentCache

    @Shell private var shell
    @Environment(\.chatRowContext) private var context
    @State private var hover = TerminalChatRowHover()
    @State private var filePaths: [String: URL] = [:]

    var body: some View {
        let blocks = documents.document(for: entry, parser: shell.markdownParser).blocks
        // Hub'daki yollar bu Mac'in diskinde aranmaz (karar 215).
        let candidates = shell.remoteChat == nil ? TerminalChatPathCandidates.candidates(in: blocks) : []
        VStack(alignment: .leading, spacing: 0) {
            if !entry.images.isEmpty {
                TerminalChatImageStrip(images: entry.images).padding(.bottom, Theme.Spacing.md)
            }
            MarkdownBlocksView(blocks: blocks, context: markdown(candidates))
            if answer != .none {
                TerminalChatAnswerActions(entry: entry, isNewest: answer == .newest, hover: hover)
                    .padding(.top, Theme.Chat.actionRowTop)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hover.isHovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(context.agentName)
        .task(id: candidates) {
            guard !candidates.isEmpty else { return }
            filePaths = await TerminalChatPathLinks.shared.resolve(candidates, in: context.workingDirectory)
        }
    }

    private func markdown(_ candidates: [String]) -> MarkdownRenderContext {
        var markdown = MarkdownRenderContext.chat(shell.highlighter, highlight: highlight, memoryKey: entry.id)
        markdown.filePaths = TerminalChatPathLinks.shared.known(candidates, in: context.workingDirectory).merging(filePaths) { $1 }
        return markdown
    }
}

private struct TerminalChatAnswerActions: View {
    let entry: TerminalChatEntry
    let isNewest: Bool
    let hover: TerminalChatRowHover

    @Shell private var shell
    @Environment(\.chatTerminalID) private var terminalID

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            TerminalChatCopyButton(text: entry.copyText, label: "Copy message")
            if let terminalID {
                TerminalChatActionButton(systemName: "arrowshape.turn.up.left", label: "Reply") {
                    shell.terminalChat.reply(to: entry.id, in: terminalID)
                }
                TerminalChatActionButton(systemName: "arrow.triangle.branch", label: "Fork into a new chat") {
                    if let meta = shell.terminals.meta(for: terminalID) { shell.forkChat(meta) }
                }
            }
            if let timestamp = entry.timestamp {
                TerminalChatTimestamp(date: timestamp)
                    .padding(.leading, Theme.Spacing.xs)
                    .opacity(hover.isHovering ? 1 : 0)
            }
        }
        .opacity(isNewest || hover.isHovering ? 1 : 0)
        .environment(\.iconButtonTint, TerminalChatPalette.hintTint)
        .frame(height: Theme.Chat.actionRowHeight)
        .padding(.leading, -Theme.Chat.actionRowInset)
        .animation(Theme.Motion.quickEase, value: hover.isHovering)
    }
}

#if DEBUG
#Preview("Terminal chat rows") {
    let shell = ShellContext.preview()
    return VStack(spacing: 16) {
        TerminalChatRow(
            entry: TerminalChatEntry(id: "u", author: .user, text: "Bu ekranı **düzelt**", timestamp: .now),
            highlight: nil, isCurrentMatch: false, documents: TerminalChatDocumentCache(), columnWidth: 736
        )
        TerminalChatRow(
            entry: TerminalChatEntry(
                id: "a", author: .assistant,
                text: "Tamam. `TerminalChatView` dosyasına bakıyorum:\n\n| Dosya | Durum |\n|---|---|\n| a.swift | ok |\n\n> not",
                timestamp: .now
            ),
            role: TerminalChatRowRole(answer: .newest),
            highlight: nil, isCurrentMatch: false, documents: TerminalChatDocumentCache(), columnWidth: 736
        )
    }
    .padding(32)
    .frame(width: 800)
    .background(Theme.Chat.background)
    .environment(\.shell, shell)
}
#endif
