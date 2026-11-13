import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Kart içeriğinin üstüne binen chat görünümü (karar 154). Terminal view'ı
/// altta yerinde kalır ve PTY akmaya devam eder; düğmeyle dönüş anlıktır.
struct TerminalChatOverlay: View {
    let meta: TerminalMeta

    @Shell private var shell

    var body: some View {
        if shell.terminalChat.isOpen(meta.id) {
            TerminalChatView(meta: meta, store: shell.terminalChat)
        }
    }
}

/// Claude oturumunun transkripti balonlar hâlinde: kullanıcı sağda, Claude
/// solda (markdown). Salt okunur — yazmak için terminale dönülür.
struct TerminalChatView: View {
    private static let bottomID = "terminal-chat-bottom"
    /// Okunabilir satır uzunluğu (markdown önizlemesiyle aynı ölçü).
    private static var readableWidth: CGFloat { Theme.scaled(980) }

    let meta: TerminalMeta
    let store: TerminalChatStore

    @Shell private var shell
    @State private var documents = TerminalChatDocumentCache()
    @State private var isAtBottom = true

    private var session: TerminalChatStore.Session {
        store.session(for: meta.id) ?? TerminalChatStore.Session()
    }

    /// Takip edilen transkript; `/clear` yeni kimlik getirince görev yenilenir.
    private struct FollowKey: Hashable {
        let sessionID: String?
        let repoPath: String
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bgSurface)
            .overlay(alignment: .topTrailing) {
                if session.search.isOpen {
                    TerminalChatSearchBar(terminalID: meta.id, search: session.search, store: store)
                        .padding(Theme.Spacing.sm)
                }
            }
            // Chat'e tık kartı seçer (⌘F hedefi) ama klavye terminale gitmez.
            .simultaneousGesture(TapGesture().onEnded {
                if shell.terminals.activeTerminalID != meta.id { shell.terminals.focus(meta.id) }
                releaseTerminalKeyboard()
            })
            .onAppear(perform: releaseTerminalKeyboard)
            .task(id: FollowKey(sessionID: meta.claudeSessionID, repoPath: meta.repoPath)) {
                guard let sessionID = meta.claudeSessionID else { return }
                await store.follow(meta.id, sessionID: sessionID, repoPath: meta.repoPath)
            }
    }

    @ViewBuilder
    private var content: some View {
        if meta.claudeSessionID == nil {
            placeholder("No Claude session in this terminal")
        } else if !session.isLoaded {
            ProgressView().controlSize(.small)
        } else if session.entries.isEmpty {
            placeholder("No messages yet")
        } else {
            messageList
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.ui(.body))
            .foregroundStyle(Theme.textMuted)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    if session.hiddenCount > 0 {
                        loadEarlierButton(proxy: proxy)
                    }
                    ForEach(session.visibleEntries) { entry in
                        TerminalChatRow(
                            entry: entry,
                            highlight: highlight,
                            isCurrentMatch: entry.id == session.currentMatchID,
                            documents: documents
                        )
                        .id(entry.id)
                    }
                    Color.clear
                        .frame(height: Theme.Stroke.hairline)
                        .id(Self.bottomID)
                        .onAppear { isAtBottom = true }
                        .onDisappear { isAtBottom = false }
                }
                .frame(maxWidth: Self.readableWidth)
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.vertical, Theme.Spacing.lg)
                .frame(maxWidth: .infinity)
            }
            // Alttayken yeni mesajla birlikte kayar; yukarıdayken yerinde kalır.
            .defaultScrollAnchor(.bottom)
            .overlay(alignment: .bottom) {
                if !isAtBottom {
                    jumpToBottomButton(proxy: proxy)
                }
            }
            .onChange(of: session.currentMatchID) { _, id in
                guard let id else { return }
                withAnimation(Theme.Motion.standardEase) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var highlight: MarkdownTextHighlight? {
        guard let query = session.highlightQuery, let needle = query.needle else { return nil }
        return MarkdownTextHighlight(needle: needle, options: query.compareOptions)
    }

    private func loadEarlierButton(proxy: ScrollViewProxy) -> some View {
        Button {
            // Sayfa üstte açılırken okunan yer kaymasın: eski ilk balon tutulur.
            let anchor = session.visibleEntries.first?.id
            store.loadEarlier(meta.id)
            if let anchor {
                DispatchQueue.main.async { proxy.scrollTo(anchor, anchor: .top) }
            }
        } label: {
            Text("Load earlier messages (\(session.hiddenCount))")
                .font(Theme.Typography.ui(.label))
                .foregroundStyle(Theme.accentPrimary)
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.xs)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    private func jumpToBottomButton(proxy: ScrollViewProxy) -> some View {
        Button {
            withAnimation(Theme.Motion.standardEase) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
        } label: {
            Label("Jump to bottom", systemImage: "arrow.down")
                .font(Theme.Typography.ui(.label, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.xs)
                .background(Theme.bgElevated)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.border, lineWidth: Theme.Stroke.hairline))
        }
        .buttonStyle(.plain)
        .padding(.bottom, Theme.Spacing.md)
    }

    /// Chat açıkken yazılan tuşlar görünmeyen terminale (Claude prompt'una)
    /// düşmesin: klavye odağı pencereye bırakılır. Bir tur sonra — kart seçimi
    /// terminale odak isteğini aynı turda verir.
    private func releaseTerminalKeyboard() {
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow, !(window.firstResponder is NSText) else { return }
            window.makeFirstResponder(nil)
        }
    }
}

/// Balon başına parse edilmiş markdown — satır her yeniden çizildiğinde
/// (hover, arama) aynı metin yeniden parse edilmesin.
@MainActor
final class TerminalChatDocumentCache {
    private var documents: [String: MarkdownDocument] = [:]

    func document(for entry: TerminalChatEntry, parser: any MarkdownParsing) -> MarkdownDocument {
        if let cached = documents[entry.id] { return cached }
        let document = parser.parse(entry.text)
        documents[entry.id] = document
        return document
    }
}

#if DEBUG
#Preview("Terminal chat") {
    let shell = ShellContext.preview()
    return TerminalChatRow(
        entry: TerminalChatEntry(id: "1", author: .assistant, text: "Merhaba **dünya**\n\n```swift\nlet a = 1\n```", timestamp: .now),
        highlight: nil,
        isCurrentMatch: false,
        documents: TerminalChatDocumentCache()
    )
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
    .environment(\.shell, shell)
}
#endif
