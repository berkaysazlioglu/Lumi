import AppKit
import Foundation
import LumiKit
import SwiftTerm
import os

/// Teşhis izi (karar 83); io queue'dan da yazılabilsin diye dosya düzeyinde.
private let sessionLogger = LumiLog.logger("terminal")

@MainActor
protocol TerminalSessionDelegate: AnyObject {
    func session(_ session: TerminalSession, didChangeStatus status: TerminalStatus)
    func session(_ session: TerminalSession, didChangeAwaitingDecision awaiting: Bool)
    func session(_ session: TerminalSession, didChangeTitle title: String)
    func session(_ session: TerminalSession, didChangeProvider provider: AgentProvider?)
    /// Karar 90: doğrulanmış lider Codex hook'undan thread kimliği geldi.
    func session(_ session: TerminalSession, didChangeCodexSessionID sessionID: String)
    /// Karar 94: lider Claude hook'u terminalin yeni konuşma kimliğini bildirdi.
    /// Karar 140: `nil` = hook'tan öğrenilen kimlik claude çıkınca silindi.
    func session(_ session: TerminalSession, didChangeClaudeSessionID sessionID: String?)
    /// Karar 141: koşan claude'un bayrakları okundu/değişti.
    func sessionDidChangeClaudeLaunchArguments(_ session: TerminalSession)
    func session(_ session: TerminalSession, didChangeStalled stalled: Bool)
    /// Karar 104: Esc/Ctrl+C sonrası hook gelmedi, lider turn kesilmiş sayıldı.
    func sessionDidInferInterrupt(_ session: TerminalSession)
    func session(_ session: TerminalSession, didExitWithCode code: Int32)
    func session(_ session: TerminalSession, didFailWriteWithErrno code: Int32)
    func sessionDidBell(_ session: TerminalSession)
    /// Karar 57: terminalde bir link/path tıklandı.
    func session(_ session: TerminalSession, didActivateLink activation: TerminalLinkActivation)
}

/// Bir PTY oturumu + kalıcı SwiftTerm emülatörü (design/01 §1 — Seçenek A).
///
/// View PTY ömrü boyunca yaşar ve asla yok edilmez; ekran durumu yalnız burada,
/// emülatördedir. Replay/snapshot makinesi yoktur. PTY I/O io queue'da,
/// emülatör feed'i MainActor'da akar; ack senkron feed dönüşünde verilir.
///
/// Faz 4.1 sonrası bu tip yalnız **orkestrasyon** yapar: PTY (`PTYSpawning`),
/// view (`TerminalViewMaking`) ve görsel komutlar (`TerminalPresentation`)
/// enjekte edilen işbirlikçilerdir.
@MainActor
final class TerminalSession {
    static let initialCols: UInt16 = 120
    static let initialRows: UInt16 = 30
    static let scrollbackLines = 5000
    static let resizeDebounceInterval: TimeInterval = 0.15

    let id: TerminalID
    private(set) var meta: TerminalMeta
    weak var delegate: TerminalSessionDelegate?

