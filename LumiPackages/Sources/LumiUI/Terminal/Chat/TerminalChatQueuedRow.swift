import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Tek kuyruk kartı: `[tutamak] metin … [✎ 🗑] [🖼 2] [⌄] [Steer]`. Düzenle / sil
/// hover'da, metnin soluklaşan ucunun üstünde belirir.
struct TerminalChatQueuedRow: View {
    let message: TerminalChatQueuedMessage
    let isHead: Bool
    let isWorking: Bool
    let canSend: Bool
    let canReorder: Bool
    let onSend: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    /// ↑ / ↓ ile bir sıra.
    let onMove: (Int) -> Void
    /// Tutamak sürükleniyor: başlangıçtan kayma.
    let onDrag: (CGFloat) -> Void
    let onDrop: () -> Void

    @State private var isExpanded = false
    @State private var isGripFocused = false

    private var isSending: Bool { message.state == .sending }

    var body: some View {
        HoverReader { isHovering in
            HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                handle(isHovering: isHovering)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(summary)
                        .font(Theme.Chat.body)
                        .foregroundStyle(Theme.Chat.textStrong)
                        .lineLimit(isExpanded ? nil : 1)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if case .failed(let reason) = message.state {
                        Text("Couldn't send — \(reason)")
                            .font(Theme.Chat.Dock.control)
                            .foregroundStyle(Theme.Chat.error)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minHeight: Theme.Chat.Dock.chipHeight, alignment: .center)
                if isHovering || isGripFocused, !isSending { tools }
                imageCount
                if isClippable { expander }
                action
            }
            .padding(.leading, Theme.Spacing.sm)
            .padding(.vertical, Theme.Spacing.xs)
            .background(isHovering ? Theme.Chat.Dock.optionHover : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.lg))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Queued message: \(summary)")
    }

    /// Tek satırlık özet; açılınca metnin kendisi. Yalnız ekli mesajda dosya adları.
    private var summary: String {
        guard !message.text.isEmpty else { return message.attachments.map(\.name).joined(separator: ", ") }
        guard !isExpanded else { return message.text }
        return message.text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    private static let clipLength = 60

    private var isClippable: Bool {
        message.text.contains("\n") || message.text.count > Self.clipLength
    }

    // MARK: - Parçalar

    @ViewBuilder
    private func handle(isHovering: Bool) -> some View {
        let glyph = Group {
            if isSending {
                LumiSpinner(size: .caption, color: Theme.Chat.textMuted, label: "Sending")
            } else {
                Image(systemName: message.isFailed ? "exclamationmark.circle" : canReorder && isHovering ? "line.3.horizontal" : "text.append")
                    .foregroundStyle(message.isFailed ? Theme.Chat.error : Theme.Chat.textMuted)
            }
        }
        .font(Theme.Chat.Dock.control)
        .frame(width: Theme.Chat.Dock.glyphColumn, height: Theme.Chat.Dock.chipHeight)
        .contentShape(Rectangle())
        if canReorder, !isSending {
            glyph
                .overlay {
                    if isGripFocused {
                        RoundedRectangle(cornerRadius: Theme.Radius.sm)
                            .strokeBorder(Theme.Chat.Dock.focusRing, lineWidth: Theme.Stroke.hairline)
                    }
                }
                .overlay {
                    TerminalChatQueueGrip(onDrag: onDrag, onDrop: onDrop, onMove: onMove, onFocus: { isGripFocused = $0 })
                }
                .help("Drag to reorder, or use the Up and Down arrow keys.")
                .accessibilityLabel("Reorder")
                .accessibilityAdjustableAction { onMove($0 == .increment ? -1 : 1) }
        } else {
            glyph.accessibilityHidden(true)
        }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            TerminalChatIconButton(systemName: "pencil", label: "Edit message", action: onEdit)
            TerminalChatIconButton(systemName: "trash", label: "Delete", action: onDelete)
        }
    }

    @ViewBuilder
    private var imageCount: some View {
        if !message.attachments.isEmpty {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: message.attachments.allSatisfy(\.isImage) ? "photo" : "paperclip")
                Text("\(message.attachments.count)").monospacedDigit()
            }
            .font(Theme.Chat.Dock.control)
            .foregroundStyle(Theme.Chat.textSecondary)
            .frame(height: Theme.Chat.Dock.chipHeight)
            .help(message.attachments.map(\.name).joined(separator: "\n"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(message.attachments.count) attachments")
        }
    }

    private var expander: some View {
        TerminalChatIconButton(
            systemName: isExpanded ? "chevron.up" : "chevron.down",
            label: isExpanded ? "Show less" : "Show full message", size: .caption
        ) { isExpanded.toggle() }
    }

    /// Komut koşan tura karışamaz: tur bitince kendisi gider.
    private var waitsForTurn: Bool { isWorking && TerminalChatSlashCommands.parse(message.text) != nil }

    @ViewBuilder
    private var action: some View {
        if waitsForTurn {
            Text("After this turn")
                .font(Theme.Chat.Dock.control)
                .foregroundStyle(Theme.Chat.textMuted)
                .frame(height: Theme.Chat.Dock.chipHeight)
                .padding(.trailing, Theme.Spacing.md)
        } else {
            sendButton
        }
    }

    private var sendButton: some View {
        TerminalChatTextButton(title: actionTitle, icon: isWorking ? "arrow.turn.down.right" : "paperplane", action: onSend)
            .disabled(!canSend)
            .help(actionHelp)
    }

    private var actionTitle: String {
        if message.isFailed { return "Retry" }
        return isWorking ? "Steer" : "Send"
    }

    private var actionHelp: String {
        guard canSend || isSending else { return "Answer the pending request first" }
        let help = isWorking ? "Send now, while the agent keeps working" : "Send this message now"
        return isHead ? help + "  ⌘⇧⏎" : help
    }
}

