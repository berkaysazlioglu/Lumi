import LumiKit
import LumiState
import SwiftUI

/// Composer'ın üstüne yapışık tepsi (karar 214): görev listesi ve kuyruk tek
/// kutuda, aralarında ince çizgi. Altında composer varken ondan dar durur ve
/// arkasına girer; tek başınaysa tam bir kutudur.
struct TerminalChatTray: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer
    let session: TerminalChatStore.Session
    /// Composer (ya da limit kartı) hemen altında.
    let isJoined: Bool
    /// Karar kartı açık: kuyruğa daha az yer kalır.
    let hasPrompt: Bool

    @Environment(\.chatCardHeight) private var cardHeight

    static func isVisible(composer: TerminalChatComposer, session: TerminalChatStore.Session, isWorking: Bool) -> Bool {
        session.taskList?.items.isEmpty == false || !composer.queue.isEmpty || (isWorking && !session.queue.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let tasks = session.taskList, !tasks.items.isEmpty {
                TerminalChatTasksDock(
                    list: tasks,
                    isOpen: Binding(get: { composer.isTaskListOpen }, set: { composer.isTaskListOpen = $0 })
                )
                if showsQueue || showsAgentQueue { separator }
            }
            if showsAgentQueue {
                TerminalChatAgentQueueRow(
                    queue: session.queue, agentName: store.agentName(for: meta.id), isEditing: composer.isEditingQueue
                ) {
                    Task { await store.editQueue(meta.id) }
                }
                if showsQueue { separator }
            }
            if showsQueue {
                TerminalChatQueueSection(meta: meta, store: store, composer: composer, rowLimit: rowLimit)
            }
        }
        .padding(.bottom, isJoined ? Theme.Chat.Dock.trayTuck : 0)
        .background(Theme.Chat.surface, in: shape)
        .overlay(shape.strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline))
        .padding(.horizontal, isJoined ? Theme.Chat.Dock.trayInset : 0)
        .transition(.opacity)
    }

    private var showsQueue: Bool { !composer.queue.isEmpty }
    /// CLI'ın kendi kuyruğu: yönlendirilmiş, henüz teslim edilmemiş mesajlar.
    private var showsAgentQueue: Bool { meta.status == .working && !session.queue.isEmpty }

    private var rowLimit: Int {
        if TerminalChatComposerMetrics.isShort(cardHeight) { return Theme.Chat.Dock.queueRowsWhenShort }
        return hasPrompt ? Theme.Chat.Dock.queueRowsWithPrompt : Theme.Chat.Dock.queueRows
    }

    private var shape: UnevenRoundedRectangle {
        let radius = Theme.Chat.Dock.radius
        let bottom = isJoined ? Theme.Radius.none : radius
        return UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: radius
        )
    }

    private var separator: some View {
        Rectangle()
            .fill(Theme.Chat.Dock.separator)
            .frame(height: Theme.Stroke.hairline)
    }
}

/// Ajanın görev listesi: `Tasks 2/5`, tıklayınca açılır.
struct TerminalChatTasksDock: View {
    let list: TerminalChatTaskList
    /// Composer'da durur. Kalıcıdır: Esc kapatmaz (ilk Esc turu durdurabilsin).
    @Binding var isOpen: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isOpen { items }
        }
        .onDisappear { isOpen = false }
    }

    private var header: some View {
        HoverReader { isHovering in
            Button {
                withAnimation(reduceMotion ? nil : Theme.Chat.Dock.fade) { isOpen.toggle() }
            } label: {
                HStack(spacing: Theme.Spacing.md) {
                    Image(systemName: "checklist")
                        .frame(width: Theme.Chat.Dock.glyphColumn)
                        .accessibilityHidden(true)
                    Text("Tasks").foregroundStyle(Theme.Chat.textStrong)
                    Text("\(list.completedCount)/\(list.items.count)").monospacedDigit()
                    if !isOpen, let current { Text(current).lineLimit(1).truncationMode(.tail) }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(Theme.Chat.Dock.chevron)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .font(Theme.Chat.Dock.control)
                .foregroundStyle(isHovering ? Theme.Chat.textPrimary : Theme.Chat.textSecondary)
                .padding(.horizontal, Theme.Spacing.lg)
                .frame(height: Theme.Chat.Dock.controlSide)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityLabel("Tasks, \(list.completedCount) of \(list.items.count) done")
        .accessibilityHint(isOpen ? "Collapse" : "Expand")
    }

    /// Katlıyken yürüyen görev görünür.
    private var current: String? {
        list.items.first { $0.status == .inProgress }.map { $0.activeText ?? $0.text }
    }

    private var items: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                ForEach(list.items) { item in row(item) }
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.bottom, Theme.Spacing.md)
        }
        .frame(maxHeight: Theme.Chat.Dock.tasksMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: TerminalChatTaskList.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
            Image(systemName: Self.icon(item.status))
                .foregroundStyle(item.status == .failed ? Theme.Chat.error : Theme.Chat.textMuted)
                .frame(width: Theme.Chat.Dock.glyphColumn)
                .accessibilityHidden(true)
            Text(item.status == .inProgress ? item.activeText ?? item.text : item.text)
                .fontWeight(item.status == .inProgress ? .medium : .regular)
                .foregroundStyle(item.status == .inProgress ? Theme.Chat.textStrong : Theme.Chat.textSecondary)
                .strikethrough(item.status == .completed)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Theme.Chat.Dock.control)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Self.label(item.status))
    }

    static func icon(_ status: TerminalChatTaskList.Status) -> String {
        switch status {
        case .pending: "circle"
        case .inProgress: "circle.inset.filled"
        case .completed: "checkmark.circle"
        case .skipped: "minus.circle"
        case .failed: "xmark.circle"
        }
    }

    private static func label(_ status: TerminalChatTaskList.Status) -> String {
        switch status {
        case .pending: "Pending"
        case .inProgress: "In progress"
        case .completed: "Completed"
        case .skipped: "Skipped"
        case .failed: "Failed"
        }
    }
}

/// Ajanın kendi kuyruğundaki mesajlar (karar 211): koşan tura yollandı, ajan
/// henüz almadı. CLI kuyruğu bütün olarak geri verir — `Edit` hepsini kutuya
/// döndürür.
struct TerminalChatAgentQueueRow: View {
    let queue: [String]
    let agentName: String
    let isEditing: Bool
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "clock")
                .frame(width: Theme.Chat.Dock.glyphColumn)
                .accessibilityHidden(true)
            Text(queue.count == 1 ? "Sent to \(agentName)" : "\(queue.count) sent to \(agentName)")
                .foregroundStyle(Theme.Chat.textStrong)
                .fixedSize()
            Text(queue.map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") }.joined(separator: " · "))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            TerminalChatTextButton(title: "Edit", kind: .ghost, action: onEdit)
                .disabled(isEditing)
                .help("Take these messages back into the message box")
        }
        .font(Theme.Chat.Dock.control)
        .foregroundStyle(Theme.Chat.textSecondary)
        .padding(.leading, Theme.Spacing.lg)
        .padding(.trailing, Theme.Spacing.sm)
        .frame(height: Theme.Chat.Dock.controlSide)
    }
}
