import Foundation
import LumiKit

/// Terminal başına okuma/yazma boru hattı durumu (design/01 §3-4).
///
/// TÜM üyelere yalnız terminalin serial io queue'sundan dokunulur; `@unchecked
/// Sendable` bu confinement sözleşmesine dayanır. Callback'ler io queue'da çağrılır;
/// tüketici (TerminalSession) main'e kendisi sıçrar.
///
/// Durum otoritesi (karar 45): ajan hook olayları (`processHookEvent`) geldiği
/// andan itibaren `hookReducer.isBound` açılır ve OSC başlığı durumu SÜRMEZ —
/// yalnız başlık metnini günceller. Hook yoksa Claude başlık sezgisiyle sürülür.
///
/// Codex'in durumu hook'lardan ve Codex'in kendi yazdığı OSC 7501 Program
/// Status raporundan gelir (karar 176 + 189, Orca paritesi): çıktı sessizliği /
/// Enter / başlık sezgisi yoktur. İkisi `ProgramStatusArbiter`'da birleşir —
/// hook'lar kazanır, 7501 hook'ların sustuğu yeri (hook'lar kapalı, kurulamamış,
/// ilk turn'den önce, 2 dk sessizlik) doldurur. Codex klavye kesmesi
/// çıkarılmaz: Esc görünüm de kapatır, Ctrl+C yan sohbetten çıkar — hüküm
/// `Interrupt` hook'unundur.
final class TerminalPipeline: @unchecked Sendable {
    let flow: FlowController
    let statusMachine = StatusStateMachine()
    let decisionTracker = DecisionTracker()
    let hookReducer = AgentHookStatusReducer()
    /// Karar 189: hook ↔ OSC 7501 hakemi ve Codex geçici-thread süzgeci.
    let programStatusArbiter: ProgramStatusArbiter
    private let programStatus = ProgramStatusChannel()
    private var codexThreads = CodexThreadFilter()

    private var decoder = UTF8StreamDecoder()
    private let oscParser = OSCStreamParser()
    /// Karar 149: kitty grafiklerinin dosya aktarımları (görsel kimliği → yol).
    private let kittyFiles = KittyGraphicsFileParser()
    /// Karar 203: büyük PNG dosya aktarımları emülatöre önizleme boyutunda ham
    /// piksel olarak gider (her çizimde PNG çözümü yerine).
    private let kittyImages: KittyImageTransmissionRewriter
    /// Ham OSC olaylarını Lumi semantiğine çeviren zincir (Faz 4.8 / OCP):
    /// yeni ajan ya da yeni OSC kodu, pipeline'a dokunmadan enjekte edilir.
    private let semantics: OSCSemanticsChain
    private var inferencer = ProviderInferencer()
    private var inputFilter = PTYInputFilter()
    private let coalescer: OutputCoalescer
    /// Esc/Ctrl+C sonrası hook gelmezse kesme çıkarımı (Orca
    /// `AGENT_INTERRUPT_SETTLE_MS`).
    private let interruptTimer: InterruptSettleTimer
    /// Donma gözetimi + adaptif batching (design/00 Ek A §A.2-10).
    let watchdog: FeedWatchdog
    /// Dışa en son bildirilen sağlayıcı kimliği — yalnız gerçek değişim yayılır.
    private var reportedProvider: AgentProvider?
    /// Coalescer aralığının iki girdisi (`applyCoalescerPolicy`).
    private var isSurfaceVisible = false
    private var isDisplaySuspended = false

    // @Sendable: bu callback'ler io queue'da çağrılır; MainActor bağlamında atanan
    // closure'ların izolasyon miras almasını engeller (tüketici main'e kendisi sıçrar)
    var onStatusChange: (@Sendable (TerminalStatus) -> Void)?
    /// "Karar bekliyor" (izin promptu) sinyali — status'ten ayrı; kuyruk tüketir.
    var onAwaitingDecisionChange: (@Sendable (Bool) -> Void)?
    var onDisplayTitle: (@Sendable (String) -> Void)?
    /// Terminaldeki ajan kimliği değişti (karar 45): launch komutu / çıktı
    /// çıkarımı / hook sağlayıcısı; `nil` = düz shell.
    var onProviderChange: (@Sendable (AgentProvider?) -> Void)?
    var onFlushBatch: (@Sendable (Data) -> Void)?
    /// Feed akışı durdu / düzeldi (Ek A §A.2-10). UI "stalled" rozeti gösterir.
    var onStallChange: (@Sendable (Bool) -> Void)?
    /// Karar 104: kesme çıkarımı GERÇEKTEN etki üretti (lider turn kesildi).
    /// Aynı adımın status etkilerinden SONRA çağrılır. Codex'te kaynak
    /// çıkarım değil `Interrupt` hook'udur (karar 189) — sözleşme aynı.
    var onInterruptInferred: (@Sendable () -> Void)?
    /// Karar 149: terminale dosyadan okunan bir kitty görseli aktarıldı.
    var onKittyImageFile: (@Sendable (KittyImageFile) -> Void)?

