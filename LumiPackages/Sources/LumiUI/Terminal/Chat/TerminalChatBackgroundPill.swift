import LumiKit
import SwiftUI

/// Arka planda koşan alt ajan ve komutlar (karar 196, 214): sohbetin sonunda
/// ortalı hap. Tık listeyi açar; aynı düğme, panelin dışına basış ve Esc kapatır.
///
/// Alt ajan satırı ajanın kendi sohbetini açar. Komut satırı ayrıntısını yerinde
/// açar (`TerminalChatBackgroundTaskRow`); oradaki `Show in chat` sohbetteki
/// satıra götürür. Komutu durdurma eylemi yoktur: chat canlı terminalin üstünde
/// bir örtüdür, arka plan görevini yöneten bir oturumu yoktur.
struct TerminalChatBackgroundPill: View {
    let tasks: [TerminalChatBackgroundTask]
    /// Composer'da durur: mesaj kutusundaki Esc de bu paneli kapatır.
    @Binding var isOpen: Bool
    /// Komutun transkriptteki çağrısı (tam komut, çıktı).
    let call: (TerminalChatBackgroundTask) -> TerminalChatToolCall?
    let onOpenAgent: (TerminalChatBackgroundTask) -> Void
    let onShowInChat: (TerminalChatBackgroundTask) -> Void

    /// Ayrıntısı açık komut.
    @State private var expandedID: String?
    @State private var outside = ChatOutsidePress()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chatCardHeight) private var cardHeight

    private var fade: Animation? { reduceMotion ? nil : Theme.Chat.Dock.fade }

    var body: some View {
        button
            .background { ChatOutsidePressRegion(watcher: outside) }
            // Satır dock sütunu kadar geniştir: panel ona sığar, dar kartta taşmaz.
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) {
                // Kılavuz koşulun DIŞINDADIR: içeride kalınca panel hapın üstüne biniyordu.
                Group { if isOpen { panel } }
                    .alignmentGuide(.top) { $0[.bottom] + Theme.Spacing.md }
            }
            .onExitCommand { isOpen = false }
            .onChange(of: isOpen, initial: true) { _, open in watch(open) }
            .onChange(of: tasks.isEmpty) { _, isEmpty in if isEmpty { isOpen = false } }
            .onDisappear {
                outside.stop()
                isOpen = false
            }
    }

    private var button: some View {
        Button {
            withAnimation(fade) { isOpen.toggle() }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                LumiSpinner(size: .caption, color: Theme.Chat.working, label: "Running")
                Text(Self.title(tasks)).lineLimit(1)
                Image(systemName: isOpen ? "chevron.down" : "chevron.up")
                    .font(Theme.Chat.Dock.chevron)
                    .foregroundStyle(Theme.Chat.textSecondary)
                    .accessibilityHidden(true)
            }
            .font(Theme.Chat.Dock.control)
            .padding(.horizontal, Theme.Spacing.lg)
            .frame(height: Theme.Chat.Dock.chipHeight)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Chat.Dock.radius)
                    .strokeBorder(Theme.Chat.Dock.separator, lineWidth: Theme.Stroke.hairline)
            )
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textStrong,
            hoverForeground: Theme.Chat.textStrong,
            background: Theme.Chat.composer,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Chat.Dock.radius
        ))
        .accessibilityLabel("Background tasks: \(Self.title(tasks))")
        .accessibilityHint(isOpen ? "Collapse" : "Expand")
    }

    /// `1 subagent · 2 commands`
    static func title(_ tasks: [TerminalChatBackgroundTask]) -> String {
        let agents = tasks.filter { $0.kind == .agent }.count
        let commands = tasks.count - agents
        return [
            agents > 0 ? "\(agents) \(agents == 1 ? "subagent" : "subagents")" : nil,
            commands > 0 ? "\(commands) \(commands == 1 ? "command" : "commands")" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: - Panel

    /// Ayrıntı açıkken panel büyür; alçak kartta kartın boyuyla sınırlanır.
    private var maxHeight: CGFloat {
        let limit = expandedID == nil ? Theme.Chat.Dock.backgroundPanelMaxHeight : Theme.Chat.Dock.planMaxHeight
        return min(limit, (cardHeight ?? .infinity) * Theme.Chat.boundedScrollFraction)
    }

    private var panel: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tasks) { task in
                    TerminalChatBackgroundTaskRow(
                        task: task, call: task.kind == .shell ? call(task) : nil, isExpanded: expandedID == task.id,
                        onTap: { tap(task) }, onShowInChat: { show(task) }
                    )
                }
            }
            .padding(Theme.Chat.Dock.popoverPadding)
        }
        .frame(maxWidth: Theme.Chat.Dock.backgroundPanelWidth)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .dockPanelChrome()
        .background { ChatOutsidePressRegion(watcher: outside) }
    }

    /// Alt ajan kendi sohbetine gider; komut ayrıntısını yerinde açar / kapatır.
    private func tap(_ task: TerminalChatBackgroundTask) {
        guard task.kind == .shell else {
            isOpen = false
            return onOpenAgent(task)
        }
        withAnimation(fade) { expandedID = expandedID == task.id ? nil : task.id }
    }

    private func show(_ task: TerminalChatBackgroundTask) {
        isOpen = false
        onShowInChat(task)
    }

    /// Panel açıkken dışına basış kapatır; kapanınca açık ayrıntı da sıfırlanır.
    private func watch(_ open: Bool) {
        guard open else {
            outside.stop()
            expandedID = nil
            return
        }
        outside.watch { withAnimation(fade) { isOpen = false } }
    }
}
