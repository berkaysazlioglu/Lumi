import LumiKit
import LumiState
import SwiftUI

/// Kendi başına duran düşünce (karar 214). Boş düşünce hiç çizilmez.
struct TerminalChatReasoningRow: View {
    let entry: TerminalChatEntry
    let documents: TerminalChatDocumentCache

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(entry.steps) { step in
                if case .thought(let thought) = step {
                    TerminalChatThoughtView(thought: thought, turnID: entry.turnID, documents: documents)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// `Thought for 12s`; tık düşünceyi açar.
struct TerminalChatThoughtView: View {
    let thought: TerminalChatReasoning
    let turnID: String?
    let documents: TerminalChatDocumentCache

    private var isEmpty: Bool { thought.text.allSatisfy(\.isWhitespace) }

    var body: some View {
        if !isEmpty {
            TerminalChatDisclosure(key: TerminalChatRowKey.thought(thought, turnID: turnID)) { isOpen in
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    TerminalChatRowButton(isOpen: isOpen) { isHovering in
                        HStack(spacing: Theme.Spacing.sm) {
                            TerminalChatRowIcon(systemName: "brain")
                            Text(TerminalChatFormat.thoughtTitle(thought))
                                .font(Theme.Chat.body)
                                .foregroundStyle(isHovering ? Theme.Chat.textPrimary : Theme.Chat.textMuted)
                                .lineLimit(1)
                            TerminalChatChevron(isOpen: isOpen.wrappedValue, isVisible: isHovering)
                                .foregroundStyle(Theme.Chat.textMuted)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: Theme.Chat.rowHeight)
                    }
                    if isOpen.wrappedValue {
                        TerminalChatThoughtBody(thought: thought, documents: documents)
                            .transition(.opacity)
                    }
                }
            }
        }
    }
}

/// Düşüncenin metni: her şeyi soluk markdown, kendi içinde kayar. `followsEnd`:
/// ajan hâlâ düşünürken metnin sonu izlenir.
struct TerminalChatThoughtBody: View {
    let thought: TerminalChatReasoning
    let documents: TerminalChatDocumentCache
    var followsEnd = false

    @Shell private var shell

    var body: some View {
        ScrollView(.vertical) {
            MarkdownBlocksView(
                blocks: documents.document(id: "thought:" + thought.id, text: thought.text, parser: shell.markdownParser).blocks,
                context: .chat(shell.highlighter, memoryKey: thought.id, style: .chatMuted)
            )
        }
        .defaultScrollAnchor(followsEnd ? .bottom : .top)
        .frame(maxHeight: Theme.Chat.reasoningMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, Theme.Chat.textIndent)
    }
}
