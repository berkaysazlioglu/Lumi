import Foundation
import LumiKit

/// Hub'daki ajana karttan ve Stop'tan yazılanlar (karar 215). Uzak ekran geriden
/// gelir: hub'ın reddettiği bir rakamın ardından ayna hub'ın YENİ menüsüne yetişir ve
/// sıradaki tuşlar ona uyar — Enter hiç cevaplanmamış menünün varsayılanını (`Yes`)
/// seçerdi. Bu yüzden her adımın hükmü sorulur; yazıldığı bilinmeyen adımın arkasından
/// hiçbir şey yazılmaz. Yerel terminalde bu kuralların hiçbiri işlemez.
extension TerminalChatStore {
    /// Soruya yazılmaya başlanan cevap.
    struct HubAnswer {
        let decisionID: String
        /// İlk tuştan önceki ekran.
        let start: [String]
        /// Hub en az bir tuşu yazdı (ya da yazıp yazmadığı bilinmiyor).
        var hasTyped = false
    }

    nonisolated static let partlyAnsweredNotice =
        "Part of this answer is already typed in the terminal on the hub — finish answering there."

    // MARK: - Kart cevabı

    /// Cevabın az önce yazılan adımından sonra: sürdürülebilir mi? Yerelde hep evet.
    /// `false`: nedeni `notice`'ta, kart yeniden cevaplanabilir. `isLast`: arkasından
    /// yazılacak bir şey yok — hükmü gelmediyse sonucu ekran söyler.
    func isAnswerStepWritten(_ id: TerminalID, of question: TerminalChatDecision? = nil, isLast: Bool = false) async -> Bool {
        guard let verdict = await settleHubWrites(id, toRetry: "answer") else { return true }
        let composer = composer(for: id)
        if verdict == .written || verdict == .unanswered, composer.hubAnswer?.decisionID == question?.id {
            composer.hubAnswer?.hasTyped = true
        }
        switch verdict {
        case .written: return true
        case .unanswered where isLast: return true
        case .unanswered: composer.notice = RemoteWriteVerdict.unconfirmedAnswerNotice
        // Yazım yola hiç çıkmadı: ayna hazır değil.
        case .idle: composer.notice = RemoteWriteVerdict.unseenNotice(agent: agentName(for: id))
        case .refused: break
        }
        composer.isTypingAnswer = false
        composer.isAnswering = false
        refreshDecision(id)
        return false
    }

    /// Soru cevabı baştan yazılabilir mi. Önceki deneme yarıda kaldıysa TUI ilerlemiştir
    /// (kutu işaretli, sonraki soru açık): baştan yazmak seçimi geri alır ya da öteki
    /// soruyu cevaplardı. Ekran o denemenin başladığı hâle dönmedikçe yazılmaz.
    func beginHubAnswer(to question: TerminalChatDecision, in id: TerminalID) -> Bool {
        guard hubWrites != nil else { return true }
        let composer = composer(for: id)
        let shown = screen(id)
        if let last = composer.hubAnswer, last.decisionID == question.id, last.hasTyped, last.start != shown {
            composer.notice = Self.partlyAnsweredNotice
            composer.isAnswering = false
            return false
        }
        composer.hubAnswer = HubAnswer(decisionID: question.id, start: shown)
        return true
    }

    /// Kartın Esc'i. Sıraya girdiği için ekrana basmadan hemen önce yeniden bakılır.
    func dismissOnHub(_ id: TerminalID) async {
        let composer = composer(for: id)
        await discardHubVerdict(id)
        guard promptLine(id) == .blocked || promptLine(id) == .unknown else {
            composer.isAnswering = false
            refreshDecision(id)
            return
        }
        composer.isTypingAnswer = true
        terminals.press(.esc, in: id)
        _ = await isAnswerStepWritten(id, isLast: true)
        composer.isTypingAnswer = false
    }

    // MARK: - Stop

    /// Hub Esc'i basmadıysa tur sürüyordur: "Stopping…" kalkar, bu Stop'un durdurduğu
    /// kuyruk eski hâline (`pause`) döner. Hükmü bilinmeyen Esc'in sonucunu turun
    /// haberi söyler. Tur bu arada bittiyse söylenecek bir şey yoktur.
    func stopOnHub(_ id: TerminalID, pauseBefore pause: TerminalChatQueue.Pause?) async {
        let composer = composer(for: id)
        await discardHubVerdict(id)
        guard pressStop(id), let verdict = await hubWrites?.settleWrites(to: id) else { return }
        let agent = agentName(for: id)
        let notice = verdict == .idle
            ? RemoteWriteVerdict.unseenNotice(agent: agent) : verdict.refusalNotice(agent: agent, toRetry: "press Stop")
        guard let notice, composerAvailability(id).isWorking || isAwaitingAnswer(id) else { return }
        composer.stopTask?.cancel()
        composer.isStopping = false
        composer.notice = notice
        // Tur hub'dan durdurulduysa kuyruk onun için bekler.
        guard !composer.queue.wasStopped else { return }
        composer.queue.resumesAfterStop = false
        if composer.queue.pause == .stopped { composer.queue.pause = pause }
    }
}
