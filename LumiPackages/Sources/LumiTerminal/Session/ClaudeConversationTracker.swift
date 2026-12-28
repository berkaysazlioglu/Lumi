import LumiKit

/// Terminalin izlediği Claude konuşmasının değişip değişmediğine karar verir
/// (karar 94, 140, 217). Hook ortamı alt süreçlere miras kaldığı için Bash
/// aracındaki iç içe bir `claude -p` de "lider" olay üretir: tanınmayan her
/// kimlik konuşma değişimi sayılmaz.
struct ClaudeConversationTracker {
    enum Verdict: Equatable {
        case ignore
        /// Konuşma bu kimliğe taşındı.
        case adopt
        /// Kimlik yabancı: terminalin konuşmasından dallandığı transkriptten
        /// doğrulanırsa geçilir (`ClaudeBranchLineage`).
        case verifyBranch(transcriptPath: String)
    }

    /// `/branch` ve claude içi `/resume`, eski oturumu bu nedenle kapatır.
    private static let switchReason = "resume"

    /// Claude'un başka konuşmaya geçmek için az önce kapattığı oturum.
    private var departing: String?
    /// Terminalin bilerek ayrıldığı konuşmalar: geç kalan olayları kimliği
    /// geri götüremez.
    private var left: Set<String> = []

    mutating func noteSessionEnd(_ event: AgentHookEvent, current: String?) {
        guard event.reason == Self.switchReason, let current, event.sessionID == current else { return }
        departing = current
    }

    /// `current`'tan farklı bir kimlik taşıyan lider olayın hükmü.
    func verdict(for event: AgentHookEvent, current: String) -> Verdict {
        guard let sessionID = event.sessionID else { return .ignore }
        if event.switchesClaudeConversation { return .adopt }
        // İç içe `claude -p --resume … --fork-session` de `fork` bildirir, ama
        // terminalin oturumunu kapatmaz.
        if event.isClaudeForkStart, departing == current { return .adopt }
        guard !left.contains(sessionID), event.kind != .sessionEnd, let path = event.transcriptPath else { return .ignore }
        return .verifyBranch(transcriptPath: path)
    }

    /// Terminalin kendi oturumundan olay geldi: yarım kalan geçiş yoktur.
    mutating func noteCurrentSession() {
        departing = nil
    }

    mutating func noteSwitch(from old: String?, to new: String) {
        departing = nil
        left.remove(new)
        if let old { left.insert(old) }
    }
}
