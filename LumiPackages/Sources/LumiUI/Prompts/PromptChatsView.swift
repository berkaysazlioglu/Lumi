import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Chats sekmesi (karar 153): prompt'ların okunduğu Claude sohbetleri — her
/// satır bir transcript dosyası. Satırdan silmek sohbeti ve ona ait her şeyi
/// (alt ajan / araç sonucu dosyaları, scratchpad, dosya geçmişi, prompt
/// geçmişi satırları) diskten kaldırır.
struct PromptChatsView: View {
    @Bindable var store: PromptChatStore

    @State private var limit = PromptChatsView.pageSize

    private static let pageSize = 200
    private static var searchWidth: CGFloat { Theme.scaled(240) }
    private static var projectWidth: CGFloat { Theme.scaled(180) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
            list
        }
        .task { await store.loadIfNeeded() }
        .onChange(of: store.filter) { _, _ in limit = Self.pageSize }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.md) {
            LumiTextInput(text: $store.filter.query, placeholder: "Search chats", width: Self.searchWidth)
            LumiDropdown(options: projectOptions, selection: $store.filter.project, placeholder: "All Projects")
                .frame(width: Self.projectWidth)
            if store.filter.isActive {
                Button("Clear") { store.filter = PromptChatFilter() }
                    .buttonStyle(HoverButtonStyle(foreground: Theme.textMuted))
                    .font(Theme.Typography.labelMono)
            }
            Spacer(minLength: Theme.Spacing.md)
            Text(countText)
                .font(Theme.Typography.mono(.caption))
                .foregroundStyle(Theme.textMuted)
                .monospacedDigit()
                .lineLimit(1)
            if store.isLoading {
                ProgressView().controlSize(.small)
            } else {
                IconButton(systemName: "arrow.clockwise", label: "Reload chats") {
                    Task { await store.refresh() }
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.md)
        .background(Theme.bgSurface)
    }

    private var countText: String {
        let size = PromptChatPresentation.size(store.visibleSizeBytes)
        let total = store.chats.count.formatted()
        return store.filter.isActive
            ? "\(store.visible.count.formatted()) of \(total) chats · \(size)"
            : "\(total) chats · \(size)"
    }

    private var projectOptions: [LumiDropdown<String?>.Option] {
        [.init(value: nil, label: "All Projects")] + store.projects.map { .init(value: $0, label: $0) }
    }

    private var list: some View {
        let visible = store.visible
        return Group {
            if !store.hasLoaded {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                EmptyStatePlaceholder(store.chats.isEmpty ? "No Claude chats on this Mac yet" : "No chats match", density: .full)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(visible.prefix(limit)) { chat in
                            PromptChatRow(
                                chat: chat,
                                isDeleting: store.deleting.contains(chat.id),
                                onDelete: { store.requestDelete(chat) }
                            )
                            Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
                        }
                        if visible.count > limit {
                            Button("Show \(min(visible.count - limit, Self.pageSize)) more · \((visible.count - limit).formatted()) remaining") {
                                limit += Self.pageSize
                            }
                            .buttonStyle(HoverButtonStyle(foreground: Theme.accentPrimary))
                            .font(Theme.Typography.labelMono)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.lg)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bgSurface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg).stroke(Theme.border, lineWidth: Theme.Stroke.hairline))
        .padding(Theme.Spacing.xl)
    }
}

private struct PromptChatRow: View {
    let chat: PromptChat
    let isDeleting: Bool
    let onDelete: () -> Void

    private static let hoverOpacity = 0.6
    private static let deletingOpacity = 0.45

    var body: some View {
        HoverReader { isHovering in
            HStack(spacing: Theme.Spacing.lg) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack(spacing: Theme.Spacing.md) {
                        Text(chat.title)
                            .font(Theme.Typography.bodyMono)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if chat.isRunning {
                            Badge(text: "running", color: Theme.success, shape: .capsule)
                        }
                    }
                    meta
                }
                Spacer(minLength: 0)
                actions.opacity(isHovering || isDeleting ? 1 : 0)
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.md)
            .background(isHovering ? Theme.bgElevated.opacity(Self.hoverOpacity) : .clear)
            .opacity(isDeleting ? Self.deletingOpacity : 1)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .contain)
    }

    private var meta: some View {
        HStack(spacing: Theme.Spacing.md) {
            Text(PromptPresentation.timestamp(chat.lastActivity))
                .monospacedDigit()
            Badge(text: chat.project, color: Theme.accentCyan)
            if chat.model != nil {
                Badge(text: chat.modelLabel, style: .neutral)
            }
            Text(chat.promptCount == 1 ? "1 prompt" : "\(chat.promptCount.formatted()) prompts")
            Text(PromptChatPresentation.size(chat.sizeBytes))
                .monospacedDigit()
        }
        .font(Theme.Typography.mono(.caption))
        .foregroundStyle(Theme.textMuted)
        .lineLimit(1)
    }

    @ViewBuilder
    private var actions: some View {
        if isDeleting {
            ProgressView().controlSize(.small)
        } else {
            HStack(spacing: Theme.Spacing.xs) {
                IconButton(systemName: "folder", label: "Reveal transcript in Finder", weight: .regular) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: chat.transcriptPath)])
                }
                IconButton(
                    systemName: "trash",
                    label: chat.isRunning ? "Running chats can't be deleted" : "Delete chat",
                    weight: .regular, role: .destructive, action: onDelete
                )
            }
        }
    }
}

enum PromptChatPresentation {
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Sohbet silme onayı (karar 153). Sohbetin Lumi kütüphanesinde prompt'u varsa
/// onları tutmak ya da birlikte silmek ayrı birer eylemdir.
public struct PromptChatDeletionDialog: View {
    let store: PromptChatStore

    public init(store: PromptChatStore) {
        self.store = store
    }

    private static let titleLength = 70

    public var body: some View {
        if let chat = store.pendingDeletion {
            let prompts = store.libraryPromptCount(of: chat)
            ConfirmDialog(
                icon: "trash",
                iconColor: Theme.error,
                title: "Delete this chat?",
                message: "“\(shortTitle(chat))” — its transcript, subagent and tool-result files, scratchpad, file history and prompt-history lines (\(PromptChatPresentation.size(chat.sizeBytes))) are moved to the Trash. Claude can no longer resume it.",
                note: note(promptCount: prompts),
                cancel: .init(title: "Cancel") { store.pendingDeletion = nil },
                actions: actions(promptCount: prompts)
            )
        }
    }

    private func shortTitle(_ chat: PromptChat) -> String {
        chat.title.count > Self.titleLength ? chat.title.prefix(Self.titleLength) + "…" : chat.title
    }

    private func note(promptCount: Int) -> String? {
        guard promptCount > 0 else { return nil }
        let subject = promptCount == 1 ? "1 prompt of this chat is" : "\(promptCount.formatted()) prompts of this chat are"
        return "\(subject) in your Prompts tab. Keep Prompts leaves them there; Delete All removes them too."
    }

    /// Üç buton dialog genişliğine sığsın diye başlıklar kısadır.
    private func actions(promptCount: Int) -> [ConfirmDialog.Action] {
        guard promptCount > 0 else {
            return [.init(title: "Delete", kind: .destructive) { confirm(removingPrompts: true) }]
        }
        return [
            .init(title: "Keep Prompts") { confirm(removingPrompts: false) },
            .init(title: "Delete All", kind: .destructive) { confirm(removingPrompts: true) },
        ]
    }

    private func confirm(removingPrompts: Bool) {
        Task { await store.confirmDeletion(removingPrompts: removingPrompts) }
    }
}
