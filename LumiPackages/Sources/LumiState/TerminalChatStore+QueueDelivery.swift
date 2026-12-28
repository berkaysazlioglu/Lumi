import Foundation
import LumiKit

/// Kuyruk kartlarının terminale yazılması (karar 214): sırası gelen kart ancak
/// ajan boştayken, terminalde açık ekran ve kullanıcının yarım metni yokken gider.
extension TerminalChatStore {
    /// Sırası gelen kart; engel varsa `nil`.
    private func dueCard(_ id: TerminalID) -> TerminalChatQueuedMessage? {
        guard let composer = composers[id], composer.queue.isDue, composer.queue.pause == nil,
              let head = composer.queue.head, head.state == .waiting, composer.queue.edit?.id != head.id,
              composerAvailability(id) == .ready(isWorking: false), !isRewindOpen(id) else { return nil }
        return head
    }

    /// Engel kalkmış olabilir: sıradaki kart oturma payından sonra gider.
    func advanceQueue(_ id: TerminalID) {
        guard dueCard(id) != nil, composers[id]?.queueTask == nil else { return }
        schedule(id, after: Self.queueSettle) { store in
            for _ in 0..<Self.sendingAttempts where store.composers[id]?.isSending == true {
                try? await store.scheduler.sleep(Self.sendingPoll)
            }
            guard store.composers[id]?.isSending == false, let card = store.dueCard(id) else { return }
            await store.deliver([card], to: id)
        }
    }

    /// İş başladığında görev bırakılır: sonraki bir iptal yarım yazımın
    /// beklemelerini kısaltıp `\r`'yi yutturmasın.
    private func schedule(
        _ id: TerminalID, after delay: Duration, _ work: @escaping @MainActor (TerminalChatStore) async -> Void
    ) {
        let composer = composer(for: id)
        composer.queueTask?.cancel()
        composer.queueTask = Task { [weak self, weak composer] in
            guard let scheduler = self?.scheduler else { return }
            try? await scheduler.sleep(delay)
            guard !Task.isCancelled, let self else { return }
            composer?.queueTask = nil
            await work(self)
        }
    }

    /// Kartları tek mesaj olarak yazar. Yazılan kart listeden düşer; yazılamayan
    /// kalır ve kuyruğu durdurur — kendiliğinden yeniden denenmez.
    func deliver(_ cards: [TerminalChatQueuedMessage], to id: TerminalID) async {
        let composer = composer(for: id)
        let availability = composerAvailability(id)
        let ids = Set(cards.map(\.id))
        guard !cards.isEmpty, !composer.isSending, availability.acceptsInput,
              cards.allSatisfy({ composer.queue.message($0.id)?.state != .sending }) else { return }
        guard !isHeld(id) else { return }
        let wasDue = composer.queue.isDue
        composer.queue.setState(.sending, of: ids)
        composer.queue.isDue = false
        let text = cards.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        composer.notice = nil
        if await deliverMessage(text: text, attachments: cards.flatMap(\.attachments), to: id, isUnattended: !isOpen(id)) {
            composer.queue.remove(ids)
            // Tur yazım sırasında bittiyse yönlendirme de yeni bir tur açmıştır.
            if !availability.isWorking || !composerAvailability(id).isWorking { noteTurnRequested(by: text, in: id) }
        } else if let reason = composer.notice {
            composer.notice = nil
            composer.queue.setState(.failed(reason), of: ids)
            pauseQueue(id, .failed)
        } else {
            // Yazmadan vazgeçildi (karar belirdi): kart sırasını korur.
            composer.queue.setState(.waiting, of: ids)
            composer.queue.isDue = wasDue
        }
    }

    /// Terminal şu an kullanıcının elinde: kart bekler, müsait olunca gider.
    /// Chat açıkken terminaldeki metin taslağa alınır; kapalıyken kullanıcı onu
    /// görerek yazıyordur, dokunulmaz.
    private func isHeld(_ id: TerminalID) -> Bool {
        let composer = composer(for: id)
        let hold: TerminalChatQueue.Hold? = if showsDialog(id) {
            .terminalScreen
        } else if !isOpen(id), holdsForeignDraft(id) {
            .terminalDraft
        } else {
            nil
        }
        if composer.queue.hold != hold { composer.queue.hold = hold }
        guard hold != nil else { return false }
        if isOpen(id) { watchScreen(id) }
        composer.queue.isDue = true
        schedule(id, after: Self.holdPoll) { $0.advanceQueue(id) }
        return true
    }

    /// Mesaj boştaki ajana gitti: yeni tur açılır, sıradaki kart onun bitişini
    /// bekler. Yerel komut tur açmaz — payı dolunca sıra ilerler; terminalde
    /// ekran açan komuttan sonra yazılanlar o ekrana düşeceği için sıra durur.
    /// Mesajın turu yazım dönmeden bittiyse o haber bir daha gelmez: sıra
    /// beklemeden yürür.
    func noteTurnRequested(by text: String, in id: TerminalID) {
        let composer = composer(for: id)
        composer.queueTask?.cancel()
        composer.queueTask = nil
        composer.queue.unpause()
        composer.queue.isDue = false
        composer.queue.resumesAfterStop = false
        guard !composer.queue.isEmpty else { return }
        guard !opensTerminalScreen(text, in: id) else {
            pauseQueue(id, .terminalScreen)
            return
        }
        guard !composerAvailability(id).isWorking else { return }
        guard composer.queue.finishedTurns == composer.queue.finishedTurnsAtSubmit else {
            if composer.queue.wasStopped { pauseQueue(id, .stopped) } else { settleTurn(terminals.meta(for: id)?.status, of: id) }
            return
        }
        let isCommand = TerminalChatSlashCommands.parse(text) != nil
        composer.queue.isCommandRunning = isCommand
        schedule(id, after: isCommand ? Self.commandSettle : Self.turnStartTimeout) { store in
            guard let composer = store.composers[id] else { return }
            composer.queue.isCommandRunning = false
            composer.queue.isDue = !store.composerAvailability(id).isWorking
            store.advanceQueue(id)
        }
    }
}
