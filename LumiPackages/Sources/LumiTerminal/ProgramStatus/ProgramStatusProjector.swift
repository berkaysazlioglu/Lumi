/// Bir durum satırının (Orca `AgentStatusState`) hâli — hook'ların ve OSC
/// 7501'in ortak dili; öncelik kuralı bunu karşılaştırır (karar 189).
enum AgentRowState: Equatable, Sendable {
    case working
    /// İzin ya da soru: insan bekleniyor (turn'e ait).
    case waiting
    /// Giriş ya da adsız blok (yalnız OSC 7501 söyler).
    case blocked
    case done
}

/// Bitmiş turn'ün sonucu: `error` raporu `failure`'dır.
enum AgentTurnOutcome: Equatable, Sendable {
    case success
    case failure
}

/// OSC 7501 kök kaydının satır projeksiyonu (Orca `createProgramStatusProjector`).
struct ProgramStatusProjection: Equatable, Sendable {
    var state: AgentRowState
    var outcome: AgentTurnOutcome?
    /// Dinlenme: program boşta, görülmemiş sonuç yok (Lumi'de `idle`).
    var isSessionBoundary: Bool
    /// Raporun `app` kimliği (`codex`, `claude-code`…).
    var app: String?
    /// Kayıt kalmadı (clear / RIS / iş ortasında bitiş): programın satırı da gider.
    var removesRow: Bool

    static let restBoundary = ProgramStatusProjection(
        state: .done, outcome: nil, isSessionBoundary: true, app: nil, removesRow: false
    )
}

/// OSC 7501 olaylarını satır projeksiyonuna çeviren saf, durumlu yapı (karar
/// 189). Orca'dan farkı: Codex alt kayıt göndermediği için alt ajan kadrosu,
/// facet (ilerleme/mesaj) ve zaman damgaları taşınmaz — yalnız kök.
struct ProgramStatusProjector {
    private struct RootProjection: Equatable {
        let state: AgentRowState
        let outcome: AgentTurnOutcome?
        let isSessionBoundary: Bool
    }

    private var records = ProgramStatusRecordSet()
    private var lastRoot: RootProjection?
    private var lastPayload: ProgramStatusProjection?
    /// Program bitti; bir sonraki projeksiyon yeni bir çağrıyı başlatır.
    private var invocationEnded = false
    private var reportedSinceEnd = false

    var root: ProgramStatusRecord? { records.root }

    mutating func process(_ events: [ProgramStatusStreamEvent]) -> [ProgramStatusProjection] {
        var payloads: [ProgramStatusProjection] = []
        for event in events {
            let changed: Bool
            switch event {
            case .message(.query):
                continue
            case .message(.report(let report)):
                changed = records.apply(report)
                reportedSinceEnd = true
            case .promptStart:
                changed = records.endProgram()
            case .fullReset:
                changed = records.reset()
            }
            let isReport = if case .message = event { true } else { false }
            let endsInvocation = !isReport && reportedSinceEnd
            if endsInvocation { reportedSinceEnd = false }
            if changed, let payload = projectChange() {
                payloads.append(payload)
            }
            // Bitişin kendi projeksiyonundan SONRA: yalnız bir sonraki rapor yeni çağrı açar.
            if endsInvocation { invocationEnded = true }
        }
        return payloads
    }

    // MARK: - Projeksiyon

    private mutating func projectChange() -> ProgramStatusProjection? {
        let payload = project()
        guard records.root == nil, !records.hasDescendants else { return payload }
        // Kaldırma, son projeksiyon zaten dinlenme sınırı olsa bile haberdir.
        var removal = payload ?? .restBoundary
        removal.removesRow = true
        return removal
    }

    private mutating func project() -> ProgramStatusProjection? {
        let root = records.root
        let newInvocation = invocationEnded
        invocationEnded = false
        guard let projection = projectRoot(root, newInvocation: newInvocation) else {
            lastRoot = nil
            lastPayload = nil
            return nil
        }
        // Yeni çağrıda aynı sonuç da haberdir.
        if newInvocation || projection.state != lastRoot?.state || projection.outcome != lastRoot?.outcome {
            lastPayload = nil
        }
        lastRoot = projection
        let payload = ProgramStatusProjection(
            state: projection.state, outcome: projection.outcome,
            isSessionBoundary: projection.isSessionBoundary, app: root?.app, removesRow: false
        )
        // Yeniden çizim raporları tekilleşir: yalnız değişen projeksiyon iner.
        guard payload != lastPayload else { return nil }
        lastPayload = payload
        return payload
    }

    private func projectRoot(_ root: ProgramStatusRecord?, newInvocation: Bool) -> RootProjection? {
        guard let root else {
            // Düşen kayıt programın bittiğini kanıtlar, nasıl bittiğini değil.
            guard let lastRoot, !lastRoot.isSessionBoundary else { return nil }
            return RootProjection(state: .done, outcome: nil, isSessionBoundary: true)
        }
        switch root.state {
        case .working:
            return RootProjection(state: .working, outcome: nil, isSessionBoundary: false)
        case .blocked:
            let state: AgentRowState = root.kind?.isTurnScoped == true ? .waiting : .blocked
            return RootProjection(state: state, outcome: nil, isSessionBoundary: false)
        case .done:
            return RootProjection(state: .done, outcome: .success, isSessionBoundary: false)
        case .error:
            return RootProjection(state: .done, outcome: .failure, isSessionBoundary: false)
        case .idle:
            let rest = RootProjection(state: .done, outcome: nil, isSessionBoundary: true)
            guard !newInvocation, let lastRoot, !lastRoot.isSessionBoundary else { return rest }
            // Aynı çağrı dinlenirken görülmemiş sonuç korunur. Codex'in idle'ı
            // açılış işinin ardından da gelir: dinlenmeyi kanıtlar, sonucu değil
            // (kesmenin hükmü tuş/hook'undur).
            return lastRoot.state == .done ? lastRoot : rest
        }
    }
}
