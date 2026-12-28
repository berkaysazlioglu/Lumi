import Foundation

/// Tur sınırları (karar 214). Codex turu kendisi duyurur (`started` / `ended`);
/// Claude'da turu kullanıcının mesajı açar, `turn_duration` / kesme notu / hata
/// kapatır. Hiç kapanmamış tur bir sonraki mesajla kapanır.
extension TerminalChatTimelineBuilder {
    struct TurnState: Sendable {
        var turn: TerminalChatTurn
        /// Turun ilk satırı.
        var start: Int
        /// Ajan turu kendisi duyurdu: sonu da gelir, bitişinden sonra düşen
        /// satır yeni tur açmaz.
        var isExplicit: Bool
        var hasPrompt: Bool
        var hasWork = false
        var lastActivityAt: Date?
    }

    /// Duyuruldu, henüz satırı yok (kimliği ilk satırından gelir).
    struct PendingTurn: Sendable {
        let startedAt: Date?
    }

    struct UsageLimitMark: Sendable {
        let limit: TerminalChatUsageLimit
        /// Limitin görüldüğü andaki tur sayısı.
        let turnCount: Int
        var row: Int
    }

    var isTurnOpen: Bool { turns.last?.turn.outcome == .running }

    // MARK: - Açılış

    mutating func beginTurn(at date: Date?) {
        if isTurnOpen {
            let last = turns.count - 1
            // Mesaj duyurudan önce yazıldı: aynı turdur.
            if !turns[last].hasWork, !turns[last].isExplicit {
                turns[last].isExplicit = true
                return
            }
            supersedeTurn()
        }
        pendingTurn = PendingTurn(startedAt: date)
    }

    mutating func openPromptTurn(id: String, at date: Date?) {
        supersedeTurn()
        openTurn(id: id, start: rows.count, startedAt: pendingTurn?.startedAt ?? date, hasPrompt: true)
    }

    private mutating func openTurn(id: String, start: Int, startedAt: Date?, hasPrompt: Bool) {
        turns.append(TurnState(
            turn: TerminalChatTurn(id: id, startedAt: startedAt), start: start,
            isExplicit: pendingTurn != nil, hasPrompt: hasPrompt
        ))
        pendingTurn = nil
        openerRow = nil
        triggeredAt = nil
    }

    /// Tur yokken gelen görev haberi ajanı uyandırabilir.
    mutating func noteTrigger(at date: Date?) {
        guard !isTurnOpen else { return }
        triggeredAt = date
        openerRow = nil
    }

    /// Ajanın yazdığı satırın turu; açık tur yoksa açılır. Başlatan, son slash
    /// komutu olabilir (`/review`) — yoksa tur mesajsızdır ve kimliği `rowID`'dir.
    mutating func turnForWork(rowID: String, at date: Date?) -> String? {
        if !isTurnOpen {
            if let late = lateTurnID { return late }
            if let opener = openerRow {
                let id = rows[opener].id
                openTurn(id: id, start: opener, startedAt: pendingTurn?.startedAt ?? rows[opener].timestamp, hasPrompt: true)
                for row in opener..<rows.count { rows[row].turnID = id }
            } else {
                openTurn(
                    id: rowID, start: rows.count,
                    startedAt: pendingTurn?.startedAt ?? triggeredAt ?? date, hasPrompt: false
                )
            }
        }
        turns[turns.count - 1].hasWork = true
        // Ajan yeniden çalışıyor: limit geride kaldı.
        if let limit = usageLimit, turns.count > limit.turnCount { usageLimit = nil }
        return turns.last?.turn.id
    }

    /// Duyurulan tur bittikten sonra düşen satır (sonradan biten komut) o turundur.
    private var lateTurnID: String? {
        guard pendingTurn == nil, openerRow == nil, let last = turns.last, last.isExplicit else { return nil }
        return last.turn.id
    }

    // MARK: - Kapanış

    mutating func endTurn(_ outcome: TerminalChatTurn.Outcome, durationMs: Int?, at date: Date?) {
        guard isTurnOpen else {
            // Hatayla kapanmış turun süresi arkadan gelebilir.
            if pendingTurn == nil, let last = turns.indices.last, turns[last].turn.durationMs == nil,
               rows.last?.turnID == turns[last].turn.id {
                turns[last].turn.durationMs = durationMs
            }
            pendingTurn = nil
            return
        }
        commitLiveThought(at: date)
        closeTurn(outcome, at: date, durationMs: durationMs)
    }

    /// Sonu bildirilmemiş tur yeni bir mesajla (ya da süreç öldüğü için) kapandı.
    mutating func supersedeTurn() {
        guard isTurnOpen else { return }
        commitLiveThought(at: turns.last?.lastActivityAt)
        let state = turns[turns.count - 1]
        let outcome = TerminalChatTurnFold.restingOutcome(of: rows[min(state.start, rows.count)...])
        closeTurn(outcome, at: state.hasWork ? state.lastActivityAt : nil, durationMs: nil)
    }