/// Kartın yerinde açılan düzenleyici: metin + ekler, `Save` / `Cancel`.
struct TerminalChatQueuedEditor: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer

    var body: some View {
        if let edit = composer.queue.edit {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                if !edit.attachments.isEmpty {
                    TerminalChatAttachmentRow(attachments: edit.attachments) { composer.removeQueuedEditAttachment($0) }
                }
                ComposerTextView(
                    text: Binding(get: { composer.queue.edit?.text ?? "" }, set: { composer.editQueued(text: $0) }),
                    font: NSFont.systemFont(ofSize: Theme.Chat.bodySize.scaledPoints),
                    textColor: Theme.Chat.NS.textPrimary,
                    maxLines: Theme.Chat.Dock.queueEditorMaxLines,
                    lineSpacing: Theme.Chat.lineSpacing,
                    onSubmit: save,
                    onEscape: { store.cancelQueuedEdit(meta.id); return true },
                    onReturn: handleReturn
                )
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.Spacing.xs) {
                    Spacer(minLength: 0)
                    TerminalChatTextButton(title: "Cancel", kind: .ghost) { store.cancelQueuedEdit(meta.id) }
                    TerminalChatTextButton(title: "Save", kind: .primary, action: save).disabled(!edit.isSavable)
                }
            }
            .padding(Theme.Spacing.md)
            .background(Theme.Chat.composer, in: RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius)
                    .strokeBorder(Theme.Chat.Dock.fieldBorder, lineWidth: Theme.Stroke.hairline)
            )
            .padding(.vertical, Theme.Spacing.xs)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Edit message")
        }
    }

    private func save() {
        store.saveQueuedEdit(meta.id)
    }

    private func handleReturn(_ key: TerminalChatReturnKey) -> Bool {
        switch key.action(sendingWith: store.preferences.sendShortcut) {
        case .newline: return false
        case .ignore: return true
        case .send, .alternate, .steerHead:
            save()
            return true
        }
    }
}
