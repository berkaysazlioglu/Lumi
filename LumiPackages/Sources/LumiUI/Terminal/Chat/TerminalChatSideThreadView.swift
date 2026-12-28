import LumiKit
import LumiState
import SwiftUI

/// `/btw` paneli (karar 211): konuşmaya yazılmayan yan sorular ve cevapları.
/// Listenin üstünde sağ altta durur; ana sohbet arkada akmaya devam eder.
struct TerminalChatSideThreadView: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let thread: TerminalChatSideThread

    @FocusState private var isFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            header
            if thread.exchanges.isEmpty {
                Text("Ask about anything already in this conversation. It isn't added to the chat and Claude can't use tools here.")
                    .font(Theme.Chat.meta)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                exchanges
            }
            @Bindable var thread = thread
            HStack(spacing: Theme.Spacing.sm) {
                TerminalChatField(placeholder: "Ask a side question", text: $thread.draft, onSubmit: ask)
                    .focused($isFieldFocused)
                TerminalChatTextButton(title: "Ask", kind: .primary, isTall: true, action: ask)
                    .disabled(thread.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || thread.isAsking)
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: Theme.Chat.sidePanelWidth)
        .composerChrome()
        .shadow(color: .black.opacity(Theme.Chat.panelShadowOpacity), radius: Theme.Spacing.lg)
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
        .onExitCommand { store.closeSideThread(meta.id) }
        .onAppear { isFieldFocused = true }
        .onChange(of: thread.focusRequest) { _, _ in isFieldFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Side questions")
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text("Side question")
                .font(Theme.Chat.meta.weight(.semibold))
                .foregroundStyle(Theme.Chat.textPrimary)
            Text("/btw")
                .font(Theme.Typography.mono(.label))
                .foregroundStyle(Theme.Chat.textMuted)
            Spacer(minLength: 0)
            if thread.exchanges.contains(where: { $0.state != .asking }) {
                IconButton(systemName: "trash", label: "Clear side questions", size: .label) { store.clearSideThread(meta.id) }
            }
            IconButton(systemName: "xmark", label: "Close", size: .label) { store.closeSideThread(meta.id) }
        }
    }

    private var exchanges: some View {
        ScrollViewReader { proxy in
            TerminalChatBoundedScroll(maxHeight: Theme.Chat.sidePanelMaxHeight) {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    ForEach(thread.exchanges) { exchange in
                        row(exchange).id(exchange.id)
                    }
                }
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: thread.exchanges) { _, exchanges in
                guard let last = exchanges.last else { return }
                proxy.scrollTo(last.id, anchor: .top)
            }
        }
    }

    private func row(_ exchange: TerminalChatSideThread.Exchange) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(exchange.question)
                .font(Theme.Chat.meta.weight(.medium))
                .foregroundStyle(Theme.Chat.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            switch exchange.state {
            case .asking:
                HStack(spacing: Theme.Spacing.sm) {
                    LumiSpinner(size: .caption, color: Theme.Chat.textMuted, label: "Claude is answering")
                    Text("Answering…")
                        .font(Theme.Chat.meta)
                        .foregroundStyle(Theme.Chat.textMuted)
                }
            case .answered(let answer):
                TerminalChatMarkdown(id: "btw:\(exchange.id)", text: answer, documents: store.documents(for: meta.id))
                CopyIconButton(text: answer, label: "Copy answer")
            case .failed(let message):
                Text(message)
                    .font(Theme.Chat.meta)
                    .foregroundStyle(Theme.Chat.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ask() {
        guard !thread.isAsking else { return }
        let question = thread.draft
        Task { await store.askSideQuestion(question, in: meta.id) }
    }
}