    /// Scheduler'lar enjekte edilebilir (varsayılan = io queue üzerinde gerçek
    /// dispatch timer'ı): orkestrasyon testleri 16 ms / 0,5 sn beklemeden,
    /// deterministik olarak koşar (design/01 §7 "öncelikli test hedefleri").
    init(
        queue: DispatchQueue,
        flow: FlowController = FlowController(),
        coalescerScheduler: OneShotScheduling? = nil,
        interruptScheduler: OneShotScheduling? = nil,
        programStatusRecheckScheduler: OneShotScheduling? = nil,
        semantics: [any OSCSemantics] = OSCSemanticsDefaults.all,
        watchdogHeartbeat: (any HeartbeatScheduling)? = nil,
        clock: any MonotonicClock = SystemMonotonicClock(),
        initialProvider: AgentProvider? = nil,
        kittyImageRewriter: KittyImageTransmissionRewriter? = nil
    ) {
        self.flow = flow
        if let kittyImageRewriter {
            self.kittyImages = kittyImageRewriter
        } else {
            let downsampler = KittyImageDownsampler()
            self.kittyImages = KittyImageTransmissionRewriter(
                downsample: { downsampler.image(path: $0, columns: $1, rows: $2) },
                writeTemporary: KittyImageDownsampler.writeTemporary
            )
        }
        self.semantics = OSCSemanticsChain(semantics)
        self.reportedProvider = initialProvider
        let coalescer = OutputCoalescer(
            scheduler: coalescerScheduler ?? DispatchOneShotScheduler(queue: queue)
        )
        self.coalescer = coalescer
        self.interruptTimer = InterruptSettleTimer(
            scheduler: interruptScheduler ?? DispatchOneShotScheduler(queue: queue)
        )
        self.programStatusArbiter = ProgramStatusArbiter(
            clock: clock,
            recheckScheduler: programStatusRecheckScheduler ?? DispatchOneShotScheduler(queue: queue)
        )
        self.watchdog = FeedWatchdog(
            clock: clock,
            heartbeat: watchdogHeartbeat ?? DispatchHeartbeatScheduler(queue: queue),
            budget: coalescer.budget,
            inFlight: { [flow] in flow.inFlight }
        )
        if let initialProvider {
            inferencer.applyOSCHint(AgentHint(rawValue: initialProvider.rawValue))
        }

        coalescer.onFlush = { [weak self] data in
            self?.onFlushBatch?(data)
        }
        interruptTimer.onSettle = { [weak self] in
            self?.settleInterrupt()
        }
        programStatusArbiter.onRecheckEffects = { [weak self] effects in
            self?.apply(effects)
        }
        statusMachine.onChange = { [weak self] status in
            self?.onStatusChange?(status)
        }
        decisionTracker.onChange = { [weak self] awaiting in
            self?.onAwaitingDecisionChange?(awaiting)
        }
        watchdog.onStallChange = { [weak self] stalled in
            self?.onStallChange?(stalled)
        }
        watchdog.start()
    }

    // MARK: - Okuma yolu (chunk sırası)

    func processOutput(_ data: Data) -> PTYProcess.ReadDirective {
        // Emülatöre gidecek baytlar: akış kontrolü ÜRETİLEN değil TESLİM
        // EDİLECEK miktarı sayar — dönüştürücü bayt sayısını değiştirir ve
        // yarım diziyi bekletir; özgün uzunluk sayılsaydı in-flight sayacı
        // sıfıra dönmez, okuma kalıcı olarak askıya alınırdı.
        let emulatorBytes = kittyImages.rewrite(data)
        let directive = flow.noteProduced(emulatorBytes.count)
        if !emulatorBytes.isEmpty { watchdog.noteProduced() }
        for file in kittyFiles.feed(data) {
            onKittyImageFile?(file)
        }
        let text = decoder.decode(data)
        if !text.isEmpty {
            inferencer.observeOutput(text)
            for raw in oscParser.feed(text) {
                let events = semantics.interpret(raw, hint: inferencer.hint)
                OSCTracer.trace(raw: raw, events: events)
                for event in events {
                    handle(event)
                }
            }
        }
        for projection in programStatus.feed(data) {
            handleProgramStatus(projection)
        }
        reportProviderIfChanged()
        if !emulatorBytes.isEmpty { coalescer.ingest(emulatorBytes) }
        return directive == .suspend ? .suspend : .proceed
    }

