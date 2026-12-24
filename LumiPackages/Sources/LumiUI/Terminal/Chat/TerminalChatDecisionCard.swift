import LumiKit
import LumiState
import LumiWire
import SwiftUI

/// Claude karar beklerken composer'ın yerini alan kart (karar 211): neye izin
/// istendiği (komut, fark, plan) ve TUI'nin o an sunduğu seçenekler; ya da
/// `AskUserQuestion` soruları. Klavye kısayolu bilinçli olarak yoktur: kart
/// yazarken belirir ve basılan bir rakam izni cevaplardı.
struct TerminalChatDecisionCard: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer

    @State private var feedback = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            header
            if let notice = composer.notice {
                TerminalChatNotice(text: notice) { composer.dismissNotice() }
            }
            content
        }
        .padding(Theme.Spacing.lg)
        .composerChrome(border: Theme.Chat.accent)
        .disabled(composer.isAnswering)
        .opacity(composer.isAnswering ? Theme.Interaction.disabledOpacity : 1)
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Claude is waiting for your answer")
        .onChange(of: composer.decision?.id) { _, _ in feedback = "" }
    }

    private var questions: [ChatPromptQuestion]? {
        guard case .questions(let questions) = composer.decision?.content else { return nil }
        return questions
    }

    private var approval: TerminalChatDecision.Approval? {
        guard case .approval(let approval) = composer.decision?.content else { return nil }
        return approval
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: questions == nil ? "hand.raised" : "questionmark.bubble")
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.accent)
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.Chat.body.weight(.medium))
                .foregroundStyle(Theme.Chat.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 0)
            if composer.isAnswering {
                LumiSpinner(size: .caption, color: Theme.Chat.textMuted, label: "Sending your answer")
            }
            TerminalChatTextButton(title: "Show Terminal") { store.toggle(meta.id) }
        }
    }

    private var title: String {
        if let questions { return questions.count == 1 ? "Claude has a question" : "Claude has \(questions.count) questions" }
        if approval?.plan != nil { return "Claude's plan is ready" }
        if let approval { return "Allow \(approval.toolName)?" }
        return composer.decisionMenu?.title ?? "Claude is waiting for your answer"
    }

    @ViewBuilder
    private var content: some View {
        if let questions {
            if composer.isTerminalPromptBusy {
                hint("There is unsent text in Claude's prompt. Send or clear it in the terminal to answer here.")
            } else {
                TerminalChatQuestionForm(
                    questions: questions,
                    draft: composer.questionDraft,
                    onChange: { composer.questionDraft = $0 },
                    onSend: { Task { await store.answerQuestions(meta.id) } },
                    onDismiss: { store.dismissDecision(meta.id) }
                )
            }
        } else {
            details
            if let menu = composer.decisionMenu {
                options(menu)
            } else {
                hint("Answer in the terminal.")
            }
        }
    }

    // MARK: - Neye izin isteniyor

    @ViewBuilder
    private var details: some View {
        if let approval {
            if let plan = approval.plan {
                TerminalChatBoundedScroll(maxHeight: Theme.Chat.planMaxHeight) {
                    TerminalChatMarkdown(id: "plan:" + (composer.decision?.id ?? ""), text: plan, documents: store.documents(for: meta.id))
                }
            } else if let diff = approval.diff {
                TerminalChatBoundedScroll(maxHeight: Theme.Chat.decisionDetailMaxHeight) {
                    TerminalChatDiffView(diff: diff, path: approval.detail)
                }
            } else if !approval.detail.isEmpty {
                codeBlock(approval.detail)
            }
        } else if let context = composer.decisionMenu?.context, !context.isEmpty {
            codeBlock(context)
        }
    }

    private func codeBlock(_ text: String) -> some View {
        TerminalChatBoundedScroll(maxHeight: Theme.Chat.decisionDetailMaxHeight) {
            Text(text)
                .font(Theme.Typography.mono(.label))
                .foregroundStyle(Theme.Chat.codeChipText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.Chat.codeBlock, in: RoundedRectangle(cornerRadius: Theme.Radius.lg))
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(Theme.Chat.meta)
            .foregroundStyle(Theme.Chat.textMuted)
    }

    // MARK: - Seçenekler

    private func options(_ menu: TerminalScreenMenu) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(menu.options) { option in
                if option.takesText {
                    HStack(spacing: Theme.Spacing.sm) {
                        TerminalChatField(placeholder: option.label, text: $feedback) { answer(option) }
                        TerminalChatTextButton(title: "Send") { answer(option) }
                            .disabled(feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    TerminalChatOptionRow(
                        title: option.label, isPrimary: option.number == 1, action: { answer(option) }
                    )
                }
            }
        }
    }

    private func answer(_ option: TerminalScreenMenu.Option) {
        let text = feedback
        guard !option.takesText || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { await store.answer(option, text: text, in: meta.id) }
    }
}

