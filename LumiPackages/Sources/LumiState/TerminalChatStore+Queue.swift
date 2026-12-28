import Foundation
import LumiKit

/// Lumi'nin tuttuğu mesaj kuyruğu (karar 214). Orca bunu ajanı terminalden
/// koparan oturumda yapar; burada ajan terminalde kalır, kuyruğu Lumi tutar.
///
/// Teslim GÖRÜNÜMDEN bağımsızdır: tur bitişi terminal olaylarından
/// (`terminalChanged`) ve hook'lardan (`noteQueueHook`) öğrenilir — chat kapalı
/// ya da kart ekranda değilken de sıra ilerler. Tur başına bir kart gider;
/// kart yazılırken `sending` durumundadır ve ikinci kez alınamaz.
public extension TerminalChatStore {
    /// Tur bitişinden sonra TUI'nin prompt'a dönmesi ve durdurma / hata
    /// haberinin yetişmesi için pay.
    nonisolated static let queueSettle: Duration = .milliseconds(400)
    /// Tur açmayan komutun (`/clear`, `/model x`) sonuçlanması için pay; bu
    /// sürede tur başlarsa sıra onun bitişini bekler.
    nonisolated static let commandSettle: Duration = .milliseconds(2_500)
    /// Gönderilen mesajın turu bu sürede başlamadıysa haberi kaçmıştır; sıra
    /// onu sonsuza dek beklemez.
    internal nonisolated static let turnStartTimeout: Duration = .seconds(6)
    /// Terminal müsait değilken yeniden bakma aralığı.
    nonisolated static let holdPoll: Duration = .seconds(1)
    internal nonisolated static let sendingPoll: Duration = .milliseconds(300)
    /// Başka bir gönderimin bitmesi için en çok bu kadar yoklama (~30 sn).
    internal nonisolated static let sendingAttempts = 100
    nonisolated static let stopTimeout: Duration = .seconds(5)

    /// Enter'ın (ya da `alternate` ile ⌘↩'in) taslağa ne yapacağı.
    enum FollowUp: Sendable, Equatable {
        case send
        case queue
        case steer
    }

    // MARK: - Karar: gönder / sıraya koy / yönlendir

    /// Karar beklenirken yazılan mesaj izin menüsünü cevaplardı: hep sıraya
    /// girer. Slash komutu koşan tura karışmaz.
    func followUp(for id: TerminalID, alternate: Bool = false) -> FollowUp {
        switch composerAvailability(id) {
        case .awaitingDecision:
            return .queue
        case .ready(isWorking: true):
            if TerminalChatSlashCommands.parse(composer(for: id).draft) != nil { return .queue }
            return preferences.queuesFollowUps != alternate ? .queue : .steer
        case .ready, .agentNotRunning:
            return .send
        }
    }

    /// Taslağı kuyruğa taşır.
    func enqueueDraft(_ id: TerminalID) {
        let composer = composer(for: id)
        guard composer.hasContent, composerAvailability(id) != .agentNotRunning else { return }
        let message = TerminalChatQueuedMessage(
            text: composer.takeMessageText(), attachments: composer.attachments
        )
        composer.attachments = []
        composer.queue.insert(message, first: composer.isStopping)
        composer.queue.resumesAfterStop = composer.isStopping
        composer.queue.unpause()
        composer.queue.hasTurn = true
    }

    // MARK: - Kart eylemleri

    /// Kartı şimdi yazar: tur sürüyorsa ona yönlendirme, boştaysa yeni tur.
    func sendQueued(_ messageID: UUID, in id: TerminalID) async {
        guard canSendQueued(messageID, in: id), let card = composer(for: id).queue.message(messageID) else { return }
        await deliver([card], to: id)
    }

    /// Slash komutu yönlendirme olamaz; düzenlenen ya da yazılmakta olan kart gitmez.
    func canSendQueued(_ messageID: UUID, in id: TerminalID) -> Bool {
        let composer = composer(for: id)
        guard let card = composer.queue.message(messageID), card.state != .sending,
              composer.queue.edit?.id != messageID, !composer.isSending, !isRewindOpen(id) else { return false }
        let availability = composerAvailability(id)
        guard availability.acceptsInput else { return false }
        return !availability.isWorking || TerminalChatSlashCommands.parse(card.text) == nil
    }

    /// Bütün kartlar tek mesaj olarak.
    func sendAllQueued(_ id: TerminalID) async {
        guard sendAllBlockedReason(id) == nil else { return }
        await deliver(composer(for: id).queue.messages, to: id)
    }