    private let pty: any PTYControlling
    private let ioQueue: DispatchQueue
    private let pipeline: TerminalPipeline
    /// io queue → MainActor teslimlerinin şeridi (karar 200): oturumun BÜTÜN
    /// sıçramaları buradan geçer, sıra korunur; görünür terminal önce boşalır.
    private let delivery: MainDeliveryScheduler
    private let mainLane = MainDeliveryScheduler.Lane()
    private let hop: @Sendable (@escaping MainDeliveryScheduler.Work) -> Void
    /// Ham PTY bayt batch'leri için broadcaster (remote mirror).
    private let remoteOutputBroadcaster = EventBroadcaster<Data>()
    /// Controller aynaları: snapshot + sıralı baytlar + boyut değişiminde yeniden snapshot.
    private(set) lazy var mirrorFeed = RemoteMirrorFeed { [weak self] in
        let state = self?.serializeScreenState() ?? (data: Data(), cols: 0, rows: 0)
        return .snapshot(data: state.data, cols: state.cols, rows: state.rows)
    }
    let presentation: TerminalPresentation
    /// Exit sonrası her dış etki susar (bell dahil) — bayat sinyal yayılmaz.
    private(set) var isTerminated = false
    /// Son uygulanan yüzey durumu (Faz 4.3). Spawn anında hiçbir container'a
    /// bağlı olmadığından `.background` başlar — registry attach'te öne alır.
    private(set) var surfaceState: TerminalSurfaceState = .background
    /// Yüzey görünür ama çizilmiyor; odak ve durum etkilenmez. Nedenler
    /// birbirini ezmez: çizim hepsi kalkınca döner.
    enum DisplaySuspension: Hashable {
        /// Pencere örtülü / küçültülmüş ya da kart kaydırma alanının dışında (karar 200).
        case offscreen
        /// Chat görünümü terminalin üstünü kaplıyor (karar 214).
        case covered
    }
    private(set) var displaySuspensions: Set<DisplaySuspension> = []
    var isDisplaySuspended: Bool { !displaySuspensions.isEmpty }
    /// Çıktı şu an çiziliyor mu — değilse emülatör yalnız parse eder.
    var isRendering: Bool { surfaceState.isVisible && !isDisplaySuspended }
    private var pendingResize: DispatchWorkItem?
    private var launchGate: LaunchCommandGate?
    /// Karar 140: elle başlatılan claude'un kimliği hook'tan öğrenilebilir mi
    /// (DeepSeek gibi sarmalanmış claude launch'ında hayır).
    private let adoptsClaudeSession: Bool
    /// Karar 141: koşan claude'un argv'si (yalnız io queue'da kullanılır).
    private let claudeArguments: ClaudeArgumentsProbe
    /// Karar 94, 217: hangi hook olayı konuşmayı değiştirir.
    private var claudeConversation = ClaudeConversationTracker()

