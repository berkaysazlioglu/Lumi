import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Chat'in mesaj kutusu (karar 192, 214): cevap şeridi, ekler, içerikle büyüyen
/// metin alanı ve alt satır tek kartta. Ajan çalışırken ↩ mesajı kuyruğa koyar,
/// ⌘↩ koşan tura yollar (ayar tersine çevirir).
///
/// Ajan karar beklerken de yazılabilir — mesaj sıraya girer, menüye düşmez.
/// Terminalde ajan yoksa kutunun yerinde nedeni durur.
struct TerminalChatComposerView: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer
    /// Üstünde yapışık bir kutu (limit kartı) var.
    var joinsAbove = false
    /// Gönderimden sonra (liste dibe insin diye).
    var onSend: () -> Void = {}
    /// Cevap verilen mesajın satırına git.
    var onRevealEntry: (String) -> Void = { _ in }

    @Shell private var shell
    @Environment(\.chatCardHeight) private var cardHeight
    @State private var isCommandHeld = false

    /// Karar 195: alan kendiliğinden yalnız aktif kartta odaklanır — arka
    /// planda açılan / yeniden yazılabilir olan chat klavyeyi çalmaz.
    private var isActiveCard: Bool { shell.terminals.isActive(meta.id) }

    var body: some View {
        if store.composerAvailability(meta.id) == .agentNotRunning {
            notRunning
        } else {
            card
        }
    }

    // MARK: - Kart

    private var card: some View {
        let send = sendState
        return VStack(alignment: .leading, spacing: 0) {
            if let reply = composer.reply {
                TerminalChatReplyStrip(
                    reply: reply, onShowOriginal: { onRevealEntry(reply.entryID) }, onCancel: { store.cancelReply(meta.id) }
                )
                .padding(.bottom, Theme.Spacing.sm)
            }
            if !composer.attachments.isEmpty {
                TerminalChatAttachmentRow(attachments: composer.attachments) { store.removeAttachment($0, from: meta.id) }
                    .padding(.horizontal, Theme.Spacing.xs)
                    .padding(.top, Theme.Spacing.sm)
                    .padding(.bottom, Theme.Spacing.md)
            }
            field
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
            TerminalChatComposerToolbar(
                meta: meta, store: store, composer: composer, send: send,
                onAttach: chooseFiles, onSend: { performSend(send) }, onCommandSent: onSend
            )
            .padding(.top, Theme.Spacing.xxs)
        }
        .padding(Theme.Chat.Dock.cardPadding)
        .composerChrome(joinsAbove: joinsAbove)
        .overlay(alignment: .top) {
            menus.alignmentGuide(.top) { $0[.bottom] + Theme.Chat.Dock.menuGap }
        }
        .disabled(composer.isRewinding)
        .opacity(composer.isRewinding ? Theme.Interaction.disabledOpacity : 1)
        .commandKeyHold(isActive: isActiveCard && (isWorking || !composer.queue.isEmpty), isHeld: $isCommandHeld)
        .onChange(of: MentionTrigger(draft: composer.draft, caret: composer.caret)) { _, _ in store.updateMentions(meta.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Message box")
    }

    private var isWorking: Bool { store.composerAvailability(meta.id).isWorking }

    private var field: some View {
        ZStack(alignment: .topLeading) {
            ComposerTextView(
                text: Binding(get: { composer.draft }, set: { composer.type($0) }),
                font: NSFont.systemFont(ofSize: Theme.Chat.bodySize.scaledPoints),
                textColor: Theme.Chat.NS.textPrimary,
                maxLines: Theme.Chat.Dock.composerMaxLines,
                minLines: TerminalChatComposerMetrics.isShort(cardHeight) ? 1 : 2,
                maxHeight: TerminalChatComposerMetrics.maxFieldHeight(
                    card: cardHeight, hasAttachments: !composer.attachments.isEmpty
                ),
                lineSpacing: Theme.Chat.lineSpacing,
                focusRequest: composer.focusRequest,
                focusesWhenShown: isActiveCard,
                onSubmit: { send(alternate: false) },
                onEscape: escape,
                onReturn: handleReturn,
                onShiftArrow: { store.stepEffort(by: $0, in: meta.id) },
                onImages: addImages,
                onMenuKey: handleKey,
                onFiles: { store.addAttachments(paths: $0.map(\.path), to: meta.id) },
                onCaret: { composer.caretMoved(to: $0) },
                requestedCaret: composer.requestedCaret,
                onCaretApplied: { composer.caretApplied() }
            )
            .fixedSize(horizontal: false, vertical: true)
            if composer.draft.isEmpty {
                Text(placeholder)
                    .font(Theme.Chat.body)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Ajan çalışırken değişmez; yalnız durdurma sürerken ne olacağını söyler.
    private var placeholder: String {
        guard composer.isStopping else { return "Ask anything, @ to mention files, / for commands" }
        return store.followUp(for: meta.id) == .queue
            ? "Queue a message to run after the stop" : "Send a message to run after the stop"
    }

    @ViewBuilder
    private var menus: some View {
        if let menu = composer.mentionMenu {
            TerminalChatMentionMenuView(menu: menu) { store.acceptMention($0, in: meta.id) }
        } else if let menu = store.slashMenu(for: meta.id) {
            TerminalChatSlashMenuView(menu: menu, onPick: accept)
        }
    }

    // MARK: - Ajan yok

    private var notRunning: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "terminal")
                .foregroundStyle(Theme.Chat.textMuted)
                .accessibilityHidden(true)
            Text("No agent is running in this terminal")
                .foregroundStyle(Theme.Chat.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            TerminalChatTextButton(title: "Show terminal") { store.toggle(meta.id) }
        }
        .font(Theme.Chat.Dock.control)
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .composerChrome(joinsAbove: joinsAbove)
    }

    // MARK: - Gönderim

    private var sendState: TerminalChatSendState {
        .resolve(.init(
            hasContent: composer.hasContent, isWorking: isWorking, isSending: composer.isSending,
            isStopping: composer.isStopping, showsAlternate: isCommandHeld, hasQueuedHead: !composer.queue.isEmpty,
            followUp: store.followUp(for: meta.id), alternate: store.followUp(for: meta.id, alternate: true),
            agentName: store.agentName(for: meta.id)
        ))
    }

    private func performSend(_ state: TerminalChatSendState) {
        // Çift tıkın ikincisi: Send bu arada Stop'a dönmüş olabilir.
        guard (NSApp.currentEvent?.clickCount ?? 1) < 2 else { return }
        if state.role.isStop {
            store.stop(meta.id)
        } else {
            send(alternate: isCommandHeld)
        }
    }

    private func handleReturn(_ key: TerminalChatReturnKey) -> Bool {
        if key.isPlain, !key.isRepeat, handleKey(.enter) { return true }
        switch key.action(sendingWith: store.preferences.sendShortcut) {
        case .newline: return false
        case .ignore: break
        case .send: send(alternate: false)
        case .alternate: send(alternate: true)
        case .steerHead: sendHead()
        }
        return true
    }

    /// ⌘↩ boş kutuda sıradaki kartı hemen yollar.
    private func send(alternate: Bool) {
        guard composer.hasContent else {
            if alternate { sendHead() }
            return
        }
        guard !composer.isSending else { return }
        // Yan soru ve sıraya giren mesaj sohbete yazılmaz: okunan yer yerinde kalır.
        let staysPut = store.isSideQuestion(composer.draft, in: meta.id)
            || store.followUp(for: meta.id, alternate: alternate) == .queue
        Task { await store.send(meta.id, alternate: alternate) }
        if !staysPut, store.preferences.scrollsToLatestOnSend { onSend() }
    }

    private func sendHead() {
        guard let head = composer.queue.head else { return }
        Task { await store.sendQueued(head.id, in: meta.id) }
    }

    private func accept(_ command: TerminalChatSlashCommand) {
        let staysPut = store.isSideQuestion(command.typed, in: meta.id) || isWorking
        Task {
            if await store.acceptSlashCommand(command, in: meta.id), !staysPut { onSend() }
        }
    }

    // MARK: - Tuşlar

    private struct MentionTrigger: Equatable {
        let draft: String
        let caret: Int
    }

    /// Açık menü tuşu tüketir; menü yokken ↑ / ↓ önceki mesajlarda gezer.
    private func handleKey(_ key: ComposerMenuKey) -> Bool {
        if composer.mentionMenu != nil { return handleMentionKey(key) }
        if handleMenuKey(key) { return true }
        switch key {
        case .up: return composer.attachments.isEmpty && store.showOlderPrompt(meta.id)
        case .down: return store.showNewerPrompt(meta.id)
        case .tab, .enter, .escape: return false
        }
    }

    private func handleMentionKey(_ key: ComposerMenuKey) -> Bool {
        switch key {
        case .up: store.moveMentionSelection(by: -1, in: meta.id)
        case .down: store.moveMentionSelection(by: 1, in: meta.id)
        case .tab, .enter:
            guard let path = composer.mentionMenu?.selected else { return false }
            store.acceptMention(path, in: meta.id)
        case .escape: store.dismissMentions(meta.id)
        }
        return true
    }

    /// `/` menüsü: ↑↓ gezer, ↩ çalıştırır, ⇥ tamamlar, Esc kapatır.
    private func handleMenuKey(_ key: ComposerMenuKey) -> Bool {
        guard let menu = store.slashMenu(for: meta.id) else { return false }
        switch key {
        case .up:
            store.moveSlashSelection(by: -1, in: meta.id)
        case .down:
            store.moveSlashSelection(by: 1, in: meta.id)
        case .tab:
            if let command = menu.selected { store.completeSlashCommand(command, in: meta.id) }
        case .enter:
            guard let command = menu.selected else { return false }
            accept(command)
        case .escape:
            store.dismissSlashMenu(meta.id)
        }
        return true
    }

    /// Esc sırayla: cevap şeridini kapatır, koşan turu keser. Boştayken tuş
    /// sisteme kalır; karar beklenirken Esc "reddet" demek olurdu — gitmez.
    private func escape() -> Bool {
        if composer.reply != nil {
            store.cancelReply(meta.id)
            return true
        }
        guard isWorking else { return store.composerAvailability(meta.id) == .awaitingDecision }
        store.stop(meta.id)
        return true
    }

    // MARK: - Ekler

    private func addImages(_ items: [PasteboardImages.Item]) {
        for item in items {
            switch item {
            case .file(let url):
                store.addAttachments(paths: [url.path], to: meta.id)
            case .data(let data):
                Task { await store.addPastedImage(data, to: meta.id) }
            }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Attach Files"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        store.addAttachments(paths: panel.urls.map(\.path), to: meta.id)
    }
}
