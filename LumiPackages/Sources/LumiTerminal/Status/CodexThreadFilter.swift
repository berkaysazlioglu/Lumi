import LumiKit

/// Codex'in geçici thread'lerini ayıklayan saf süzgeç (karar 189; Orca
/// `codexHookEventForEphemeralThread` portu).
///
/// `/side` sohbeti ve Codex'in gizli geçici thread'leri (başlık / "catch-up"
/// özeti) aynı süreçte ve aynı panelde koşar, hook'ları da aynı terminale
/// gelir; `transcript_path`'leri açıkça `null`'dır. Bunlar ana turn'ün durumunu
/// ve resume kimliğini (karar 80) DEĞİŞTİREMEZ.
struct CodexThreadFilter {
    enum Verdict: Equatable {
        case apply
        case drop
        /// Bekletilen `startup`, gerçek bir yeni konuşmanın ilk prompt'uydu:
        /// panel yeni thread'e geçer ve turn başlar.
        case startNewThread
    }

    /// Bir paneldeki `/side` dizisi için yeterli; en eskisi çoktan bitmiştir.
    static let maxForks = 16
    /// Codex'in gizli thread'leri yeni konuşma gibi başlar; onları yalnız prompt ayırır.
    static let hiddenThreadPromptPrefixes = [
        "Generate a concise, single-line task title",
        "Write a brief catch-up for a user returning to this task.",
    ]

    private var forks: [String] = []
    private var heldStart: String?
    /// Panelin ana thread'i ve rollout'u var mı (Orca satırının `providerSession`'ı).
    private var mainThread: (id: String, hasTranscript: Bool)?

    mutating func route(_ event: AgentHookEvent) -> Verdict {
        guard event.provider == .codex, event.isLead, event.isTranscriptPathNull,
              let sessionID = event.sessionID else { return .apply }
        if forks.contains(sessionID) { return .drop }
        let source = event.kind == .sessionStart ? event.source : nil
        if source == "fork" { return recordFork(sessionID) }
        if source == "startup", holdsOtherThread(sessionID) {
            heldStart = sessionID
            return .drop
        }
        if heldStart == sessionID {
            guard event.kind == .userPromptSubmit else { return .drop }
            heldStart = nil
            let prompt = event.promptHead ?? ""
            let isHidden = Self.hiddenThreadPromptPrefixes.contains { prompt.hasPrefix($0) }
            return isHidden ? recordFork(sessionID) : .startNewThread
        }
        if source == "startup" || source == "clear" { return .apply }
        return holdsOtherThread(sessionID) ? .drop : .apply
    }

    /// Kabul edilen lider Codex olayı panelin thread kimliğini günceller.
    mutating func noteAccepted(_ event: AgentHookEvent) {
        guard event.provider == .codex, event.isLead, let sessionID = event.sessionID else { return }
        let hasTranscript = event.transcriptPath != nil
        if let current = mainThread, current.id == sessionID {
            mainThread = (sessionID, current.hasTranscript || hasTranscript)
        } else {
            mainThread = (sessionID, hasTranscript)
        }
    }

    mutating func reset() {
        forks.removeAll()
        heldStart = nil
        mainThread = nil
    }

    private mutating func recordFork(_ sessionID: String) -> Verdict {
        forks = Array((forks + [sessionID]).suffix(Self.maxForks))
        return .drop
    }

    /// Panelin kayıtlı Codex satırı rollout'u olan BAŞKA bir thread mi.
    private func holdsOtherThread(_ sessionID: String) -> Bool {
        guard let mainThread else { return false }
        return mainThread.hasTranscript && mainThread.id != sessionID
    }
}