    private mutating func closeTurn(_ outcome: TerminalChatTurn.Outcome, at date: Date?, durationMs: Int?) {
        let last = turns.count - 1
        openRun = nil
        if outcome != .completed { interruptUnfinishedWork(since: turns[last].start) }
        if outcome == .completed { usageLimit = nil }
        unfinished = []
        turns[last].turn.outcome = outcome
        turns[last].turn.endedAt = date
        turns[last].turn.durationMs = durationMs
        turns[last].turn.revision += 1
    }

    /// Yarıda kalan çağrı hata değildir; arka plandakiler koşmaya devam eder.
    private mutating func interruptUnfinishedWork(since start: Int) {
        for id in unfinished {
            guard let location = calls[id], location.row >= start,
                  var call = rows[location.row].steps[location.step].call, call.shell == nil else { continue }
            call.isInterrupted = true
            rows[location.row].steps[location.step] = .call(call)
        }
        for row in activityRows.reversed() {
            guard row >= start else { break }
            if rows[row].agent?.status == .running { rows[row].agent?.status = .stopped }
        }
    }

    /// Satırı değişen tur yeniden hesaplanır.
    mutating func touchTurn(ofRow row: Int) {
        guard let id = rows[row].turnID, let turn = turns.lastIndex(where: { $0.turn.id == id }) else { return }
        turns[turn].turn.revision += 1
    }

    /// Codex `thread_rolled_back`: son `count` kullanıcı turu.
    mutating func rollBack(turns count: Int) {
        let prompted = turns.filter(\.hasPrompt)
        guard count > 0, !prompted.isEmpty else { return }
        truncate(to: prompted[max(0, prompted.count - count)].start)
    }

    // MARK: - Hata

    mutating func append(_ alert: TerminalChatAlert, record: TerminalTranscriptRecord) {
        commitLiveThought(at: record.timestamp)
        openRun = nil
        guard !repeatsLastAlert(alert) else { return }
        let turnID = isTurnOpen || joinsLateTurn ? turns.last?.turn.id : nil
        let row = appendRow(TerminalChatEntry(
            id: uniqueID("alert:" + record.id), author: .assistant, text: alert.text, timestamp: record.timestamp,
            kind: .alert, alert: alert, turnID: turnID
        ))
        if isTurnOpen { turns[turns.count - 1].hasWork = true }
        if let limit = alert.usageLimit {
            usageLimit = UsageLimitMark(limit: limit, turnCount: turns.count, row: row)
        }
    }

    /// Tur bittikten sonra düşen kutu o turundur — yalnız ajan turu kendisi
    /// duyurduysa (Codex) ve son satır o turunsa. Claude'da `lateTurnID` hep
    /// `nil`'dir: son satır da tursuzken (`/usage` notu, sıkıştırma, önceki
    /// tursuz kutu) iki `nil` eşit çıkıp kutu son kapanmış tura yazılıyor, o
    /// turun cevabı da kutunun altına katlanıyordu.
    private var joinsLateTurn: Bool {
        guard let late = lateTurnID else { return false }
        return rows.last?.turnID == late
    }

    /// Araya satır girmeden yinelenen kutu tek kutudur. "Aynı kutu" cümlesi VE
    /// ayrıntısı aynı olandır: uzun hata cümleye girmediği için iki farklı hata
    /// aynı genel cümleyi kurar, ayıran yalnız `details`'tır. Ret istisnadır —
    /// Claude onu hem bildirimle hem hata kaydıyla, farklı sözlerle yazar.
    /// Limit kutusu sıfırlanma saatini taşır; o yinelense de yazılır.
    private func repeatsLastAlert(_ alert: TerminalChatAlert) -> Bool {
        guard alert.usageLimit == nil, let last = rows.last?.alert, last.usageLimit == nil,
              last.text == alert.text, last.tone == alert.tone else { return false }
        return last.details == alert.details || TerminalChatFailureCopy.isSafetyStop(alert)
    }

    // MARK: - Ölü süreç

    /// `liveSince`'ten önce başlatılıp hâlâ "koşuyor" görünen işler ölüdür.
    mutating func retireOrphans(liveSince: Date) {
        for row in activityRows {
            guard let started = rows[row].timestamp, started < liveSince else { continue }
            if rows[row].agent?.isRunning == true {
                rows[row].agent?.status = .stopped
                continue
            }
            for step in rows[row].steps.indices {
                guard var call = rows[row].steps[step].call, call.shell?.status == .running else { continue }
                call.shell?.status = .stopped
                rows[row].steps[step] = .call(call)
            }
        }
        guard isTurnOpen, let last = turns.last,
              let active = last.lastActivityAt ?? last.turn.startedAt, active < liveSince else { return }
        supersedeTurn()
    }
}
