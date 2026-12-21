import LumiKit
import LumiState
import SwiftUI

/// Claude'un başlattığı alt ajanın kartı (karar 196, Claude desktop app'in
/// ajan kartı): görev tanımı, ajan tipi + model, durum (koşuyor / arka planda
/// / bitti + araç, token ve süre sayaçları). Tık kartı açar: ajana verilen
/// prompt ve ajanın son raporu (markdown).
struct TerminalChatAgentCard: View {
    let entry: TerminalChatEntry
    let documents: TerminalChatDocumentCache

    @Shell private var shell
    @State private var isExpanded: Bool
    @State private var showsFullPrompt = false

    init(entry: TerminalChatEntry, documents: TerminalChatDocumentCache, startsExpanded: Bool = false) {
        self.entry = entry
        self.documents = documents
        _isExpanded = State(initialValue: startsExpanded)
    }

    var body: some View {
        if let run = entry.agent {
            VStack(alignment: .leading, spacing: 0) {
                header(run)
                if isExpanded {
                    Rectangle().fill(Theme.Chat.divider).frame(height: Theme.Stroke.hairline)
                    details(run)
                }
            }
            .background(Theme.Chat.bubble, in: RoundedRectangle(cornerRadius: Theme.Chat.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Chat.cardRadius)
                    .strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Başlık

    private func header(_ run: TerminalChatAgentRun) -> some View {
        Button {
            withAnimation(Theme.Motion.standardEase) { isExpanded.toggle() }
        } label: {
            HStack(alignment: .top, spacing: Theme.Spacing.md) {
                statusIcon(run.status)
                    .padding(.top, Theme.Spacing.xxs)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(run.description)
                        .font(Theme.Chat.meta.weight(.medium))
                        .foregroundStyle(Theme.Chat.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(subtitle(run))
                        .font(Theme.Chat.caption)
                        .foregroundStyle(Theme.Chat.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.Spacing.md)
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(Theme.Typography.ui(.caption, weight: .semibold))
                    .foregroundStyle(Theme.Chat.textMuted)
                    .padding(.top, Theme.Spacing.xs)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Agent: \(run.description), \(TerminalChatAgentCard.statusText(run.status))")
        .accessibilityHint(isExpanded ? "Hide details" : "Show prompt and result")
    }

    @ViewBuilder
    private func statusIcon(_ status: TerminalChatAgentRun.Status) -> some View {
        switch status {
        case .running, .background:
            LumiSpinner(size: .body, color: Theme.Chat.textSecondary, label: "Agent running")
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.success)
                .accessibilityHidden(true)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.error)
                .accessibilityHidden(true)
        case .stopped:
            Image(systemName: "stop.circle")
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.textMuted)
                .accessibilityHidden(true)
        }
    }

    /// `general-purpose · opus · Done · 26 tool uses · 122k tokens · 6m 51s`.
    private func subtitle(_ run: TerminalChatAgentRun) -> String {
        var parts: [String] = []
        if !run.agentType.isEmpty { parts.append(run.agentType) }
        if let model = run.model, !model.isEmpty { parts.append(model) }
        parts.append(Self.statusText(run.status))
        let stats = TerminalChatFormat.agentStats(run)
        if !stats.isEmpty { parts.append(stats) }
        return parts.joined(separator: " · ")
    }

    static func statusText(_ status: TerminalChatAgentRun.Status) -> String {
        switch status {
        case .running: "Running"
        case .background: "Running in background"
        case .completed: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        }
    }

    // MARK: - Ayrıntı

    private func details(_ run: TerminalChatAgentRun) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            if !run.prompt.isEmpty {
                section("Prompt") {
                    Text(run.prompt)
                        .font(Theme.Chat.meta)
                        .foregroundStyle(Theme.Chat.textSecondary)
                        .lineLimit(showsFullPrompt ? nil : Theme.Chat.promptCollapsedLines)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    TerminalChatDisclosureLink(
                        isExpanded: $showsFullPrompt, more: "Show full prompt", less: "Show less"
                    )
                }
            }
            if let report = run.report, !report.isEmpty {
                section("Result") {
                    MarkdownBlocksView(
                        blocks: documents.document(id: entry.id + ":report", text: report, parser: shell.markdownParser).blocks,
                        context: reportContext,
                        spacing: Theme.Spacing.md
                    )
                }
            } else if !run.isRunning {
                Text("The agent's report isn't in this conversation's transcript.")
                    .font(Theme.Chat.caption)
                    .foregroundStyle(Theme.Chat.textMuted)
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(title.uppercased())
                .font(Theme.Typography.ui(.caption, weight: .semibold))
                .foregroundStyle(Theme.Chat.textMuted)
            content()
        }
    }

    private var reportContext: MarkdownRenderContext {
        var context = MarkdownRenderContext(highlighter: shell.highlighter)
        context.size = .body
        context.style = .chat
        context.showsCodeCopy = true
        return context
    }
}

/// `Show more` / `Show less` bağlantısı — katlanmış uzun metinlerin altında.
struct TerminalChatDisclosureLink: View {
    @Binding var isExpanded: Bool
    var more = "Show more"
    var less = "Show less"

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            Text(isExpanded ? less : more)
                .font(Theme.Chat.caption.weight(.medium))
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textMuted,
            hoverForeground: Theme.Chat.textPrimary,
            background: .clear,
            hoverBackground: .clear,
            cornerRadius: Theme.Radius.sm
        ))
    }
}

#if DEBUG
#Preview("Terminal chat agent cards") {
    let shell = ShellContext.preview()
    return VStack(spacing: 16) {
        TerminalChatAgentCard(
            entry: TerminalChatEntry(
                id: "a1", author: .assistant, text: "", timestamp: .now, kind: .agent,
                agent: TerminalChatAgentRun(
                    toolUseID: "t1", description: "Toast'ları sağ üste taşı",
                    agentType: "general-purpose", model: "opus", prompt: "Lumi reposunda çalışıyorsun…",
                    status: .background
                )
            ),
            documents: TerminalChatDocumentCache()
        )
        TerminalChatAgentCard(
            entry: TerminalChatEntry(
                id: "a2", author: .assistant, text: "", timestamp: .now, kind: .agent,
                agent: TerminalChatAgentRun(
                    toolUseID: "t2", description: "Codex durumunu incele", agentType: "Explore",
                    prompt: "Orca'yı incele", status: .completed, report: "## Bulgu\n\n- Hook + OSC 7501",
                    toolUses: 26, tokens: 121_625, durationMs: 411_456
                )
            ),
            documents: TerminalChatDocumentCache()
        )
    }
    .padding(32)
    .frame(width: 900)
    .background(Theme.Chat.background)
    .environment(\.shell, shell)
}
#endif
