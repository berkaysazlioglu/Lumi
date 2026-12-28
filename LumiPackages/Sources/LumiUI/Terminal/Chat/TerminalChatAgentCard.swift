import LumiKit
import LumiState
import SwiftUI

/// Alt ajan satırı (karar 196, 214): `Subagent  Codex durumunu incele`; yürüyor
/// ya da hatalıysa durumu da yazar. Tık raporunu açar, `Open` ajanın kendi
/// sohbetini. Biten tur katlanınca da görünür kalır.
struct TerminalChatAgentCard: View {
    let entry: TerminalChatEntry
    let documents: TerminalChatDocumentCache

    @Shell private var shell
    @Environment(\.chatTerminalID) private var terminalID

    var body: some View {
        if let run = entry.agent {
            TerminalChatDisclosure(key: TerminalChatRowKey.make(entry)) { isOpen in
                VStack(alignment: .leading, spacing: 0) {
                    TerminalChatRowButton(isOpen: isOpen) { isHovering in
                        row(run, isOpen: isOpen.wrappedValue, isHovering: isHovering)
                    }
                    if isOpen.wrappedValue { details(run).transition(.opacity) }
                }
            }
            // Zemin sütunun iki yanından taşar; sözcükler sütun kenarında durur.
            .padding(.horizontal, -Theme.Spacing.sm)
        }
    }

    private func row(_ run: TerminalChatAgentRun, isOpen: Bool, isHovering: Bool) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Text("Subagent").fixedSize()
            Text(run.description)
                .foregroundStyle(Theme.Chat.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(run.description)
            if let state = run.status.chatWord {
                HStack(spacing: Theme.Spacing.xs) {
                    if run.isRunning {
                        LumiSpinner(size: .caption, color: Theme.Chat.working, label: "Subagent is working")
                    }
                    Text(state).foregroundStyle(run.status == .failed ? Theme.Chat.error : Theme.Chat.textMuted)
                }
                .fixedSize()
            }
            TerminalChatChevron(isOpen: isOpen, isVisible: isHovering)
            Spacer(minLength: 0)
            if let timestamp = entry.timestamp {
                TerminalChatTimestamp(date: timestamp).opacity(isHovering ? 1 : 0)
            }
        }
        .font(Theme.Chat.body)
        .foregroundStyle(Theme.Chat.textMuted)
        .padding(.horizontal, Theme.Spacing.sm)
        .frame(minHeight: Theme.Chat.eventRowHeight)
        .background(isHovering ? Theme.Chat.rowHover : .clear, in: RoundedRectangle(cornerRadius: Theme.Chat.rowRadius))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Ayrıntı

    private func details(_ run: TerminalChatAgentRun) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            if let report = run.report, !report.isEmpty {
                TerminalChatDisclosure(key: TerminalChatRowKey.make(entry, "report")) { isFull in
                    TerminalChatClampedDetail(isFull: isFull) { markdown(report) }
                }
            } else if !run.prompt.isEmpty {
                Text(run.prompt)
                    .font(Theme.Chat.body)
                    .chatLeading()
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .lineLimit(Self.promptLines)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            footer(run)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.top, Theme.Spacing.sm)
        .padding(.bottom, Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Chat.detailBox, in: RoundedRectangle(cornerRadius: Theme.Chat.boxRadius))
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.top, Theme.Spacing.xxs)
        .padding(.bottom, Theme.Spacing.xs)
    }

    private static let promptLines = 4

    private func markdown(_ report: String) -> some View {
        MarkdownBlocksView(
            blocks: documents.document(id: entry.id + ":report", text: report, parser: shell.markdownParser).blocks,
            context: .chat(shell.highlighter, memoryKey: entry.id)
        )
    }

    /// `Explore · Opus · 26 tool uses · 122k tokens · 6m 51s` + `Open`.
    private func footer(_ run: TerminalChatAgentRun) -> some View {
        let facts = [Self.readable(run.agentType), Self.readable(run.model ?? ""), TerminalChatFormat.agentStats(run)]
            .filter { !$0.isEmpty }
        return HStack(spacing: Theme.Spacing.lg) {
            Text(facts.joined(separator: " · "))
                .font(Theme.Chat.meta)
                .monospacedDigit()
                .foregroundStyle(Theme.Chat.textMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let agentID = run.agentID, let terminalID {
                Button { shell.terminalChat.openSubagent(agentID, in: terminalID) } label: {
                    Text("Open").font(Theme.Chat.meta.weight(.medium))
                }
                .buttonStyle(HoverButtonStyle(
                    foreground: Theme.Chat.textPrimary, hoverForeground: Theme.Chat.textStrong,
                    background: .clear, hoverBackground: .clear, cornerRadius: Theme.Radius.sm
                ))
                .accessibilityLabel("Open \(run.description)")
            }
        }
    }

    /// `general-purpose` → `General purpose`.
    static func readable(_ identifier: String) -> String {
        let words = identifier.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// Dört satırdan uzun içerik solarak kesilir, `Show more` tamamını açar.
struct TerminalChatClampedDetail<Content: View>: View {
    @Binding var isFull: Bool
    @ViewBuilder let content: Content

    var body: some View {
        if isFull {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                content
                TerminalChatShowMoreButton(isOpen: $isFull)
            }
        } else {
            ChatHeightProposal(height: Theme.Chat.detailClampHeight + Theme.Chat.rowHeight) {
                ViewThatFits(in: .vertical) {
                    content
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        content
                            .frame(height: Theme.Chat.detailClampHeight, alignment: .top)
                            .clipped()
                            .mask {
                                VStack(spacing: 0) {
                                    Rectangle()
                                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                        .frame(height: Theme.Chat.detailClampFade)
                                }
                            }
                            .contentShape(Rectangle())
                        TerminalChatShowMoreButton(isOpen: $isFull)
                    }
                }
            }
        }
    }
}

extension TerminalChatAgentRun.Status {
    /// Bitmiş ajanın durumu yazılmaz.
    var chatWord: String? {
        switch self {
        case .running, .background: "Working"
        case .completed: nil
        case .failed: "Failed"
        case .stopped: "Stopped"
        }
    }
}

#if DEBUG
#Preview("Terminal chat agent rows") {
    let shell = ShellContext.preview()
    return VStack(spacing: 6) {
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
    .frame(width: 800)
    .background(Theme.Chat.background)
    .environment(\.shell, shell)
}
#endif
