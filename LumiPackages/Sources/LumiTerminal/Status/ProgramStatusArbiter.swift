import Foundation

/// Hook'lar ile Codex'in kendi OSC 7501 raporu arasındaki hakem (karar 189;
/// Orca `ingestTerminalStatus` + `program-status-recheck.ts` + facet store'un
/// `noteState`'i).
///
/// Son kabul edilen durum satırını (kim yazdı, hangi durum, ne zaman) tutar.
/// Hook olayları HER ZAMAN uygulanır ve satırı devralır (`noteHook`). 7501
/// projeksiyonu `ProgramStatusPrecedence`'a sorulur: boyun eğerse düşer ve
/// sessizlik penceresi biterse aynı projeksiyon — satır o arada değişmediyse —
/// yeniden önerilir (`recheckScheduler`).
///
/// Yalnız `app=codex` raporları durum sürer (Codex dışı ajanlar kapsam dışı;
/// Claude 7501'i yalnız probe yanıtlanınca gönderir, Lumi yanıtlamaz).
/// io queue'ya confine; kendi senkronizasyonu yoktur.
final class ProgramStatusArbiter {
    static let codexApp = "codex"
    /// Pencere bittiğinde yeniden önerinin pencerenin İÇİNE düşmemesi için pay (Orca `+1 ms`).
    static let recheckSlack: TimeInterval = 0.001

    /// Yeniden öneri hook'u geçince üretilen etkiler (zamanlayıcıdan, io queue'da).
    var onRecheckEffects: (([AgentHookEffect]) -> Void)?

    private(set) var row: AgentStatusRow?
    private let clock: any MonotonicClock
    private let recheckScheduler: OneShotScheduling
    private var isProgramWorking = false
    private var programWorkingSince: TimeInterval?

    init(clock: any MonotonicClock, recheckScheduler: OneShotScheduling) {
        self.clock = clock
        self.recheckScheduler = recheckScheduler
    }

    /// Kabul edilen bir hook olayının ardından satırın yeni hâli. `nil` =
    /// hook otoritesi kalktı (`SessionEnd`).
    func noteHook(state: AgentRowState?, agent: String?) {
        recheckScheduler.cancel()
        row = state.map { AgentStatusRow(origin: .hook, state: $0, agent: agent, receivedAt: clock.now) }
    }

    /// Bir 7501 projeksiyonu: uygulanacaksa durum etkileri, boyun eğdiyse `nil`.
    func offer(_ projection: ProgramStatusProjection) -> [AgentHookEffect]? {
        guard isEligible(projection) else { return nil }
        let now = clock.now
        noteProgramState(projection.state, at: now)
        if projection.removesRow {
            recheckScheduler.cancel()
            // Yalnız programın kendi yazdığı satır kalkar; hook satırı yerinde kalır.
            guard row?.origin == .program else { return nil }
            row = nil
            return [.decisionResolved, .sessionIdle]
        }
        let agent = ProgramStatusPrecedence.agent(forApp: projection.app) ?? row?.agent
        let verdict = ProgramStatusPrecedence.yield(
            previous: row, program: projection.state,
            programAgent: agent, programWorkingSince: programWorkingSince
        )
        if case .until(let endsAt) = verdict, now < endsAt, let yieldedTo = row?.receivedAt {
            scheduleRecheck(projection, yieldedTo: yieldedTo, after: endsAt - now)
            return nil
        }
        recheckScheduler.cancel()
        if verdict == .forever { return nil }
        row = AgentStatusRow(origin: .program, state: projection.state, agent: agent, receivedAt: now)
        return Self.effects(for: projection)
    }

    /// PTY çıkışı: satır ve zamanlayıcı düşer.
    func reset() {
        recheckScheduler.cancel()
        row = nil
        isProgramWorking = false
        programWorkingSince = nil
    }

    /// Projeksiyonun Lumi durum makinesine inişi. Orca → Lumi: working →
    /// `working`; waiting/blocked → karar bekliyor + `working` (hook
    /// `PermissionRequest`'i gibi); done → turn bitti (`waiting-*`); error →
    /// `error`; dinlenme sınırı → `idle`.
    static func effects(for projection: ProgramStatusProjection) -> [AgentHookEffect] {
        switch projection.state {
        case .working:
            return [.decisionResolved, .working]
        case .waiting, .blocked:
            return [.decisionRequested, .working]
        case .done where projection.isSessionBoundary:
            return [.decisionResolved, .sessionIdle]
        case .done where projection.outcome == .failure:
            return [.decisionResolved, .turnFailed]
        case .done:
            return [.decisionResolved, .turnEnded]
        }
    }

    // MARK: - Yardımcılar

    private func isEligible(_ projection: ProgramStatusProjection) -> Bool {
        if projection.removesRow { return true }
        guard let app = projection.app else { return row?.origin == .program }
        return app == Self.codexApp
    }

    /// Orca `noteState`: rapor sırasıyla son working geçişinin anı.
    private func noteProgramState(_ state: AgentRowState, at now: TimeInterval) {
        let working = state == .working
        if working, !isProgramWorking { programWorkingSince = now }
        isProgramWorking = working
    }

    private func scheduleRecheck(_ projection: ProgramStatusProjection, yieldedTo: TimeInterval, after delay: TimeInterval) {
        recheckScheduler.schedule(after: delay + Self.recheckSlack) { [weak self] in
            guard let self, let row = self.row, row.origin == .hook, row.receivedAt == yieldedTo,
                  let effects = self.offer(projection) else { return }
            self.onRecheckEffects?(effects)
        }
    }
}
