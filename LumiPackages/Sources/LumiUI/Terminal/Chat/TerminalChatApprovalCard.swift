import LumiKit
import LumiState
import SwiftUI

/// İzin ve plan kartı (karar 214): neye izin istendiği ve TUI'nin o an sunduğu
/// seçenekler. Seçenekler ekrandaki menüden gelir; `1`–`9` onları seçer.
struct TerminalChatApprovalCard: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer
    let keys: (@escaping (TerminalChatPromptKeys.Key) -> Void) -> TerminalChatPromptKeys
    let onFold: () -> Void

    @State private var feedback = ""

    private var agentName: String { store.agentName(for: meta.id) }

    private var approval: TerminalChatDecision.Approval? {
        guard case .approval(let approval) = composer.decision?.content else { return nil }
        return approval
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            header
            details
            if let menu = composer.decisionMenu, TerminalChatDecisionCard.questions(composer) == nil {
                options(menu)
            } else {
                answerInTerminal
            }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.lg)
        .background { keys(handle) }
        .composerChrome(border: Theme.Chat.Dock.cardBorder)
        .onChange(of: composer.decision?.id) { _, _ in feedback = "" }
    }

    // MARK: - Başlık

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
            Image(systemName: approval?.plan == nil ? "exclamationmark.shield.fill" : "pencil.and.ruler")
                .font(Theme.Typography.ui(.title))
                .foregroundStyle(approval?.plan == nil ? Theme.Chat.Dock.caution : Theme.Chat.textSecondary)
                .accessibilityHidden(true)
            Text(TerminalChatDecisionCard.title(composer, agentName: agentName))
                .font(Theme.Chat.Dock.title)
                .foregroundStyle(Theme.Chat.textStrong)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if composer.isAnswering {
                LumiSpinner(size: .caption, color: Theme.Chat.textMuted, label: "Sending your answer")
            }
            if canFold {
                TerminalChatIconButton(systemName: "terminal", label: "Answer in the terminal") { store.toggle(meta.id) }
                TerminalChatIconButton(systemName: "chevron.down", label: "Collapse", action: onFold)
            }
        }
    }

    /// Ne istendiği bilinmiyorsa kart yalnız terminale yollar; katlanmaz.
    private var canFold: Bool { composer.decision != nil || composer.decisionMenu != nil }

    // MARK: - Neye izin isteniyor

    @ViewBuilder
    private var details: some View {
        if composer.isTerminalPromptBusy {
            hint("There is unsent text in \(agentName)'s prompt. Send or clear it in the terminal to answer here.")
        } else if let approval {
            if let plan = approval.plan {
                TerminalChatBoundedScroll(maxHeight: Theme.Chat.Dock.planMaxHeight) {
                    TerminalChatMarkdown(
                        id: "plan:" + (composer.decision?.id ?? ""), text: plan, documents: store.documents(for: meta.id)
                    )
                }
            } else if let diff = approval.diff {
                TerminalChatBoundedScroll(maxHeight: Theme.Chat.Dock.requestMaxHeight) {
                    TerminalChatDiffView(diff: diff, path: approval.detail)
                }
            } else if !approval.detail.isEmpty {
                TerminalChatRequestBlock(text: approval.detail)
            }
            if !approval.reason.isEmpty { hint("Reason: \(approval.reason)") }
        } else if let context = composer.decisionMenu?.context, !context.isEmpty {
            TerminalChatRequestBlock(text: context)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(Theme.Chat.body)
            .foregroundStyle(Theme.Chat.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var answerInTerminal: some View {
        TerminalChatTextButton(title: "Answer in terminal", kind: .primary, isTall: true) { store.toggle(meta.id) }
    }

    // MARK: - Seçenekler

    @ViewBuilder
    private func options(_ menu: TerminalScreenMenu) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            TerminalChatChoices(choices: menu.options.filter { !$0.takesText }.map {
                .init(
                    id: $0.number, title: $0.label, detail: $0.detail, hint: "\($0.number)", isPrimary: $0.number == 1
                )
            }) { answer($0, in: menu) }
            if let option = menu.options.first(where: \.takesText) {
                HStack(alignment: .bottom, spacing: Theme.Spacing.md) {
                    TerminalChatField(placeholder: option.label + "…", text: $feedback) { answer(option.number, in: menu) }
                    TerminalChatTextButton(title: "Send", isTall: true) { answer(option.number, in: menu) }
                        .disabled(isFeedbackEmpty)
                }
            }
        }
    }

    private var isFeedbackEmpty: Bool { feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func answer(_ number: Int, in menu: TerminalScreenMenu) {
        guard let option = menu.options.first(where: { $0.number == number }), !option.takesText || !isFeedbackEmpty else { return }
        let text = feedback
        Task { await store.answer(option, text: text, in: meta.id) }
    }

    /// ↩ izin vermez (karar 211): onay ya tık ya da görünen rakamdır.
    private func handle(_ key: TerminalChatPromptKeys.Key) {
        switch key {
        case .digit(let number):
            if let menu = composer.decisionMenu { answer(number, in: menu) }
        case .escape:
            if canFold { onFold() }
        case .up, .down, .left, .right, .tab, .enter:
            break
        }
    }
}

/// İstenen komut / girdi: mono blok, uzunsa ilk satırları + `Details`.
struct TerminalChatRequestBlock: View {
    let text: String

    @State private var isExpanded = false

    static let collapsedLines = 4
    static let collapsedCharacters = 512

    static func isLong(_ text: String) -> Bool {
        text.count > collapsedCharacters || text.split(separator: "\n", omittingEmptySubsequences: false).count > collapsedLines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            if isExpanded {
                TerminalChatBoundedScroll(maxHeight: Theme.Chat.Dock.requestMaxHeight) { request }
            } else {
                request.lineLimit(Self.collapsedLines)
            }
            if Self.isLong(text) {
                TerminalChatTextButton(
                    title: isExpanded ? "Show less" : "Details", icon: isExpanded ? "chevron.up" : "chevron.down", kind: .ghost
                ) { isExpanded.toggle() }
                    .padding(.leading, -Theme.Spacing.md)
            }
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Chat.Dock.request, in: RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius))
        // Sıradaki izin aynı görünümü yeniden kullanır: önceki isteğin açıklığı ona taşınmaz.
        .onChange(of: text) { isExpanded = false }
    }

    private var request: some View {
        Text(text)
            .font(Theme.Typography.mono(.body))
            .foregroundStyle(Theme.Chat.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Seçenek düğmeleri: sığarsa yan yana, uzun etiketlerde alt alta tam genişlik.
struct TerminalChatChoices: View {
    struct Choice: Identifiable, Equatable {
        let id: Int
        let title: String
        /// Menünün seçeneğe verdiği açıklama; varsa seçenekler alt alta dizilir.
        var detail = ""
        /// Klavyedeki rakamı.
        let hint: String?
        let isPrimary: Bool
    }

    let choices: [Choice]
    let onPick: (Int) -> Void

    var body: some View {
        if choices.contains(where: { !$0.detail.isEmpty }) {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.md) {
                    ForEach(choices) { button($0, fills: false).fixedSize() }
                }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            ForEach(choices) { button($0, fills: true) }
        }
    }

    private func button(_ choice: Choice, fills: Bool) -> some View {
        Button { onPick(choice.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(choice.title).fontWeight(.medium)
                    if !choice.detail.isEmpty {
                        Text(choice.detail).font(Theme.Chat.meta).opacity(Self.detailOpacity)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                if fills { Spacer(minLength: 0) }
                if let hint = choice.hint {
                    Text(hint)
                        .font(Theme.Chat.caption)
                        .monospacedDigit()
                        .opacity(Self.hintOpacity)
                        .accessibilityHidden(true)
                }
            }
            .font(Theme.Chat.body)
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(minHeight: Theme.Chat.Dock.controlSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: choice.isPrimary ? Theme.Chat.accentForeground : Theme.Chat.textStrong,
            hoverForeground: choice.isPrimary ? Theme.Chat.accentForeground : Theme.Chat.textStrong,
            background: choice.isPrimary ? Theme.Chat.accent : Theme.Chat.Dock.button,
            hoverBackground: choice.isPrimary ? Theme.Chat.accent.opacity(Self.primaryHoverOpacity) : Theme.Chat.hover,
            cornerRadius: Theme.Radius.lg
        ))
        .accessibilityLabel(choice.title)
    }

    private static let hintOpacity = 0.6
    private static let detailOpacity = 0.75
    private static let primaryHoverOpacity = 0.9
}