    func sendAllBlockedReason(_ id: TerminalID) -> String? {
        let queue = composer(for: id).queue
        if composerAvailability(id) == .awaitingDecision {
            return "Answer the pending request before sending the queue."
        }
        if isRewindOpen(id) { return "Finish or cancel going back before sending the queue." }
        if queue.edit != nil { return "Finish editing the queued message before sending the queue." }
        if queue.messages.contains(where: { TerminalChatSlashCommands.parse($0.text) != nil }) {
            return "Queued slash commands must be sent on their own."
        }
        return nil
    }

    func removeQueued(_ messageID: UUID, in id: TerminalID) {
        let composer = composer(for: id)
        guard let card = composer.queue.message(messageID), card.state != .sending else { return }
        composer.queue.remove([messageID])
        advanceQueue(id)
    }

    /// Yazılmakta olan kart dışında hepsi silinir.
    func clearQueue(_ id: TerminalID) {
        let composer = composer(for: id)
        composer.queue.remove(Set(composer.queue.messages.filter { $0.state != .sending }.map(\.id)))
    }

    /// `index`: kartın bırakıldığı aralık (0 = en üst).
    func moveQueued(_ messageID: UUID, to index: Int, in id: TerminalID) {
        composer(for: id).queue.move(messageID, to: index)
    }

    /// ↑ / ↓ ile bir sıra.
    func moveQueued(_ messageID: UUID, by delta: Int, in id: TerminalID) {
        let queue = composer(for: id).queue
        guard let from = queue.messages.firstIndex(where: { $0.id == messageID }),
              queue.messages.indices.contains(from + delta) else { return }
        moveQueued(messageID, to: delta > 0 ? from + delta + 1 : from + delta, in: id)
    }

    // MARK: - Düzenleme

    func beginEditingQueued(_ messageID: UUID, in id: TerminalID) {
        let composer = composer(for: id)
        guard let card = composer.queue.message(messageID), card.state != .sending else { return }
        composer.queue.isFolded = false
        composer.queue.edit = TerminalChatQueue.Edit(id: messageID, text: card.text, attachments: card.attachments)
    }

    /// Kaydeder; boş mesaj kaydedilmez. Tur düzenleme sırasında bittiyse sıra
    /// kaldığı yerden yürür.
    func saveQueuedEdit(_ id: TerminalID) {
        let composer = composer(for: id)
        guard let edit = composer.queue.edit, edit.isSavable,
              let index = composer.queue.messages.firstIndex(where: { $0.id == edit.id }) else { return }
        composer.queue.messages[index].text = edit.text.trimmingCharacters(in: .whitespacesAndNewlines)
        composer.queue.messages[index].attachments = edit.attachments
        finishEditing(id)
    }

    func cancelQueuedEdit(_ id: TerminalID) {
        finishEditing(id)
    }

    private func finishEditing(_ id: TerminalID) {
        composer(for: id).queue.edit = nil
        focusComposer(id)
        advanceQueue(id)
    }

    // MARK: - Bekletme

    /// Limit sıfırlandı: kuyruk varsa sürer, yoksa ajana devam etmesi söylenir.
    func continueAfterLimit(_ id: TerminalID) async {
        let composer = composer(for: id)
        guard composerAvailability(id) == .ready(isWorking: false), !isRewindOpen(id) else { return }
        if let limit = sessions[id]?.usageLimit { composer.dismissLimit(limit) }
        guard composer.queue.isEmpty else { return resumeQueue(id) }
        if await deliverMessage(text: "Continue", attachments: [], to: id) { noteTurnRequested(by: "Continue", in: id) }
    }

    func resumeQueue(_ id: TerminalID) {
        let composer = composer(for: id)
        composer.queue.unpause()
        composer.queue.isDue = !composerAvailability(id).isWorking
        advanceQueue(id)
    }

    /// Kuyruk durur; zamanlanmış teslim düşer (başlamış yazım kesilmez).
    internal func pauseQueue(_ id: TerminalID, _ reason: TerminalChatQueue.Pause) {
        guard let composer = composers[id], !composer.queue.isEmpty else { return }
        composer.queueTask?.cancel()
        composer.queueTask = nil
        composer.queue.pause = reason
        composer.queue.hold = nil
        composer.queue.isDue = false
    }

    /// Stop düğmesi / Esc basıldı: kuyruk durur, düğme "Stopping…" olur.
    internal func noteStopRequested(_ id: TerminalID) {
        let composer = composer(for: id)
        pauseQueue(id, .stopped)
        composer.queue.insertedWhileStopping = 0
        composer.isStopping = true
        composer.stopTask?.cancel()
        composer.stopTask = Task { [weak self, weak composer] in
            guard let self else { return }
            try? await scheduler.sleep(Self.stopTimeout)
            guard !Task.isCancelled else { return }
            composer?.isStopping = false
        }
    }

