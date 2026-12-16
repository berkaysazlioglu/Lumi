import Foundation

/// Terminalin o anki durum satırını kim yazdı (Orca `observation.origin`).
enum AgentRowOrigin: Equatable, Sendable {
    case hook
    case program
}

/// Son kabul edilen durum gözlemi — öncelik kuralının "previous" satırı.
struct AgentStatusRow: Equatable, Sendable {
    let origin: AgentRowOrigin
    let state: AgentRowState
    /// Satırın ajanı (`codex`, `claude`); bilinmiyorsa `nil`.
    let agent: String?
    /// Monoton saatle alındığı an (sn).
    let receivedAt: TimeInterval
}

/// OSC 7501 raporunun hook satırına boyun eğmesi.
enum ProgramStatusYield: Equatable, Sendable {
    /// Boyun eğmez: rapor hemen uygulanır.
    case none
    /// Bu ana kadar hook kazanır; sonra rapor yeniden önerilir.
    case until(TimeInterval)
    /// Sessizlik bunu bitiremez: yalnız yeni bir hook ya da yeni rapor.
    case forever
}

/// Hook ↔ OSC 7501 öncelik kuralı (karar 189; Orca `hook-precedence.ts`
/// `programStatusHookYieldEndsAt` portu, Codex'e ilgisiz antigravity /
/// OpenCode / Pi dalları ve alt ajan "hold" kuralları hariç).
///
/// Hook'lar kazanır; 7501 hook'ların susduğu yeri doldurur: hook'lar kapalı ya
/// da kurulamamışsa, satır hiç hook görmediyse ya da hook programın çoktan
/// terk ettiği bir durumda 2 dk sustuysa. Bitmiş turn tasarım gereği sessizdir;
/// onu yalnız turn'den SONRA başlamış yeni program işi devralabilir.
enum ProgramStatusPrecedence {
    /// Uzun araç çağrıları hook'suz geçebilir; 7501'e geçmeden önce süren anlaşmazlık payı.
    static let hookSilenceFallback: TimeInterval = 2 * 60

    static func yield(
        previous: AgentStatusRow?,
        program: AgentRowState,
        programAgent: String?,
        programWorkingSince: TimeInterval?
    ) -> ProgramStatusYield {
        guard let previous, previous.origin == .hook else { return .none }
        let sameAgent = programAgent == nil || programAgent == previous.agent
        // Farklı uygulama kimliği bir çatal olabilir; yalnız turn'ü bitmiş hook
        // ajanı başka programın hemen devralmasına izin verir.
        if !sameAgent, previous.state == .done { return .none }
        if program == previous.state { return .forever }
        let fallback = ProgramStatusYield.until(previous.receivedAt + hookSilenceFallback)
        if previous.state == .done, program == .waiting || program == .working {
            // Codex, başlattığı arka plan terminali koşarken bitmiş turn'ün
            // working'ini yeniden raporlar: yalnız turn'den sonra başlayan iş sayılır.
            guard let since = programWorkingSince, since > previous.receivedAt else { return .forever }
            return program == .waiting ? .none : fallback
        }
        // Soru açıkken hook gelmez: sorudan önce başlamış bir working hiçbir şey kanıtlamaz.
        if previous.state == .waiting || previous.state == .blocked, program == .working,
           let since = programWorkingSince, since <= previous.receivedAt {
            return .forever
        }
        return fallback
    }

    /// OSC 7501 `app` kimliği → Lumi ajan adı (Orca `APP_TO_AGENT_TYPE` alt kümesi).
    static func agent(forApp app: String?) -> String? {
        guard let app else { return nil }
        return app == "claude-code" ? "claude" : app
    }
}