    init(
        repoPath: String,
        name: String,
        task: String?,
        claudeSessionID: String? = nil,
        adoptsClaudeSession: Bool = true,
        codexSessionID: String? = nil,
        codexHome: String? = nil,
        claudeConfigDirectory: String? = nil,
        launchedClaudeDirectly: Bool = false,
        provider: AgentProvider? = nil,
        environment: [String: String] = [:],
        hookEndpoint: AgentHookEndpoint? = nil,
        claudePluginDirectories: [String] = [],
        processArguments: @escaping @Sendable (Int32) -> [String]? = { ProcessArguments.read(pid: $0) },
        font: NSFont,
        ptySpawner: any PTYSpawning = SystemPTYSpawner(),
        viewMaker: any TerminalViewMaking = DropAwareTerminalViewMaker(),
        pipeline: TerminalPipeline? = nil,
        delivery: MainDeliveryScheduler = .shared
    ) throws {
        let id = TerminalID()
        self.id = id
        self.delivery = delivery
        self.hop = { [delivery, mainLane] work in delivery.post(work, on: mainLane) }
        self.adoptsClaudeSession = adoptsClaudeSession
        self.meta = TerminalMeta(
            id: id,
            name: name,
            repoPath: repoPath,
            createdAt: Date(),
            task: task,
            claudeSessionID: claudeSessionID,
            codexSessionID: codexSessionID,
            codexHome: codexHome,
            claudeConfigDir: claudeConfigDirectory,
            launchedClaudeDirectly: launchedClaudeDirectly,
            provider: provider
        )

        let queue = DispatchQueue(label: "lumi.terminal.\(id.raw.uuidString)", qos: .utility)
        self.ioQueue = queue
        self.pipeline = pipeline ?? TerminalPipeline(queue: queue, initialProvider: provider)

        self.pty = try ptySpawner.spawn(
            executable: ShellResolver.defaultShell(),
            args: ["-l"],
            cwd: repoPath,
            env: TerminalEnvironment.childEnvironment(
                overrides: environment, hookEndpoint: hookEndpoint, terminalID: id,
                claudePluginDirectories: claudePluginDirectories,
                claudeConfigDirectory: claudeConfigDirectory
            ),
            cols: Self.initialCols,
            rows: Self.initialRows,
            queue: queue
        )

        self.claudeArguments = ClaudeArgumentsProbe(pty: pty, read: processArguments)

        let view = viewMaker.makeView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 480),
            font: font
        )
        self.presentation = TerminalPresentation(view: view, scrollbackLines: Self.scrollbackLines)
        view.terminalDelegate = self
        (view as? FileDropAccepting)?.onFileDrop = { [weak self] paths in
            // Quote'lanmış path, newline'sız yazılır (Electron paritesi + karar 11)
            self?.write(ShellQuoting.joinedPaths(paths))
        }
        (view as? DropAwareTerminalView).map { linkView in
            // Karar 116: hover'da göreli yollar terminalin açıldığı dizine göre
            // diske sorulur (store'un çözümüyle aynı taban).
            linkView.linkBaseDirectory = repoPath
            linkView.pastedImagesDirectory = ClaudePastedImages.directory(for: self.meta)
            // Karar 57: link jestleri oturuma akar — düz tıkın fare raporu
            // popover'a dönüşürse PTY'ye hiç gitmez.
            linkView.onLinkGestureBegan = { [weak self] in self?.beginDeferringMouseReports() }
            linkView.onLinkGestureEnded = { [weak self] claimed in
                self?.endDeferringMouseReports(claimed: claimed)
            }
            linkView.onLinkActivation = { [weak self] link, gesture, anchor in
                guard let self else { return }
                self.delegate?.session(self, didActivateLink: TerminalLinkActivation(
                    terminalID: id, link: link.text, gesture: gesture, anchor: anchor, source: link.source
                ))
            }
        }

        wirePipeline()
        wirePTY()
    }

    // MARK: - Kablolama (io → main)

    private func wirePipeline() {
        let hop = self.hop
        pipeline.onFlushBatch = { [weak self] data in
            hop { self?.deliver(data) }
        }
        pipeline.onStatusChange = { [weak self] status in
            hop { self?.applyStatus(status) }
        }
        pipeline.onAwaitingDecisionChange = { [weak self] awaiting in
            hop { self?.applyAwaitingDecision(awaiting) }
        }
        pipeline.onDisplayTitle = { [weak self] title in
            hop { self?.applyTitle(title) }
        }
        pipeline.onProviderChange = { [weak self] provider in
            hop { self?.applyProvider(provider) }
        }
        pipeline.onStallChange = { [weak self] stalled in
            hop { self?.applyStalled(stalled) }
        }
        // main queue FIFO: aynı settle'ın status sıçramasından sonra iner.
        pipeline.onInterruptInferred = { [weak self] in
            hop { self?.applyInterruptInferred() }
        }
        // Karar 149: aktarım, görselin placeholder'larını taşıyan batch'ten önce
        // main'e iner (aynı FIFO) — tık anında kayıt hazırdır.
        pipeline.onKittyImageFile = { [weak self] file in
            hop { self?.recordKittyImage(file) }
        }
    }

    private func wirePTY() {
        let sessionID = id
        let hop = self.hop
        pty.onExit = { [weak self, pipeline] code in
            // io queue: önce timer iptal + kalan buffer flush,
            // sonra main'e exit bildirimi — main FIFO teslim sırasını korur
            sessionLogger.log("pty exit \(LumiLog.short(sessionID), privacy: .public) code \(code) (io queue)")
            pipeline.prepareForExit()
            hop { self?.handleExit(code: code) }
        }
        pty.onWriteFailure = { [weak self] code in
            hop { self?.handleWriteFailure(code) }
        }
        pty.startReading { [pipeline] data in
            pipeline.processOutput(data)
        }
    }

    /// Ack noktası: SwiftTerm feed'i senkron parse eder; dönüş = tüketildi
    /// (design/00 Ek A §A.1-2). Ölü oturuma teslim sessizce atlanır (native safeSend) —
    /// PTY suspend'de kalır, veri kaybolmaz. Feed süresi watchdog'a ölçtürülür
    /// (Ek A §A.2-10: >4 ms bütçe aşımı flush eşiğini küçültür).
    private func deliver(_ batch: Data) {
        guard !isTerminated else { return }
        launchGate?.noteOutput()
        if isRendering {
            pipeline.watchdog.measureFeed { presentation.feed(batch) }
            if let view = terminalView as? DropAwareTerminalView {
                view.noteLinkContentChanged()
                view.noteSearchContentChanged()
            }
        } else {
            // Karar 200: görüntülenmeyen terminal yalnız parse edilir.
            pipeline.watchdog.measureFeed { presentation.feedOffscreen(batch) }
        }
        remoteOutputBroadcaster.send(batch)
        mirrorFeed.output(batch)
        if pipeline.flow.noteConsumed(batch.count) {
            pty.resumeReading()
        }
    }

    private func applyStatus(_ status: TerminalStatus) {
        guard !isTerminated else { return }
        meta.status = status
        delegate?.session(self, didChangeStatus: status)
    }

    private func applyAwaitingDecision(_ awaiting: Bool) {
        guard !isTerminated else { return }
        delegate?.session(self, didChangeAwaitingDecision: awaiting)
    }

    /// Claude çalışırken başlığın baştaki ikonunu ~saniyede bir değiştirir;
    /// ikon sökülünce (`OSCTitleInterpreter`) geriye AYNI ad kalır. Değişmeyen
    /// başlık yayılmaz (karar 199): her yayın terminal listesini okuyan bütün
    /// yüzeyleri (grid, Projects, top bar) çalışan ajan başına yeniden çizdiriyordu.
    private func applyTitle(_ title: String) {
        guard !isTerminated, meta.oscTitle != title else { return }
        meta.oscTitle = title
        delegate?.session(self, didChangeTitle: title)
    }

    private func applyProvider(_ provider: AgentProvider?) {
        guard !isTerminated, meta.provider != provider else { return }
        meta.provider = provider
        delegate?.session(self, didChangeProvider: provider)
    }

    private func applyStalled(_ stalled: Bool) {
        guard !isTerminated else { return }
        delegate?.session(self, didChangeStalled: stalled)
    }

    private func recordKittyImage(_ file: KittyImageFile) {
        guard !isTerminated else { return }
        (terminalView as? DropAwareTerminalView)?.kittyImageFiles.record(file)
    }

    private func applyInterruptInferred() {
        guard !isTerminated else { return }
        delegate?.sessionDidInferInterrupt(self)
    }

    private func handleExit(code: Int32) {
        guard !isTerminated else { return }
        isTerminated = true
        sessionLogger.log("handleExit \(LumiLog.short(self.id), privacy: .public) code \(code) delegate=\(self.delegate != nil)")
        pendingResize?.cancel()
        launchGate?.cancel()
        launchGate = nil
        // design/01 §6 sırası: terminal kayıttan düştükten (isTerminated) sonra,
        // exit yayınından önce io tarafı kapanışı — timer iptal → OSC buffer sil →
        // statusMachine.onExit. Buradan doğan status yayını applyStatus'ta süzülür.
        ioQueue.async { [pipeline] in
            pipeline.finishExit(code: code)
        }
        delegate?.session(self, didExitWithCode: code)
    }

    /// PTY yazımı kalıcı olarak başarısız (child öldü) — karar 5: sessizce yutulmaz.
    private func handleWriteFailure(_ code: Int32) {
        guard !isTerminated else { return }
        delegate?.session(self, didFailWriteWithErrno: code)
    }

    // MARK: - Komutlar

    /// Launch komutunu shell hazır olunca yazar (karar 23): erken PTY yazımı
    /// shell init'inin girdi-flush'una denk gelip kaybolabiliyor — bkz.
    /// `LaunchCommandGate`.
    func scheduleLaunchCommand(_ command: String) {
        let gate = LaunchCommandGate()
        launchGate = gate
        gate.start { [weak self] in
            self?.write(command + "\r")
            self?.launchGate = nil
        }
    }

    func write(_ text: String) {
        write(Data(text.utf8))
    }

    // MARK: - Karar 191: Claude'u başka hesapla yeniden başlat

    /// Shell ön plana dönene (claude çıkana) kadar Ctrl+C gönderir, sonra
    /// `command`'ı yazar ve terminalin hesabını günceller. Claude süresinde
    /// çıkmazsa hiçbir şey yazmadan `false` döner — terminal eski hesabıyla
    /// sürer. Claude Code boş girdide iki Ctrl+C ile çıkar; çalışırken ilki
    /// turn'ü keser (UI bu yüzden onay ister).
    func restartClaude(
        command: String,
        claudeConfigDirectory: String?,
        newSessionID: String? = nil,
        timeout: Duration = .seconds(8),
        pollInterval: Duration = .milliseconds(300)
    ) async -> Bool {
        guard !isTerminated, let shell = pty.processID else { return false }
        let deadline = ContinuousClock.now + timeout
        while await foregroundProcessGroup() != shell {
            guard ContinuousClock.now < deadline, !isTerminated else { return false }
            write("\u{3}")
            try? await Task.sleep(for: pollInterval)
        }
        meta.claudeConfigDir = claudeConfigDirectory
        if let newSessionID {
            // Karar 191 eki: yeni oturum — kimlik spawn'daki gibi Lumi'nindir.
            meta.claudeSessionID = newSessionID
        }
        write(command + "\r")
        return true
    }

    /// `tcgetpgrp` PTY'nin io queue'sunda okunur.
    private func foregroundProcessGroup() async -> Int32? {
        await withCheckedContinuation { continuation in
            ioQueue.async { [pty] in continuation.resume(returning: pty.foregroundProcessGroup) }
        }
    }

    /// Karar 192: chat composer'ının gönderim kapısı — okuma PTY'nin io
    /// queue'sunda, main actor beklemeden yapılır.
    func isAgentInForeground(_ provider: AgentProvider) async -> Bool? {
        guard !isTerminated else { return false }
        return await withCheckedContinuation { continuation in
            ioQueue.async { [claudeArguments] in
                continuation.resume(returning: claudeArguments.isInForeground(provider))
            }
        }
    }

    /// Karar 45: hook sunucusundan gelen olay, diğer tüm durum sinyalleriyle
    /// aynı serial io queue'da uygulanır — OSC ve hook birbirini yarıştırmaz.
    func applyHookEvent(_ event: AgentHookEvent) {
        guard !isTerminated else { return }
        ioQueue.async { [weak self, pipeline, claudeArguments, hop] in
            // Karar 189: Codex'in geçici thread'lerinin olayları düşer, kimliği de değiştirmez.
            guard pipeline.processHookEvent(event), event.isLead, let sessionID = event.sessionID else { return }
            switch event.provider {
            case .codex: hop { self?.applyCodexSessionID(sessionID) }
            case .claude:
                if event.kind == .sessionEnd {
                    // Karar 141: sonraki claude (başka bayraklarla) yeniden okunur.
                    claudeArguments.reset()
                    hop { self?.endClaudeSession(sessionID, event: event) }
                } else {
                    let arguments = claudeArguments.capture()
                    hop {
                        self?.applyClaudeSessionID(sessionID, event: event)
                        if let arguments { self?.applyClaudeLaunchArguments(arguments) }
                    }
                }
            }
        }
    }

    /// Karar 94: kimlik taşıyan terminalde konuşma yalnız `SessionStart`'ta
    /// değişir (`/clear`, claude içi `/resume`, `/branch`); kaçırılmış bir dal
    /// sonraki lider olayda transkriptten doğrulanır (karar 217). Karar 140: kimliği olmayan
    /// terminalde (elle yazılan `claude`) lider hook'un herhangi bir olayı
    /// kimliği öğretir; `isClaudeSessionAdopted` ile işaretlenir.
    private func applyClaudeSessionID(_ sessionID: String, event: AgentHookEvent) {
        guard !isTerminated else { return }
        guard let current = meta.claudeSessionID else {
            guard adoptsClaudeSession else { return }
            meta.isClaudeSessionAdopted = true
            switchClaudeConversation(to: sessionID)
            return
        }
        guard current != sessionID else {
            claudeConversation.noteCurrentSession()
            return
        }
        switch claudeConversation.verdict(for: event, current: current) {
        case .ignore: break
        case .adopt: switchClaudeConversation(to: sessionID)
        case .verifyBranch(let path): verifyClaudeBranch(sessionID, of: current, transcriptPath: path)
        }
    }

    private func switchClaudeConversation(to sessionID: String) {
        claudeConversation.noteSwitch(from: meta.claudeSessionID, to: sessionID)
        publishClaudeSessionID(sessionID)
    }

    /// Transkriptin başı PTY kuyruğunu bekletmeden okunur; o arada konuşma
    /// değiştiyse sonuç düşer.
    private func verifyClaudeBranch(_ sessionID: String, of current: String, transcriptPath: String) {
        DispatchQueue.global(qos: .utility).async { [weak self, hop] in
            guard ClaudeBranchLineage.isInteractiveBranch(
                transcriptPath: transcriptPath, sessionID: sessionID, of: current
            ) else { return }
            hop {
                guard let self, !self.isTerminated, self.meta.claudeSessionID == current else { return }
                sessionLogger.log("claude branch recovered \(sessionID.prefix(8), privacy: .public)")
                self.switchClaudeConversation(to: sessionID)
            }
        }
    }

    private func endClaudeSession(_ sessionID: String, event: AgentHookEvent) {
        claudeConversation.noteSessionEnd(event, current: meta.claudeSessionID)
        releaseAdoptedClaudeSession(sessionID)
    }

    /// Karar 140: claude çıktı (`SessionEnd`) — hook'tan öğrenilen kimlik
    /// silinir ki geride kalan shell açılışta `claude --resume` ile geri
    /// gelmesin. `/clear`'ın `SessionEnd`'i de buradan geçer; ardından gelen
    /// `SessionStart` yeni kimliği yeniden öğretir. Spawn'da bilinen kimlik
    /// (karar 23) dokunulmaz.
    private func releaseAdoptedClaudeSession(_ sessionID: String) {
        guard !isTerminated, meta.isClaudeSessionAdopted, meta.claudeSessionID == sessionID else { return }
        meta.isClaudeSessionAdopted = false
        publishClaudeSessionID(nil)
    }

    /// Karar 141: bayraklar oturum kimliğine bağlıdır — kimliksiz terminalde
    /// (DeepSeek, kimliği silinmiş shell) resume yok, saklanmaz.
    private func applyClaudeLaunchArguments(_ arguments: [String]) {
        guard !isTerminated, meta.claudeSessionID != nil, meta.claudeLaunchArguments != arguments else { return }
        meta.claudeLaunchArguments = arguments
        delegate?.sessionDidChangeClaudeLaunchArguments(self)
    }

    private func publishClaudeSessionID(_ sessionID: String?) {
        meta.claudeSessionID = sessionID
        if sessionID == nil { meta.claudeLaunchArguments = nil }
        // Karar 139: görseller oturumun dizinindedir (`/clear` sonrası yenisi).
        (presentation.view as? DropAwareTerminalView)?.pastedImagesDirectory = ClaudePastedImages.directory(for: meta)
        delegate?.session(self, didChangeClaudeSessionID: sessionID)
    }

    private func applyCodexSessionID(_ sessionID: String) {
        guard !isTerminated, meta.codexSessionID != sessionID else { return }
        meta.codexSessionID = sessionID
        delegate?.session(self, didChangeCodexSessionID: sessionID)
    }

    // MARK: - Remote mirror

    func subscribeRemoteOutput() -> AsyncStream<Data> {
        remoteOutputBroadcaster.stream()
    }

    func subscribeScreenMirror() -> AsyncStream<TerminalMirrorEvent> {
        mirrorFeed.subscribe()
    }

    /// "Yazan kazanır" (karar 143 ek).
    func setRemoteGrid(_ grid: TerminalGrid) {
        guard !isTerminated else { return }
        (terminalView as? DropAwareTerminalView)?.setGridOverride(grid)
    }

    func clearRemoteGrid() {
        (terminalView as? DropAwareTerminalView)?.releaseGridOverride()
    }

    func writeRemoteInput(_ data: Data) {
        write(data)
    }

    func serializeScrollback() -> (data: Data, cols: Int, rows: Int) {
        // getBufferAsData() SwiftTerm'in public API'si (Terminal.swift:5919):
        // active buffer'ın TÜM satırlarını (scrollback + visible) UTF-8 döker —
        // telefon subscribe'da tam geçmişi görür. Sadece görünür satırlar YETMEZ.
        let terminal = presentation.view.getTerminal()
        let dims = terminal.getDims()
        return (data: terminal.getBufferAsData(), cols: dims.cols, rows: dims.rows)
    }

    /// Controller aynasının snapshot'ı: renkli hücreler + modlar + imleç (karar 143 ek).
    func serializeScreenState() -> (data: Data, cols: Int, rows: Int) {
        let terminal = presentation.view.getTerminal()
        let dims = terminal.getDims()
        let hidden = (presentation.view as? DropAwareTerminalView)?.isCursorHidden ?? false
        return (TerminalStateSnapshot.serialize(terminal, isCursorHidden: hidden), dims.cols, dims.rows)
    }

    /// Karar 57: düz tıkla açılan link eylemleri (Settings ▸ Terminal).
    func setLinkActionsEnabled(_ enabled: Bool) {
        (terminalView as? DropAwareTerminalView)?.isLinkActionsEnabled = enabled
    }

    /// Karar 197: kaydırma hızı çarpanı (Settings ▸ Terminal).
    func setScrollSpeed(_ speed: Double) {
        (terminalView as? DropAwareTerminalView)?.scrollSpeed = CGFloat(speed)
    }

    // MARK: - Test yardımcıları (LumiTerminalTests)

    @MainActor
    static func makeForTest() throws -> TerminalSession {
        try TerminalSession(
            repoPath: NSTemporaryDirectory(),
            name: "test",
            task: nil,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular)
        )
    }

    func injectFlushBatch(_ data: Data) {
        deliver(data)
    }

    /// Tüm PTY-bound yazımların tek hunisi (design/01 §4): klavye, SwiftTerm
    /// oto-yanıtları, programatik write — hepsi filtre + serial io queue'dan geçer.
    func write(_ data: Data) {
        guard !isTerminated else { return }
        if deferMouseReportIfNeeded(data) { return }
        ioQueue.async { [pipeline, pty] in
            let filtered = pipeline.processInput(data)
            guard !filtered.isEmpty else { return }
            pty.write(filtered)
        }
    }

    // MARK: - Link jesti sırasında fare raporlarını bekletme (karar 57)

    /// Bekleyen fare raporları; `nil` = bekletme kapalı. Düz tık bir linkin
    /// üstünde başladığında açılır: tık popover'a dönüşürse raporlar düşürülür
    /// (Claude caret'i oynamaz), dönüşmezse olduğu gibi akar.
    private var deferredMouseReports: [Data]?
    /// Emniyet tavanı: beklenmedik bir olay seli bekletmeyi kilitlemesin.
    private static let maxDeferredMouseReports = 64

    private func beginDeferringMouseReports() {
        deferredMouseReports = []
    }

    private func endDeferringMouseReports(claimed: Bool) {
        let pending = deferredMouseReports
        deferredMouseReports = nil
        guard !claimed, let pending else { return }
        pending.forEach { write($0) }
    }

    /// `true` → rapor bekletildi, bu çağrıda PTY'ye yazılmaz.
    private func deferMouseReportIfNeeded(_ data: Data) -> Bool {
        guard var pending = deferredMouseReports, TerminalMouseReport.isReport(data) else { return false }
        guard pending.count < Self.maxDeferredMouseReports else {
            endDeferringMouseReports(claimed: false)
            return false
        }
        pending.append(data)
        deferredMouseReports = pending
        return true
    }

    func requestResize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0, !isTerminated else { return }
        pendingResize?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isTerminated else { return }
            self.ioQueue.async { [pty = self.pty] in
                pty.resize(cols: UInt16(cols), rows: UInt16(rows))
            }
        }
        pendingResize = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.resizeDebounceInterval, execute: work)
    }

    func setTabFocused(_ focused: Bool) {
        ioQueue.async { [pipeline] in
            pipeline.setTabFocused(focused)
        }
    }

    func setWindowFocused(_ focused: Bool) {
        ioQueue.async { [pipeline] in
            pipeline.setWindowFocused(focused)
        }
    }

    /// Faz 4.3 — yüzey geçişi: görünürlük politikası ve odak TEK atomik adımda
    /// (io queue'da) uygulanır. `isFocused` çağıranın (manager) bildiği odak
    /// otoritesidir; oturum kendi başına odak varsaymaz.
    func setSurfaceState(_ state: TerminalSurfaceState, isFocused: Bool) {
        guard !isTerminated else { return }
        let wasRendering = isRendering
        surfaceState = state
        ioQueue.async { [pipeline] in
            pipeline.applySurfaceState(state, isFocused: isFocused)
        }
        renderingDidChange(from: wasRendering)
    }

    /// Karar 200: pencere örtüldü / kart kaydırma dışına çıktı (ya da geri
    /// geldi). Karar 214: chat terminali kapladı. Emülatör beslenmeye devam
    /// eder; yalnız çizim işi durur.
    ///
    /// Teslim aralığı yalnız ekran dışında genişler: chat kaplıyken kullanıcı o
    /// ajanla çalışmaktadır ve kartlar terminal ekranını okur.
    func setDisplaySuspended(_ suspended: Bool, reason: DisplaySuspension = .offscreen) {
        guard !isTerminated, displaySuspensions.contains(reason) != suspended else { return }
        let wasRendering = isRendering
        if suspended { displaySuspensions.insert(reason) } else { displaySuspensions.remove(reason) }
        if reason == .offscreen {
            ioQueue.async { [pipeline] in
                pipeline.setDisplaySuspended(suspended)
            }
        }
        renderingDidChange(from: wasRendering)
    }

    /// Çizime dönüş: gizliyken parse edilen çıktı tek tam çizimle yakalanır.
    private func renderingDidChange(from wasRendering: Bool) {
        delivery.setPriority(surfaceState.isVisible && !displaySuspensions.contains(.offscreen), for: mainLane)
        guard isRendering, !wasRendering else { return }
        presentation.resumeDisplay()
        (terminalView as? DropAwareTerminalView)?.noteSearchContentChanged()
    }

    /// PTY çocuk sürecinin pid'i; sonlanmış oturumda `nil`.
    var processID: Int32? { isTerminated ? nil : pty.processID }

    func terminate() {
        sessionLogger.log("terminate \(LumiLog.short(self.id), privacy: .public) pid \(self.pty.processID.map(String.init) ?? "nil", privacy: .public)")
        pty.terminate()
    }

    /// SIGWINCH poke'u (görsel uzantıdan çağrılır; PTY erişimi burada kapalı kalır).
    func pokePTYRepaint() {
        pty.pokeRepaint()
    }
}

