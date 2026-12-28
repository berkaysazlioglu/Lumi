import LumiKit
import LumiState
import SwiftUI

/// İki düzyazı arasındaki bütün araç çağrıları TEK satırdır (karar 214):
/// `Read 3 files and ran 1 command ✓`. Sürerken cümle geniş zamandadır, nabız
/// atar ve yanında son çağrı yazar. Tık üyeleri açar. Araçların gösterdiği
/// görseller satır kapalıyken de görünür.
struct TerminalChatToolRow: View {
    let entry: TerminalChatEntry
    var role = TerminalChatRowRole()
    let documents: TerminalChatDocumentCache

    /// Tek satırlık çağrı adının yanında daima görünen en az genişlik.
    private static var latestMinWidth: CGFloat { Theme.scaled(80) }

    var body: some View {
        let sentence = TerminalChatRunSentence(entry.steps, isLive: role.isLive)
        TerminalChatDisclosure(key: TerminalChatRowKey.make(entry)) { isOpen in
            VStack(alignment: .leading, spacing: 0) {
                TerminalChatRowButton(isOpen: isOpen, holdsReader: !role.isLive) { isHovering in
                    header(sentence, isHovering: isHovering)
                }
                .help(TerminalChatRunSentence.loneCommand(entry.steps)?.detail ?? "")
                if !entry.images.isEmpty {
                    TerminalChatImageStrip(images: entry.images).padding(.top, Theme.Spacing.xs)
                }
                if isOpen.wrappedValue {
                    TerminalChatRunMembers(entry: entry, isTurnRunning: role.isTurnRunning, documents: documents)
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func header(_ sentence: TerminalChatRunSentence, isHovering: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
            TerminalChatRowIcon(systemName: sentence.iconName)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - Theme.Spacing.xxs }
            Text(sentence.text)
                .foregroundStyle(role.isLive || isHovering ? Theme.Chat.textPrimary : Theme.Chat.textMuted)
                .lineSpacing(Theme.Chat.lineSpacing)
                .lineLimit(sentence.isCommandText ? 1 : 2)
                .multilineTextAlignment(.leading)
                .layoutPriority(1)
                .attentionPulse(role.isLive, floor: Theme.Chat.livePulseFloor)
            if let outcome = sentence.outcomeText {
                Text(outcome)
                    .font(Theme.Chat.meta)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .fixedSize()
                    .accessibilityLabel(outcomeLabel(sentence))
            }
            if sentence.isSucceeded {
                Image(systemName: "checkmark")
                    .font(Theme.Typography.ui(.caption, weight: .medium))
                    .foregroundStyle(Theme.Chat.textMuted)
                    .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + Theme.Spacing.xxxs }
                    .accessibilityLabel("Succeeded")
            }
            if let latest = sentence.latest, !latest.isEmpty {
                Text(latest)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: Self.latestMinWidth, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .font(Theme.Chat.body)
        .frame(minHeight: Theme.Chat.rowHeight)
    }

    private func outcomeLabel(_ sentence: TerminalChatRunSentence) -> String {
        var parts: [String] = []
        if sentence.failedCount > 0 { parts.append("Failed tool calls: \(sentence.failedCount)") }
        if sentence.interruptedCount > 0 { parts.append("Interrupted tool calls: \(sentence.interruptedCount)") }
        return parts.joined(separator: ", ")
    }
}
