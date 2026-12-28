import LumiKit
import SwiftUI

/// Ajanın kullanıcıya sorduğu soru (karar 214): cevap beklerken `Awaiting user
/// input:` nabız atar, cevaplanınca `Asked:`; tık soruların tamamını ve verilen
/// cevabı açar. Kendi satırıdır, araç satırına katılmaz.
struct TerminalChatQuestionRow: View {
    let entry: TerminalChatEntry
    let isTrailing: Bool

    static func question(in entry: TerminalChatEntry) -> TerminalChatToolCall? {
        guard let call = entry.tools.first, TerminalChatToolSummary.isQuestion(call) else { return nil }
        return call
    }

    var body: some View {
        if let call = Self.question(in: entry) {
            let isPending = isTrailing && !call.isFinished && !call.isInterrupted
            let questions = call.detail.split(separator: "\n").map(String.init)
            TerminalChatDisclosure(key: TerminalChatRowKey.make(entry)) { isOpen in
                VStack(alignment: .leading, spacing: 0) {
                    TerminalChatRowButton(isOpen: isOpen, isEnabled: !questions.isEmpty) { isHovering in
                        header(questions, isPending: isPending, isOpen: isOpen.wrappedValue, isHovering: isHovering)
                    }
                    if isOpen.wrappedValue { details(questions, answer: call.output).transition(.opacity) }
                }
            }
        }
    }

    private func header(_ questions: [String], isPending: Bool, isOpen: Bool, isHovering: Bool) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            TerminalChatRowIcon(systemName: "ellipsis.bubble")
            Text(Self.title(isPending: isPending, hasQuestion: !questions.isEmpty))
                .foregroundStyle(isPending || isHovering ? Theme.Chat.textPrimary : Theme.Chat.textMuted)
                .fixedSize()
                .attentionPulse(isPending, floor: Theme.Chat.livePulseFloor)
            if let first = questions.first {
                Text(questions.count == 1 ? first : "\(questions.count) questions")
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .lineLimit(1)
                TerminalChatChevron(isOpen: isOpen, isVisible: isHovering).foregroundStyle(Theme.Chat.textMuted)
            }
            Spacer(minLength: 0)
        }
        .font(Theme.Chat.body)
        .frame(minHeight: Theme.Chat.rowHeight)
    }

    static func title(isPending: Bool, hasQuestion: Bool) -> String {
        let words = isPending ? "Awaiting user input" : "Asked"
        return hasQuestion ? words + ":" : words
    }

    private func details(_ questions: [String], answer: String?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                Text(questions.count == 1 ? question : "\(index + 1). \(question)")
                    .foregroundStyle(Theme.Chat.textPrimary)
            }
            if let answer, !answer.isEmpty { Text(answer).foregroundStyle(Theme.Chat.textMuted) }
        }
        .font(Theme.Chat.body)
        .chatLeading()
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(.leading, Theme.Chat.textIndent)
        .padding(.top, Theme.Spacing.xxs)
    }
}
