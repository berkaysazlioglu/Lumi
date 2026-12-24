import AppKit
import LumiKit
import LumiState
import SwiftUI
import UniformTypeIdentifiers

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

/// Claude oturumunun transkripti Claude desktop app dilinde (karar 192):
/// nötr koyu zemin, ortalı dar okuma sütunu, sağda kullanıcı balonları, solda
/// Claude'un markdown'ı, soluk araç satırları, görseller; altta aynı sütunda
/// composer — mesaj Claude'un prompt'una PTY'den yazılır.
struct TerminalChatView: View {
    let meta: TerminalMeta
    let store: TerminalChatStore

    @Shell private var shell
    @State private var scrollToBottomRequest = 0
    /// Kart gerçekten ekranda mı (karar 207): örtülü pencerede ya da kaydırma
    /// alanının dışındaki kartta transkript yoklanmaz.
    @State private var isOnscreen = true
    /// Arka plan görev çipinden seçilen satır (liste ona kayar).
    @State private var revealRequest: TerminalChatRevealRequest?

    private var session: TerminalChatStore.Session {
        store.session(for: meta.id) ?? TerminalChatStore.Session()
    }

    /// Takip edilen transkript; `/clear` yeni kimlik getirince görev yenilenir.
    /// Kart ekrandan çıkınca görev durur, dönünce kalınan yerden sürer.
    private struct FollowKey: Hashable {
        let sessionID: String?
        let repoPath: String
        let isOnscreen: Bool
    }

    var body: some View {
        GeometryReader { geometry in
            column
                .environment(\.chatCardHeight, geometry.size.height)
                .environment(\.popoverMenuStyle, .chat)
        }
    }

