import LumiKit
import SwiftUI

/// Görev listesinin araç satırı içindeki güncellemesi (karar 214): ilk listede
/// tamamı, sonrakilerde yalnız değişenler + `Full task list`.
struct TerminalChatPlanUpdateView: View {
    let update: TerminalChatPlanUpdate
    let disclosureKey: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            header
            if let changes = update.changes {
                if changes.isEmpty {
                    Text("Tasks unchanged").font(Theme.Chat.meta)
                } else {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                            TerminalChatTaskRow(status: change.item.status, text: change.sentence, isStruck: false)
                        }
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                }
                fullList
            } else {
                TerminalChatChecklist(items: update.list.items)
            }
            if let explanation = update.list.explanation, !explanation.isEmpty {
                Text(explanation)
                    .font(Theme.Chat.meta)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .foregroundStyle(Theme.Chat.textMuted)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.sm) {
            TerminalChatRowIcon(systemName: TerminalChatToolCategory.plan.iconName)
            Text("Tasks").fontWeight(.medium)
            Text("\(update.list.completedCount)/\(update.list.items.count)")
                .monospacedDigit()
                .accessibilityLabel("\(update.list.completedCount) of \(update.list.items.count) tasks completed")
        }
        .font(Theme.Chat.meta)
    }

    private var fullList: some View {
        TerminalChatDisclosure(key: disclosureKey) { isOpen in
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                TerminalChatRowButton(isOpen: isOpen) { isHovering in
                    HStack(spacing: Theme.Spacing.xs) {
                        Text("Full task list").font(Theme.Chat.meta)
                        TerminalChatChevron(isOpen: isOpen.wrappedValue)
                    }
                    .foregroundStyle(isHovering ? Theme.Chat.hoverText : Theme.Chat.textMuted)
                }
                if isOpen.wrappedValue {
                    TerminalChatChecklist(items: update.list.items).transition(.opacity)
                }
            }
        }
    }
}

/// Görev listesinin tamamı; composer'ın üstündeki şerit de bunu çizer.
struct TerminalChatChecklist: View {
    let items: [TerminalChatTaskList.Item]

    var body: some View {
        if items.isEmpty {
            Text("No tasks").font(Theme.Chat.meta)
        } else {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                ForEach(items) { item in
                    TerminalChatTaskRow(
                        status: item.status,
                        text: item.status == .inProgress ? item.activeText ?? item.text : item.text,
                        isStruck: item.status == .completed || item.status == .skipped
                    )
                }
            }
            .padding(.vertical, Theme.Spacing.xs)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tasks")
        }
    }
}

private struct TerminalChatTaskRow: View {
    let status: TerminalChatTaskList.Status
    let text: String
    let isStruck: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
            Image(systemName: glyph.icon)
                .font(Theme.Chat.icon)
                .foregroundStyle(status == .failed ? Theme.Chat.error : textColor)
                .frame(width: Theme.Chat.iconSlot)
                .accessibilityLabel(glyph.label)
            Text(text)
                .font(Theme.Chat.body.weight(status == .inProgress ? .medium : .regular))
                .strikethrough(isStruck)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(textColor)
    }

    private var textColor: Color { status == .inProgress ? Theme.Chat.textStrong : Theme.Chat.textMuted }

    private var glyph: (icon: String, label: String) {
        switch status {
        case .pending: ("circle", "Pending")
        case .inProgress: ("smallcircle.filled.circle", "In progress")
        case .completed: ("checkmark.circle", "Completed")
        case .skipped: ("minus.circle", "Skipped")
        case .failed: ("xmark.circle", "Failed")
        }
    }
}

private extension TerminalChatPlanUpdate.Change {
    var item: TerminalChatTaskList.Item {
        switch self {
        case .added(let item), .removed(let item), .updated(let item): item
        }
    }

    var sentence: String {
        switch self {
        case .added(let item): return "Added \(item.text)"
        case .removed(let item): return "Removed \(item.text)"
        case .updated(let item):
            switch item.status {
            case .pending: return "Marked pending: \(item.text)"
            case .inProgress: return "Started \(item.text)"
            case .completed: return "Completed \(item.text)"
            case .skipped: return "Skipped \(item.text)"
            case .failed: return "Failed \(item.text)"
            }
        }
    }
}
