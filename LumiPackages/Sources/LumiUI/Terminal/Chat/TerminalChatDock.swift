import LumiKit
import LumiState
import SwiftUI

/// Sohbetin altındaki her şey (karar 214), Orca'nın sırasıyla: arka plan hapı,
/// bildirim, karar kartı (ya da katlanmış şeridi), tepsi (görevler + kuyruk),
/// kullanım limiti, composer; hepsi okuma sütununda.
///
/// Hapın paneli ve görev listesinin açıklığı composer'da durur
/// (`isBackgroundPanelOpen`, `isTaskListOpen`). Hap paneli geçici katmandır:
/// mesaj kutusundaki Esc önce onu kapatır, koşan turu kesmez
/// (`TerminalChatStore.escape`). Görev listesi kalıcıdır, Esc ona dokunmaz.
struct TerminalChatDock: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    /// Gönderimden sonra (liste dibe insin diye).
    let onSend: () -> Void
    /// Görevin satırına git.
    let onReveal: (TerminalChatBackgroundTask) -> Void

    @Environment(\.chatCardHeight) private var cardHeight

    /// Alçak kartta (grid) kenar payı daralır.
    private var gutter: CGFloat {
        TerminalChatComposerMetrics.isShort(cardHeight) ? Theme.Spacing.md : Theme.Spacing.xl
    }

    private var session: TerminalChatStore.Session {
        store.session(for: meta.id) ?? TerminalChatStore.Session()
    }

    /// Composer'ın yerinde ne duruyor.
    private enum Slot {
        case composer
        case prompt
        case rewind(TerminalChatComposer.Rewind)
    }

    var body: some View {
        let composer = store.composer(for: meta.id)
        let session = session
        let availability = store.composerAvailability(meta.id)
        let slot = slot(composer, availability)
        VStack(spacing: Theme.Spacing.md) {
            if !session.backgroundTasks.isEmpty {
                TerminalChatBackgroundPill(
                    tasks: session.backgroundTasks,
                    isOpen: Binding(get: { composer.isBackgroundPanelOpen }, set: { composer.isBackgroundPanelOpen = $0 }),
                    call: { call(of: $0, in: session) },
                    onOpenAgent: { open($0, in: session) },
                    onShowInChat: { showInChat($0, in: session) }
                )
                .zIndex(2)
            }
            if let notice = composer.notice {
                TerminalChatNotice(text: notice) { composer.dismissNotice() }
            }
            if availability == .awaitingDecision {
                prompt(composer, slot: slot)
            }
            // Composer'ın `/` ve `@` menüsü yukarı açılır: hapın altında kalmasın.
            stack(composer, session: session, slot: slot)
                .zIndex(3)
        }
        .frame(maxWidth: Theme.Chat.columnWidth)
        .padding(.horizontal, gutter)
        .padding(.top, Theme.Spacing.md)
        .padding(.bottom, gutter)
        .frame(maxWidth: .infinity)
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
    }

    private func slot(_ composer: TerminalChatComposer, _ availability: TerminalChatComposerAvailability) -> Slot {
        switch availability {
        case .awaitingDecision: composer.prompt.isCollapsed ? .composer : .prompt
        case .ready: composer.rewind.map(Slot.rewind) ?? .composer
        case .agentNotRunning: .composer
        }
    }

    @ViewBuilder
    private func prompt(_ composer: TerminalChatComposer, slot: Slot) -> some View {
        if case .prompt = slot {
            TerminalChatDecisionCard(meta: meta, store: store, composer: composer)
        } else {
            TerminalChatPromptStrip(title: TerminalChatDecisionCard.title(composer, agentName: store.agentName(for: meta.id))) {
                composer.prompt.isCollapsed = false
            }
        }
    }

    /// Birbirine yapışık kutular: tepsi composer'ın arkasına girer, limit kartı
    /// onun üst kenarıdır.
    private func stack(_ composer: TerminalChatComposer, session: TerminalChatStore.Session, slot: Slot) -> some View {
        let hasComposer = if case .prompt = slot { false } else { true }
        let limit = session.usageLimit.flatMap { $0 == composer.dismissedLimit ? nil : $0 }
        return VStack(spacing: hasComposer ? -Theme.Chat.Dock.trayTuck : 0) {
            if TerminalChatTray.isVisible(composer: composer, session: session, isWorking: meta.status == .working) {
                TerminalChatTray(
                    meta: meta, store: store, composer: composer, session: session, isJoined: hasComposer,
                    hasPrompt: !hasComposer
                )
            }
            if hasComposer {
                // Yapışık iki kutu tek çizgi paylaşır.
                VStack(spacing: limit == nil ? 0 : -Theme.Stroke.hairline) {
                    if let limit { limitCard(limit, composer: composer) }
                    switch slot {
                    case .rewind(let rewind):
                        TerminalChatRewindCard(meta: meta, store: store, rewind: rewind)
                    case .composer, .prompt:
                        TerminalChatComposerView(
                            meta: meta, store: store, composer: composer, joinsAbove: limit != nil,
                            onSend: onSend, onRevealEntry: revealEntry
                        )
                    }
                }
                .zIndex(1)
            }
        }
    }

    private func limitCard(_ limit: TerminalChatUsageLimit, composer: TerminalChatComposer) -> some View {
        let isIdle = store.composerAvailability(meta.id) == .ready(isWorking: false)
        return TerminalChatUsageLimitCard(
            limit: limit, agentName: store.agentName(for: meta.id),
            onContinue: isIdle ? { Task { await store.continueAfterLimit(meta.id) } } : nil,
            onDismiss: { composer.dismissLimit(limit) }
        )
    }

    // MARK: - Gezinme

    private func revealEntry(_ entryID: String) {
        onReveal(TerminalChatBackgroundTask(id: entryID, kind: .agent, title: "", entryID: entryID))
    }

    /// Komutun transkriptteki çağrısı: tam komut ve (varsa) çıktı.
    private func call(of task: TerminalChatBackgroundTask, in session: TerminalChatStore.Session) -> TerminalChatToolCall? {
        session.rawEntries.first { $0.id == task.entryID }?.tools.first { $0.id == task.id }
    }

    /// Komutun sohbetteki yerine gider: araç satırı ve komutun ayrıntısı açık
    /// gelir, liste satıra kayıp onu vurgular (`TerminalChatMessageList`).
    private func showInChat(_ task: TerminalChatBackgroundTask, in session: TerminalChatStore.Session) {
        if let entry = session.rawEntries.first(where: { $0.id == task.entryID }) {
            let disclosures = store.disclosures(for: meta.id)
            disclosures.set(TerminalChatRowKey.make(entry), isOpen: true)
            disclosures.set(TerminalChatRowKey.make(entry, "call:" + task.id), isOpen: true)
        }
        onReveal(task)
    }

    /// Alt ajan kendi sohbetinde açılır; kimliği henüz bilinmiyorsa satırına gidilir.
    private func open(_ task: TerminalChatBackgroundTask, in session: TerminalChatStore.Session) {
        guard task.kind == .agent,
              let agentID = session.rawEntries.first(where: { $0.id == task.entryID })?.agent?.agentID else {
            return onReveal(task)
        }
        store.openSubagent(agentID, in: meta.id)
    }
}
