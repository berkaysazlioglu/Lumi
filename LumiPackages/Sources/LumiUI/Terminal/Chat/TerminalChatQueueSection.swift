import LumiKit
import LumiState
import SwiftUI

/// Kuyruk kartları (karar 214): tur bitince sırayla gidecek mesajlar. Başlık
/// katlar; `Send all` hepsini tek mesajda yollar; durmuşsa `Resume` sürdürür.
struct TerminalChatQueueSection: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer
    /// Katlanmadan gösterilen kart sayısı.
    let rowLimit: Int

    /// Satırların listedeki konumları (sürükleme hedefi buradan bulunur).
    @State private var frames: [UUID: CGRect] = [:]
    @State private var drag: Drag?
    @State private var showsAll = false

    struct Drag: Equatable {
        let id: UUID
        /// Kartın gireceği aralık (0 = en üst).
        var target: Int
        var offset: CGFloat
    }

    private nonisolated static let space = "chat.queue"

    private var queue: TerminalChatQueue { composer.queue }
    private var isWorking: Bool { meta.status == .working }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !queue.isFolded { list }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Queued messages")
    }

    // MARK: - Başlık

    private var header: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Button { composer.toggleQueueFold() } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    if let problem {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(problem)
                            .accessibilityHidden(true)
                    }
                    Text(Self.title(queue))
                        .fontWeight(.medium)
                        .foregroundStyle(Theme.Chat.textStrong)
                        .lineLimit(1)
                    Image(systemName: queue.isFolded ? "chevron.up" : "chevron.down")
                        .font(Theme.Chat.Dock.chevron)
                        .foregroundStyle(Theme.Chat.textSecondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Theme.Spacing.sm)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(queue.isFolded ? "Expand" : "Collapse")
            Spacer(minLength: 0)
            actions
        }
        .font(Theme.Chat.Dock.control)
        .padding(.horizontal, Theme.Spacing.sm)
        .frame(height: Theme.Chat.Dock.controlSide)
    }

    @ViewBuilder
    private var actions: some View {
        if queue.messages.count > 1 {
            let reason = store.sendAllBlockedReason(meta.id)
            TerminalChatTextButton(title: "Send all", icon: "paperplane", kind: .ghost) {
                Task { await store.sendAllQueued(meta.id) }
            }
            .disabled(reason != nil || composer.isSending)
            .help(reason ?? "Send every queued message now, as one message")
        }
        if queue.pause != nil {
            TerminalChatIconButton(systemName: "trash", label: "Clear all") { store.clearQueue(meta.id) }
            TerminalChatTextButton(title: "Resume", icon: "play.fill", kind: .primary) { store.resumeQueue(meta.id) }
        }
    }

    private var problem: Color? {
        switch queue.pause {
        case .failed: Theme.Chat.error
        case .usageLimit: Theme.Chat.Dock.caution
        case .stopped, .terminalScreen, nil: nil
        }
    }

    /// Kart kendiliğinden gidecek; neyi beklediği yazar.
    private static func holdTitle(_ hold: TerminalChatQueue.Hold?) -> String {
        switch hold {
        case .terminalDraft: "Waiting · unsent text in the terminal"
        case .terminalScreen: "Waiting · finish in the terminal"
        case nil: "Queued"
        }
    }

    static func title(_ queue: TerminalChatQueue) -> String {
        let count = queue.messages.count
        let name = switch queue.pause {
        case .stopped: "Paused · stopped"
        case .failed: "Paused · failed"
        case .usageLimit: "Paused · waits for limit"
        case .terminalScreen: "Paused · finish in the terminal"
        case nil: holdTitle(queue.hold)
        }
        guard queue.pause != nil else { return count > 1 ? "\(name) • \(count)" : name }
        return queue.isFolded ? "\(name) · \(count) queued" : name
    }

    // MARK: - Kartlar

    private var isEditing: Bool { queue.edit != nil }

    /// Düzenlenen kart sınırın dışında kalsa da görünür.
    private var visible: [TerminalChatQueuedMessage] {
        guard !showsAll, queue.messages.count > rowLimit else { return queue.messages }
        return Array(queue.messages.prefix(rowLimit)) + queue.messages.dropFirst(rowLimit).filter { $0.id == queue.edit?.id }
    }

    private var list: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, message in
                    row(message, index: index)
                }
                more
            }
            .coordinateSpace(.named(Self.space))
            .padding(.horizontal, Theme.Spacing.sm)
            .padding(.bottom, Theme.Spacing.sm)
        }
        .scrollDisabled(drag != nil)
        .frame(maxHeight: isEditing ? Theme.Chat.Dock.queueEditingMaxHeight : Theme.Chat.Dock.queueMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var more: some View {
        let hidden = queue.messages.count - visible.count
        if hidden > 0 || (showsAll && queue.messages.count > rowLimit) {
            TerminalChatTextButton(title: hidden > 0 ? "+\(hidden) more" : "Show less", kind: .ghost) { showsAll.toggle() }
                .padding(.leading, Theme.Spacing.xl)
        }
    }

    private func row(_ message: TerminalChatQueuedMessage, index: Int) -> some View {
        Group {
            if queue.edit?.id == message.id {
                TerminalChatQueuedEditor(meta: meta, store: store, composer: composer)
            } else {
                TerminalChatQueuedRow(
                    message: message,
                    isHead: index == 0,
                    isWorking: isWorking,
                    canSend: store.canSendQueued(message.id, in: meta.id),
                    canReorder: queue.messages.count > 1,
                    onSend: { Task { await store.sendQueued(message.id, in: meta.id) } },
                    onEdit: { store.beginEditingQueued(message.id, in: meta.id) },
                    onDelete: { store.removeQueued(message.id, in: meta.id) },
                    onMove: { store.moveQueued(message.id, by: $0, in: meta.id) },
                    onDrag: { dragged(message.id, by: $0) },
                    onDrop: drop
                )
            }
        }
        // Sürüklenen kart altındakinin yazısıyla karışmasın.
        .background(
            drag?.id == message.id ? Theme.Chat.Dock.optionSelected : .clear,
            in: RoundedRectangle(cornerRadius: Theme.Radius.lg)
        )
        .offset(y: drag?.id == message.id ? drag?.offset ?? 0 : 0)
        .overlay(alignment: .top) { dropLine(isShown: drag?.target == index) }
        .overlay(alignment: .bottom) { dropLine(isShown: index == visible.count - 1 && drag?.target == visible.count) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[message.id] = $0 }
        .zIndex(drag?.id == message.id ? 1 : 0)
    }

    private func dropLine(isShown: Bool) -> some View {
        Rectangle()
            .fill(isShown ? Theme.Chat.accent : .clear)
            .frame(height: Theme.Chat.Dock.dropLine)
    }

    // MARK: - Sürükleme

    private func dragged(_ id: UUID, by offset: CGFloat) {
        guard let start = frames[id] else { return }
        let rows = visible.map { frames[$0.id] ?? .zero }
        drag = Drag(id: id, target: Self.target(at: start.midY + offset, rows: rows), offset: offset)
    }

    private func drop() {
        if let drag { store.moveQueued(drag.id, to: drag.target, in: meta.id) }
        drag = nil
    }

    /// İmlecin altındaki aralık: orta çizgisinin üstünde kaldığı ilk satırın önü.
    static func target(at y: CGFloat, rows: [CGRect]) -> Int {
        rows.firstIndex { y < $0.midY } ?? rows.count
    }
}