    private func handle(_ event: OSCEvent) {
        switch event {
        case .title(let title):
            if let hint = title.providerHint {
                inferencer.applyOSCHint(hint)
            }
            if let display = title.displayTitle {
                onDisplayTitle?(display)
            }
            // Codex başlığı (karar 176) iş durumunu taşımaz: ✳ olmayan her
            // başlık "çalışıyor" sayılırdı — durum yalnız hook'tan gelir.
            guard !hookReducer.isBound, inferencer.hint != .codex,
                  let isWorking = title.isWorking else { return }
            statusMachine.onTitleChange(isWorking: isWorking)
            // Çalışmaya dönüş izin promptunun kapandığını gösterir.
            if isWorking { decisionTracker.onWorking() }
        case .notification(let kind):
            switch kind {
            case .codexTurnComplete:
                // Yalnız kimlik (karar 176): Codex'in durumu hook'lardan gelir.
                inferencer.applyOSCHint(.codex)
            case .permissionRequest:
                // "Karar bekliyor" — status'e dokunma; yalnız ayrı sinyali kaldır.
                guard !hookReducer.isBound else { return }
                decisionTracker.onPermissionRequest()
            }
        }
    }

    /// Karar 189: Codex'in kendi raporu. `app=codex` kimlik kanıtıdır; durumu
    /// yalnız hakem kabul ederse sürer.
    private func handleProgramStatus(_ projection: ProgramStatusProjection) {
        if projection.app == ProgramStatusArbiter.codexApp {
            inferencer.applyOSCHint(.codex)
        }
        if let effects = programStatusArbiter.offer(projection) {
            apply(effects)
        }
    }

    // MARK: - Hook yolu (karar 45)

    /// Ajan hook olayı: reducer etkilerini durum makinesine uygular. Bekleyen
    /// kesme çıkarımı iptal olur — gerçek sinyal geldi. Dönüş: olay kabul
    /// edildi mi — Codex'in geçici thread'lerinin (`/side`, gizli başlık
    /// thread'i) olayları düşer ve resume kimliğini de değiştirmez (karar 189).
    @discardableResult
    func processHookEvent(_ event: AgentHookEvent) -> Bool {
        let verdict = codexThreads.route(event)
        guard verdict != .drop else { return false }
        interruptTimer.cancel()
        // Karar 104 sözleşmesi: Codex'te kesmenin hükmü `Interrupt` hook'udur.
        let interruptsTurn = event.provider == .codex && event.kind == .interrupt
            && event.isLead && hookReducer.isLeadRunning
        let effects = verdict == .startNewThread
            ? hookReducer.reduceCodexNewThreadPrompt(event)
            : hookReducer.reduce(event)
        codexThreads.noteAccepted(event)
        apply(effects)
        noteHookRow()
        if interruptsTurn { onInterruptInferred?() }
        if case .sessionEnd = event.kind {
            // Ajan çıktı: geride düz shell var; eski çıkarım hint'i de düşer.
            inferencer.reset()
        } else {
            inferencer.applyOSCHint(AgentHint(rawValue: event.provider.rawValue))
        }
        reportProviderIfChanged()
        return true
    }

    /// Hook satırının hakemdeki hâli (Orca dili): çalışıyor / karar bekliyor / bitti.
    private func noteHookRow() {
        guard hookReducer.isBound else {
            programStatusArbiter.noteHook(state: nil, agent: nil)
            return
        }
        let state: AgentRowState = hookReducer.isRunning
            ? (decisionTracker.isAwaitingDecision ? .waiting : .working)
            : .done
        programStatusArbiter.noteHook(state: state, agent: hookReducer.provider?.rawValue)
    }

    private func apply(_ effects: [AgentHookEffect]) {
        for effect in effects {
            switch effect {
            case .working:
                statusMachine.onTitleChange(isWorking: true)
            case .turnEnded:
                statusMachine.onTitleChange(isWorking: false)
            case .turnFailed:
                statusMachine.onTurnFailed()
            case .sessionIdle, .sessionEnded:
                statusMachine.reset()
                decisionTracker.reset()
            case .decisionRequested:
                decisionTracker.onPermissionRequest()
            case .decisionResolved:
                decisionTracker.onWorking()
            }
        }
    }

    /// Esc/Ctrl+C sonrası pencere doldu ve hook gelmedi → kesildi say.
    private func settleInterrupt() {
        guard statusMachine.status == .working else { return }
        let effects = hookReducer.inferInterrupt()
        guard !effects.isEmpty else { return }
        apply(effects)
        onInterruptInferred?()
    }

    private func reportProviderIfChanged() {
        let current: AgentProvider? = hookReducer.isBound
            ? hookReducer.provider
            : AgentProvider(rawValue: inferencer.hint.rawValue)
        guard current != reportedProvider else { return }
        reportedProvider = current
        onProviderChange?(current)
    }