    private var column: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.chatTerminalID, meta.id)
                .environment(\.openURL, OpenURLAction { url in
                    shell.openChatLink(url, workingDirectory: meta.repoPath)
                    return .handled
                })
                .overlay(alignment: .bottomTrailing) {
                    let thread = store.composer(for: meta.id).sideThread
                    if thread.isOpen {
                        TerminalChatSideThreadView(meta: meta, store: store, thread: thread)
                            .padding(Theme.Spacing.lg)
                    }
                }
            if !session.backgroundTasks.isEmpty {
                TerminalChatBackgroundTasksBar(tasks: session.backgroundTasks, onPick: reveal)
                    .frame(maxWidth: Theme.Chat.columnWidth)
                    .padding(.horizontal, Theme.Spacing.xl)
                    .padding(.top, Theme.Spacing.xs)
                    .frame(maxWidth: .infinity)
            }
            if meta.status == .working, !session.queue.isEmpty {
                TerminalChatQueueBar(queue: session.queue, isEditing: store.composer(for: meta.id).isEditingQueue) {
                    Task { await store.editQueue(meta.id) }
                }
                .frame(maxWidth: Theme.Chat.columnWidth)
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.top, Theme.Spacing.xs)
                .frame(maxWidth: .infinity)
            }
            TerminalChatComposerView(
                meta: meta,
                store: store,
                composer: store.composer(for: meta.id),
                onSend: {
                    store.showLatest(meta.id)
                    scrollToBottomRequest += 1
                }
            )
            .frame(maxWidth: Theme.Chat.columnWidth)
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.lg)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Chat.background)
        .overlay(alignment: .topTrailing) {
            if session.search.isOpen {
                TerminalChatSearchBar(terminalID: meta.id, search: session.search, store: store)
                    .padding(Theme.Spacing.sm)
            }
        }
        // Chat'e tık kartı seçer (⌘F hedefi) ama klavye terminale gitmez.
        .simultaneousGesture(TapGesture().onEnded(selectCard))
        .onDrop(of: [.fileURL], isTargeted: nil, perform: dropFiles)
        .onAppear(perform: reclaimKeyboardIfActive)
        .onOnscreenChange { isOnscreen = $0 }
        .task(id: DecisionKey(isAwaiting: shell.terminals.isAwaitingDecision(meta.id), isOnscreen: isOnscreen)) {
            await followDecision()
        }
        .task(id: meta.status) {
            // Durum hook'la değişir, alt satır az sonra çizilir.
            try? await Task.sleep(for: Self.screenSettle)
            store.refreshPermissionMode(meta.id)
        }
        .task(id: FollowKey(sessionID: meta.claudeSessionID, repoPath: meta.repoPath, isOnscreen: isOnscreen)) {
            guard isOnscreen, let sessionID = meta.claudeSessionID else { return }
            await store.follow(meta.id, sessionID: sessionID, repoPath: meta.repoPath)
        }
    }

    private struct DecisionKey: Hashable {
        let isAwaiting: Bool
        let isOnscreen: Bool
    }

    private static let screenSettle: Duration = .milliseconds(400)

    /// Karar beklenirken kart ekrandaki menüyle eşitlenir (karar 211): menü
    /// hook'tan sonra çizilir ve ardışık izinler sinyali değiştirmez.
    private func followDecision() async {
        repeat {
            store.refreshDecision(meta.id)
            guard isOnscreen, shell.terminals.isAwaitingDecision(meta.id) else { return }
            try? await Task.sleep(for: Self.screenSettle)
        } while !Task.isCancelled
    }

    @ViewBuilder
    private var content: some View {
        if meta.claudeSessionID == nil && session.entries.isEmpty {
            placeholder("No Claude session in this terminal")
        } else if !session.isLoaded {
            LumiSpinner(color: Theme.Chat.textMuted)
        } else if session.entries.isEmpty && session.pending.isEmpty && meta.status != .working && !session.isCompacting {
            placeholder("No messages yet")
        } else {
            TerminalChatMessageList(
                meta: meta,
                session: session,
                store: store,
                documents: store.documents(for: meta.id),
                scrollToBottomRequest: scrollToBottomRequest,
                revealRequest: revealRequest
            )
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(Theme.Chat.body)
            .foregroundStyle(Theme.Chat.textMuted)
    }

    /// Görevin satırı sayfalanmış kısımdaysa önce açılır, sonra liste ona kayar.
    private func reveal(_ task: TerminalChatBackgroundTask) {
        store.reveal(entryID: task.entryID, in: meta.id)
        revealRequest = TerminalChatRevealRequest(entryID: task.entryID, serial: (revealRequest?.serial ?? 0) + 1)
    }

    // MARK: - Klavye

    /// Kart başka bir terminaldeyken tık onu seçer; seçim terminale klavye
    /// odağı verdiğinden odak bir tur sonra geri alınır.
    private func selectCard() {
        guard shell.terminals.activeTerminalID != meta.id else { return }
        shell.terminals.focus(meta.id)
        reclaimKeyboard()
    }

    /// Görünüm belirdiğinde klavye yalnız kart aktifse alınır (karar 195):
    /// arka planda doğan bir Claude terminalinin chat'i, yazılmakta olan
    /// terminalden odağı çalmaz.
    private func reclaimKeyboardIfActive() {
        guard shell.terminals.activeTerminalID == meta.id else { return }
        reclaimKeyboard()
    }

    /// Yazılan tuşlar görünmeyen terminale (Claude prompt'una) düşmesin:
    /// composer yazılabiliyorsa odak onda, değilse pencereye bırakılır. Bir tur
    /// sonra — kart seçimi terminale odak isteğini aynı turda verir.
    private func reclaimKeyboard() {
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow, !(window.firstResponder is NSText) else { return }
            if store.composerAvailability(meta.id).acceptsInput {
                store.focusComposer(meta.id)
            } else {
                window.makeFirstResponder(nil)
            }
        }
    }

    // MARK: - Sürükle-bırak

    /// Bırakılan dosyalar composer'a eklenir (yalnız yazılabilirken).
    private func dropFiles(_ providers: [NSItemProvider]) -> Bool {
        guard store.composerAvailability(meta.id).acceptsInput else { return false }
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        let id = meta.id
        for provider in fileProviders {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                let path = url.path
                Task { @MainActor in store.addAttachments(paths: [path], to: id) }
            }
        }
        return true
    }
}

/// Listeyi bir satıra kaydırma isteği; aynı satır yeniden istenebilsin diye numaralı.
struct TerminalChatRevealRequest: Equatable {
    let entryID: String
    let serial: Int
}
