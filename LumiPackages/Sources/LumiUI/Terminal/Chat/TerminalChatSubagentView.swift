import LumiKit
import LumiState
import SwiftUI

/// Alt ajanın sohbeti (karar 214): ana sohbetin ve composer'ın üstünü kaplar, aynı
/// satırlarla canlı akar, salt okunurdur. Ana sohbet altta yerinde durur; geri
/// dönünce kaldığı yerdedir.
struct TerminalChatSubagentView: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let thread: TerminalChatSubagentThread
    let isOnscreen: Bool

    @Shell private var shell
    @FocusState private var isFocused: Bool

    private var session: TerminalChatStore.Session {
        store.session(for: thread.id) ?? TerminalChatStore.Session()
    }

    private struct FollowKey: Hashable {
        let agentID: String?
        let isOnscreen: Bool
    }

    var body: some View {
        let run = store.subagentRun(thread)
        VStack(spacing: 0) {
            TerminalChatSubagentHeader(meta: meta, store: store, thread: thread, run: run)
            conversation(run)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.chatTerminalID, thread.id)
            VStack(spacing: Theme.Spacing.md) {
                if shell.terminals.isAwaitingDecision(meta.id) { needsYou }
                TerminalChatSubagentFooter(run: run)
            }
            .frame(maxWidth: Theme.Chat.columnWidth)
            .padding(.horizontal, Theme.Chat.gutter)
            .padding(.vertical, Theme.Spacing.lg)
        }
        .background(Theme.Chat.background)
        .contentShape(Rectangle())
        .overlay(alignment: .topTrailing) {
            if session.search.isOpen {
                TerminalChatSearchBar(terminalID: thread.id, search: session.search, store: store)
                    .padding(.top, Theme.Chat.subagentHeader)
            }
        }
        // Yazılanlar alttaki composer'a gitmesin; Esc bir düzey yukarı çıkar.
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        // Klavye yalnız kart aktifse alınır (karar 195): başka kartta yazılırken
        // beliren bir alt ajan görünümü odağı çalmaz. Kart seçilince odak
        // `subagentFocusRequest` ile gelir.
        .onAppear { if shell.terminals.isActive(meta.id) { isFocused = true } }
        .onChange(of: store.reader(for: meta.id).subagentFocusRequest) { isFocused = true }
        .onChange(of: session.search.isOpen) { _, isOpen in if !isOpen { isFocused = true } }
        .onKeyPress(.escape) {
            store.closeSubagent(meta.id)
            return .handled
        }
        .onChange(of: run?.isRunning == true, initial: true) { _, isRunning in
            store.setWorking(isRunning, for: thread.id)
        }
        .task(id: FollowKey(agentID: run?.agentID, isOnscreen: isOnscreen)) {
            guard isOnscreen, let agentID = run?.agentID else { return }
            await store.followSubagent(thread, agentID: agentID)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Subagent conversation")
    }

    @ViewBuilder
    private func conversation(_ run: TerminalChatAgentRun?) -> some View {
        if session.entries.isEmpty {
            TerminalChatSubagentPlaceholder(run: run, documents: store.documents(for: thread.id))
        } else {
            TerminalChatMessageList(
                meta: meta, conversation: thread.id, session: session, store: store,
                documents: store.documents(for: thread.id), scrollToBottomRequest: 0,
                subagentIsRunning: run?.isRunning == true
            )
        }
    }

    private var needsYou: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "questionmark.bubble").foregroundStyle(Theme.Chat.question).accessibilityHidden(true)
            Text("Main agent needs you").foregroundStyle(Theme.Chat.textStrong)
            Spacer(minLength: 0)
            TerminalChatTextButton(title: "Show") { store.closeAllSubagents(meta.id) }
        }
        .font(Theme.Typography.ui(.base))
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.sm)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Chat.floatingRadius)
                .strokeBorder(Theme.Chat.warning, lineWidth: Theme.Stroke.hairline)
        )
    }
}

/// Transkripti olmayan alt ajan: görevi, varsa raporu ve durumunun sözü.
private struct TerminalChatSubagentPlaceholder: View {
    let run: TerminalChatAgentRun?
    let documents: TerminalChatDocumentCache

    var body: some View {
        GeometryReader { geometry in
            let column = TerminalChatColumn(
                available: geometry.size.width, maximum: Theme.Chat.columnWidth,
                gutter: Theme.Chat.gutter(width: geometry.size.width)
            ).width
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    if let prompt = run.flatMap(TerminalChatSubagents.promptEntry) {
                        row(prompt, column: column)
                    }
                    if let run, let report = run.report, !report.isEmpty {
                        row(TerminalChatEntry(id: "subagent-report", author: .assistant, text: report, timestamp: nil), column: column)
                    } else {
                        Text(TerminalChatSubagents.placeholder(run))
                            .font(Theme.Typography.ui(.base))
                            .foregroundStyle(Theme.Chat.textMuted)
                    }
                }
                .frame(width: column, alignment: .leading)
                .padding(.vertical, Theme.Chat.gutter)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func row(_ entry: TerminalChatEntry, column: CGFloat) -> some View {
        TerminalChatRow(entry: entry, highlight: nil, isCurrentMatch: false, documents: documents, columnWidth: column)
    }
}

private struct TerminalChatSubagentFooter: View {
    let run: TerminalChatAgentRun?

    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            Image(systemName: "lock")
                .font(Theme.Typography.ui(.title))
                .foregroundStyle(Theme.Chat.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("Read-only").font(Theme.Typography.ui(.base, weight: .medium)).foregroundStyle(Theme.Chat.textStrong)
                Text("You can't message a subagent").font(Theme.Typography.ui(.body)).foregroundStyle(Theme.Chat.textSecondary)
            }
            Spacer(minLength: Theme.Spacing.md)
            if let run {
                Text(TerminalChatSubagents.details(run))
                    .font(Theme.Typography.ui(.body))
                    .foregroundStyle(Theme.Chat.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Theme.Chat.gutter)
        .padding(.vertical, Theme.Spacing.md)
        .background(Theme.Chat.surface, in: RoundedRectangle(cornerRadius: Theme.Chat.menuRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Chat.menuRadius)
                .strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline)
        )
        .accessibilityElement(children: .combine)
    }
}
