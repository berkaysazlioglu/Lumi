import LumiKit
import SwiftUI

/// Arka plan panelinin satırı. Alt ajanda tık ajanın kendi sohbetini açar.
/// Komutta tık ayrıntıyı satırın İÇİNDE açar, aynı satıra ikinci tık kapatır:
/// komutun tamamı (kopyalanır), transkriptte varsa çıktısı ve sohbetteki yerine
/// götüren `Show in chat`. Çıktı canlı değildir — kaynak yalnız transkripttir.
struct TerminalChatBackgroundTaskRow: View {
    let task: TerminalChatBackgroundTask
    /// Komutun transkriptteki çağrısı; alt ajanda `nil`.
    let call: TerminalChatToolCall?
    let isExpanded: Bool
    let onTap: () -> Void
    let onShowInChat: () -> Void

    /// Komut ve çıktı kutusu bundan sonra kendi içinde kayar.
    private static var boxMaxHeight: CGFloat { Theme.scaled(112) }

    private var isCommand: Bool { task.kind == .shell }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TerminalChatPopoverRow(action: onTap) { header }
                .help(Self.command(of: task, call: call))
                .accessibilityValue(isCommand ? (isExpanded ? "Expanded" : "Collapsed") : "")
            if isCommand, isExpanded { detail.transition(.opacity) }
        }
    }

    /// Komutun tamamı; transkriptte bulunamazsa satırın kısa başlığı.
    static func command(of task: TerminalChatBackgroundTask, call: TerminalChatToolCall?) -> String {
        guard let call else { return task.title }
        let command = call.detail.isEmpty ? call.label : call.detail
        return command.isEmpty ? task.title : command
    }

    /// Transkriptteki çıktı; boşsa `nil` (`No output yet.`).
    static func output(of call: TerminalChatToolCall?) -> String? {
        guard let output = call?.output.map(TerminalChatOutputText.tidied), output.contains(where: { !$0.isWhitespace }) else {
            return nil
        }
        return output.count > Theme.Chat.outputCharacterLimit ? String(output.prefix(Theme.Chat.outputCharacterLimit)) + "…" : output
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: isCommand ? "terminal" : "sparkles")
                .foregroundStyle(Theme.Chat.textMuted)
                .frame(width: Theme.Chat.Dock.glyphColumn)
                .accessibilityHidden(true)
            Text(task.title.isEmpty ? (isCommand ? "Command" : "Subagent") : task.title)
                .foregroundStyle(Theme.Chat.textStrong)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            // Alt ajanda ok "git" der; komutta açılınca döner.
            Image(systemName: "chevron.right")
                .font(Theme.Chat.Dock.chevron)
                .foregroundStyle(Theme.Chat.textMuted)
                .rotationEffect(.degrees(isCommand && isExpanded ? 90 : 0))
                .accessibilityHidden(true)
        }
        .font(Theme.Chat.Dock.control)
    }

    // MARK: - Ayrıntı

    private var detail: some View {
        let command = Self.command(of: task, call: call)
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.sm) {
                heading("Command")
                Spacer(minLength: 0)
                TerminalChatCopyButton(text: command, label: "Copy command")
            }
            box(command)
            heading("Output").padding(.top, Theme.Spacing.xs)
            if let output = Self.output(of: call) {
                box(output)
            } else {
                Text("No output yet.")
                    .font(Theme.Chat.Dock.control)
                    .foregroundStyle(Theme.Chat.textMuted)
            }
            HStack {
                Spacer(minLength: 0)
                TerminalChatTextButton(title: "Show in chat", icon: "arrow.up.right", action: onShowInChat)
                    .help("Go to this command in the conversation")
            }
            .padding(.top, Theme.Spacing.xs)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.md)
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Theme.Chat.caption.weight(.semibold))
            .foregroundStyle(Theme.Chat.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    /// Mono, sarılan, seçilebilir metin; uzunsa kendi içinde kayar.
    private func box(_ text: String) -> some View {
        TerminalChatScrollBox(maxHeight: Self.boxMaxHeight) {
            Text(text)
                .font(Theme.Chat.code)
                .lineSpacing(Theme.Chat.outputLineSpacing)
                .foregroundStyle(Theme.Chat.codeText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .chatCodeBox()
    }
}