/// `/rewind` seçenekleri (karar 211): Claude'un o mesaj için sunduğu geri
/// yükleme biçimleri.
struct TerminalChatRewindCard: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let rewind: TerminalChatComposer.Rewind

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "arrow.uturn.backward")
                    .font(Theme.Chat.meta)
                    .foregroundStyle(Theme.Chat.accent)
                    .accessibilityHidden(true)
                Text("Go back to before this message")
                    .font(Theme.Chat.body.weight(.medium))
                    .foregroundStyle(Theme.Chat.textPrimary)
                Spacer(minLength: 0)
                TerminalChatTextButton(title: "Cancel") { store.cancelRewind(meta.id) }
            }
            Text(rewind.prompt)
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.textSecondary)
                .lineLimit(2)
            if !rewind.detail.isEmpty {
                Text(rewind.detail)
                    .font(Theme.Chat.meta)
                    .foregroundStyle(Theme.Chat.textMuted)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                ForEach(rewind.menu.options.filter(\.restoresAnything)) { option in
                    TerminalChatOptionRow(title: option.label, isPrimary: false) {
                        Task { await store.applyRewind(option, in: meta.id) }
                    }
                }
            }
        }
        .padding(Theme.Spacing.lg)
        .composerChrome()
    }
}

/// `AskUserQuestion` formu: tek seçimli tek soruda tık doğrudan gönderir,
/// diğerlerinde `Send` toplar. Her soru serbest cevap da kabul eder.
private struct TerminalChatQuestionForm: View {
    let questions: [ChatPromptQuestion]
    let draft: PromptDraft
    let onChange: (PromptDraft) -> Void
    let onSend: () -> Void
    let onDismiss: () -> Void

    private var sendsOnPick: Bool { questions.count == 1 && !questions[0].multiSelect }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            TerminalChatBoundedScroll(maxHeight: Theme.Chat.planMaxHeight) {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    ForEach(Array(questions.enumerated()), id: \.element.id) { index, question in
                        questionView(question, index: index)
                    }
                }
            }
            HStack(spacing: Theme.Spacing.sm) {
                Spacer(minLength: 0)
                TerminalChatTextButton(title: "Dismiss", action: onDismiss)
                TerminalChatTextButton(title: "Send", isPrimary: true, action: onSend)
                    .disabled(!isComplete)
            }
        }
    }

    private func questionView(_ question: ChatPromptQuestion, index: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(question.question)
                .font(Theme.Chat.meta.weight(.medium))
                .foregroundStyle(Theme.Chat.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Theme.Spacing.xxs)
            ForEach(Array(question.options.enumerated()), id: \.element.id) { offset, option in
                let isOn = draft.isSelected(question: index, option: offset)
                TerminalChatOptionRow(
                    title: option.label, detail: option.description ?? "",
                    icon: icon(isOn: isOn, multiple: question.multiSelect), isPrimary: isOn
                ) {
                    pick(offset, of: question, index: index)
                }
            }
            TerminalChatField(placeholder: "Something else…", text: Binding(
                get: { draft.texts[index] ?? "" },
                set: { onChange(typing($0, in: question, index: index)) }
            )) {
                if isComplete { onSend() }
            }
        }
    }

    private func icon(isOn: Bool, multiple: Bool) -> String {
        if multiple { return isOn ? "checkmark.square.fill" : "square" }
        return isOn ? "largecircle.fill.circle" : "circle"
    }

    /// Tek seçimde seçenek ile serbest metin birbirini dışlar.
    private func pick(_ option: Int, of question: ChatPromptQuestion, index: Int) {
        var next = draft.toggling(question: index, option: option, multiSelect: question.multiSelect)
        if !question.multiSelect { next = next.withText("", question: index) }
        onChange(next)
        if sendsOnPick { onSend() }
    }

    private func typing(_ text: String, in question: ChatPromptQuestion, index: Int) -> PromptDraft {
        var next = draft.withText(text, question: index)
        if !question.multiSelect, !text.isEmpty { next.selections[index] = nil }
        return next
    }

    private var isComplete: Bool {
        questions.indices.allSatisfy { index in
            !(draft.selections[index] ?? []).isEmpty
                || !(draft.texts[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