/// Karar 141: terminalin ön planındaki claude'un argv'sinden resume bayrakları.
/// Yalnız PTY'nin io queue'sunda kullanılır; claude başına bir kez okunur
/// (`SessionEnd` sıfırlar). Ön planda claude yoksa okuma sonraki hook'ta denenir.
private final class ClaudeArgumentsProbe: @unchecked Sendable {
    private let pty: any PTYControlling
    private let read: @Sendable (Int32) -> [String]?
    private var isCaptured = false

    init(pty: any PTYControlling, read: @escaping @Sendable (Int32) -> [String]?) {
        self.pty = pty
        self.read = read
    }

    func capture() -> [String]? {
        guard !isCaptured, let group = pty.foregroundProcessGroup,
              let argv = read(group),
              let arguments = ClaudeLaunchArguments.resumable(fromProcessArguments: argv) else { return nil }
        isCaptured = true
        return arguments
    }

    func reset() {
        isCaptured = false
    }

    /// Karar 192: ön plan süreç grubunun lideri bu ajan mı; okunamazsa `nil`.
    func isInForeground(_ provider: AgentProvider) -> Bool? {
        guard let group = pty.foregroundProcessGroup, let argv = read(group) else { return nil }
        return AgentProcess.isRunning(provider, argv: argv)
    }
}