    // MARK: - Olaylar

    /// Terminal olayı listeye işlendi (`TerminalListStore.onEvent`).
    func terminalChanged(_ event: TerminalEvent) {
        switch event {
        case .statusChanged(let id, let status):
            statusChanged(status, of: id)
        case .awaitingDecisionChanged(let id, true):
            decisionRequested(id)
        case .awaitingDecisionChanged(let id, false):
            decisionClosed(id)
        case .providerChanged(let id, .some), .claudeSessionIDChanged(let id, _):
            advanceQueue(id)
        case .interruptInferred(let id):
            forgetDecisionsAfterTurn(id)
            turnWasStopped(id)
        case .providerChanged(let id, nil):
            // `/clear` de ajanı bir an düşürür; kuyruktaki komutun kendi etkisidir.
            if composers[id]?.queue.isCommandRunning != true { pauseQueue(id, .stopped) }
        case .claudeAccountChanged(let id, _):
            pauseQueue(id, .stopped)
        case .exited(let id, _):
            terminalExited(id)
        default:
            break
        }
    }

    /// Hook'un tur hakkında bildiği, durumdan okunamayan: kesilme ve hata.
    func noteQueueHook(_ event: AgentHookEvent) {
        // Codex'in geçici thread'i (`/side`) bu sohbetin turu değildir.
        guard event.isLead, !(event.provider == .codex && event.isTranscriptPathNull) else { return }
        switch event.kind {
        case .stop where event.isInterrupt, .interrupt: turnWasStopped(event.terminalID)
        case .stopFailure: pauseQueue(event.terminalID, isUsageLimited(event.terminalID) ? .usageLimit : .failed)
        default: break
        }
    }

    private func statusChanged(_ status: TerminalStatus, of id: TerminalID) {
        guard let composer = composers[id] else { return }
        guard status != .working else {
            // Yeni tur başladı (arka plan görevi dahil): sıra onun bitişini bekler.
            composer.queueTask?.cancel()
            composer.queueTask = nil
            composer.queue.hasTurn = true
            composer.queue.isDue = false
            composer.queue.hold = nil
            composer.queue.isCommandRunning = false
            composer.queue.wasStopped = false
            return
        }
        composer.stopTask?.cancel()
        if composer.isStopping { composer.isStopping = false }
        forgetDecisionsAfterTurn(id)
        guard composer.queue.hasTurn else { return }
        composer.queue.hasTurn = false
        composer.queue.finishedTurns += 1
        guard !composer.queue.isEmpty, composer.queue.pause == nil else { return }
        settleTurn(status, of: id)
    }

    /// Tur bitti: sıra ilerler ya da nedeniyle birlikte durur.
    internal func settleTurn(_ status: TerminalStatus?, of id: TerminalID) {
        if status == .error {
            pauseQueue(id, .failed)
        } else if isUsageLimited(id) {
            pauseQueue(id, .usageLimit)
        } else {
            composers[id]?.queue.isDue = true
            advanceQueue(id)
        }
    }

    /// Boştaki ajanın sorusu kapandı: bitecek bir tur yoktur, sıra buradan
    /// yürür. Karar turu sürdürdüyse `working` haberi oturma payında yetişir.
    internal func decisionClosed(_ id: TerminalID) {
        guard let composer = composers[id] else { return }
        if !composer.queue.isEmpty, composer.queue.pause == nil, terminals.meta(for: id)?.status != .working {
            composer.queue.isDue = true
        }
        advanceQueue(id)
    }

    private func turnWasStopped(_ id: TerminalID) {
        guard composers[id]?.queue.resumesAfterStop != true else { return }
        composers[id]?.queue.wasStopped = true
        pauseQueue(id, .stopped)
    }

    private func isUsageLimited(_ id: TerminalID) -> Bool {
        guard let limit = sessions[id]?.usageLimit else { return false }
        return limit.resetsAt.map { $0 > Date() } ?? true
    }
}

public extension TerminalChatComposer {
    func toggleQueueFold() {
        queue.isFolded.toggle()
    }

    /// Düzenlenen kartın metni ve ekleri.
    func editQueued(text: String) {
        guard queue.edit != nil, queue.edit?.text != text else { return }
        queue.edit?.text = text
    }

    func dismissLimit(_ limit: TerminalChatUsageLimit) {
        dismissedLimit = limit
    }

    func removeQueuedEditAttachment(_ id: UUID) {
        queue.edit?.attachments.removeAll { $0.id == id }
    }
}

public extension TerminalChatQueue.Edit {
    var isSavable: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }
}