    // MARK: - Yazma yolu

    /// Filtre → inference → kesme çıkarımı. Dönen veri PTY'ye yazılacak veridir;
    /// boşsa yazım atlanır (filtre her şeyi söktüyse).
    func processInput(_ data: Data) -> Data {
        InputTracer.trace("write/pre-filter", data)
        let filtered = inputFilter.filter(data)
        InputTracer.trace("write/post-filter", filtered)
        guard !filtered.isEmpty else { return filtered }
        let text = String(decoding: filtered, as: UTF8.self)
        inferencer.observeInput(text)
        if hookReducer.isBound, hookReducer.provider == .codex {
            skipCodexQuestionIfRequested(filtered)
        } else if hookReducer.isBound, statusMachine.status == .working,
                  InterruptSettleTimer.isInterruptKeystroke(filtered) {
            interruptTimer.touch()
        }
        reportProviderIfChanged()
        return filtered
    }

    /// Ctrl+] Codex'in odaktaki açık sorusunu atlar; hook gelmez (Orca
    /// `isCodexSkipQuestionInput`).
    private func skipCodexQuestionIfRequested(_ data: Data) {
        guard CodexHookFields.isSkipQuestionInput(data) else { return }
        let effects = hookReducer.skipCodexAsyncQuestion()
        guard !effects.isEmpty else { return }
        apply(effects)
        noteHookRow()
    }

    // MARK: - Odak / yüzey / yaşam döngüsü

    func setTabFocused(_ focused: Bool) {
        focused ? statusMachine.onFocus() : statusMachine.onBlur()
    }

    func setWindowFocused(_ focused: Bool) {
        focused ? statusMachine.onWindowFocus() : statusMachine.onWindowBlur()
    }

    /// Faz 4.3 — yüzey geçişinin io tarafı: akış politikası (coalescer aralığı)
    /// ve odak (status makinesi) TEK çağrıda, aynı serial queue adımında
    /// uygulanır. İkisi ayrı çağrılardan aksaydı aradaki pencerede "görünmüyor
    /// ama hâlâ odaklı" ara durumu gözlemlenebilirdi.
    ///
    /// `isFocused` otoritesi manager'dadır (`setFocused`): foreground olmak
    /// tek başına odak kazandırmaz — grid'deki her kart foreground'dur, yalnız
    /// biri odaklıdır.
    func applySurfaceState(_ state: TerminalSurfaceState, isFocused: Bool) {
        isSurfaceVisible = state.isVisible
        applyCoalescerPolicy()
        if state.isVisible {
            if isFocused { statusMachine.onFocus() }
        } else {
            statusMachine.onBlur()
        }
    }

    /// Karar 200: yüzey görünür ama ekranda değil (pencere örtülü, kart
    /// kaydırma dışında). Yalnız akış politikası değişir — odak ve durum
    /// makinesi yüzey durumuna bağlı kalır.
    func setDisplaySuspended(_ suspended: Bool) {
        isDisplaySuspended = suspended
        applyCoalescerPolicy()
    }

    private func applyCoalescerPolicy() {
        coalescer.setHidden(!isSurfaceVisible || isDisplaySuspended)
    }

    /// Exit-cleanup'ın io tarafı (sıra-bağımlı): timer iptali + kalan
    /// buffer'ın boşaltılması. Status yayını yapılmaz — Electron paritesi:
    /// kayıttan düşmüş terminale stale status push edilmez.
    func prepareForExit() {
        watchdog.stop()
        interruptTimer.cancel()
        programStatusArbiter.reset()
        decisionTracker.reset()
        // Dönüştürücünün beklettiği yarım dizi de emülatöre iner.
        let pending = kittyImages.flush()
        if !pending.isEmpty {
            _ = flow.noteProduced(pending.count)
            coalescer.ingest(pending)
        }
        coalescer.flushNow()
    }

    /// Exit-cleanup'ın sıra-bağımlı ikinci yarısı (design/01 §6): timer iptal →
    /// OSC buffer sil → status makinesine exit. Terminal kayıttan düştükten SONRA
    /// çağrılır; buradan doğan status yayını tüketici tarafında (isTerminated)
    /// süzülür — bayat push Electron paritesinde de yoktur.
    func finishExit(code: Int32) {
        watchdog.stop()
        interruptTimer.cancel()
        oscParser.reset()
        kittyFiles.reset()
        programStatus.reset()
        programStatusArbiter.reset()
        codexThreads.reset()
        hookReducer.reset()
        statusMachine.onExit(code: code)
    }

    var currentHint: AgentHint {
        inferencer.hint
    }
}
