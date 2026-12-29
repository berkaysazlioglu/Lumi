import Foundation
import LumiKit

/// `remote_wait_for_terminal` (karar 221): hub'daki ajanın turu bitene, karar
/// isteyene ya da kapanana kadar bekler. Durum hub'ın `sessions` yayınından okunur;
/// beklerken hub'a istek gitmez.
extension RemoteMCPToolbox {
    static let waitPoll: Duration = .milliseconds(250)
    static let waitMessageLimit = 5
    /// Cevaplanmış kararın ekranına yeniden bakma aralığı (ardışık izin bayrağı değiştirmez).
    static let dialogRecheck: Duration = .seconds(5)

    func notePrompt(hub: RemoteHubInfo, sessionId: String, _ baseline: RemotePromptMark.Baseline) {
        let current = now()
        prompts = prompts.filter { current < $0.value.startDeadline }
        prompts[Self.promptKey(hub, sessionId)] = RemotePromptMark(at: current, baseline: baseline)
    }

    func waitForTerminal(_ args: [String: Any]) async throws -> MCPToolResult {
        let hub = try connectedHub(args)
        let session = try resolveTerminal(args, hub: hub)
        guard session.provider != nil else {
            throw ToolFailure("\(Self.title(session)) is a shell; it has no turns to wait for. Use remote_read_terminal.")
        }
        let key = Self.promptKey(hub, session.id)
        let seconds = Self.waitSeconds(args["timeout_seconds"])
        let deadline = now() + .seconds(seconds)
        var turn = RemoteTurnWait(prompt: prompts[key])
        var nextDialogCheck = now()
        while true {
            if try isReachable(hub) {
                let latest = controller.snapshot(hub.id)?.session(session.id)
                let outcome = turn.observe(latest, at: now())
                if turn.hasStarted || outcome != nil { prompts[key] = nil }
                if let outcome, outcome != .needsDecision || now() >= nextDialogCheck {
                    if let result = await report(outcome, session: latest ?? session, hub: hub) { return result }
                    nextDialogCheck = now() + Self.dialogRecheck
                }
            }
            guard now() < deadline, !Task.isCancelled else { break }
            await sleep(Self.waitPoll)
        }
        return MCPToolResult(text: controller.linkState(hub.id).isConnected
            ? "\(Self.title(session)) on \(hub.name) is still working after \(seconds)s. Call remote_wait_for_terminal again to keep waiting."
            : "\(hub.name) is unreachable right now; Lumi keeps trying to reconnect. Call remote_wait_for_terminal again to keep waiting.")
    }

    /// `false`: bağlantı kendiliğinden dönecek, bu arada anlık görüntü bayattır.
    private func isReachable(_ hub: RemoteHubInfo) throws -> Bool {
        switch controller.linkState(hub.id) {
        case .connected: return true
        case .connecting, .waitingForHub: return false
        case .disconnected, .rejected:
            throw ToolFailure("The connection to \(hub.name) ended while waiting; the terminal keeps running there. Use remote_connect_hub.")
        }
    }

    /// Hub'ın "karar bekliyor" bayrağı izin verilince değil, izin verilen araç BİTİNCE
    /// düşer. Ekranda diyalog yoksa karar cevaplanmıştır ve ajan çalışıyordur (`nil`).
    private func openDialog(_ session: RemoteSessionInfo, hub: RemoteHubInfo) async -> MCPToolResult? {
        let shown: String
        do {
            let text = try await controller.readScreen(hubId: hub.id, sessionId: session.id)
            guard Self.showsDialog(text, provider: session.provider) else { return nil }
            shown = Self.screenSection(text)
        } catch {
            shown = "(could not read the screen: \(RemoteControllerStore.describe(error)))"
        }
        return MCPToolResult(text: Self.header(session, hub: hub)
            + "\n\nIt needs a decision. Unless the user already told you the answer, ask them; then use remote_press_key.\n\n" + shown)
    }

    static func showsDialog(_ text: String, provider: AgentProvider?) -> Bool {
        let lines = RemoteMCPFormat.screenTail(text, lines: defaultScreenLines).components(separatedBy: "\n")
        let screen = TerminalScreen(lines: lines)
        guard provider != .codex else { return CodexScreen.showsDialog(screen) }
        return TerminalScreenMenu.parse(lines) != nil || ClaudePromptScreen.showsDialog(screen)
    }

    /// `nil`: karar cevaplanmış, beklemeye devam.
    private func report(_ outcome: RemoteTurnWait.Outcome, session: RemoteSessionInfo, hub: RemoteHubInfo) async -> MCPToolResult? {
        let header = Self.header(session, hub: hub)
        switch outcome {
        case .closed:
            return MCPToolResult(text: "\(Self.title(session)) on \(hub.name) was closed.")
        case .agentExited:
            return MCPToolResult(text: header + "\n\nThe agent exited; the terminal is a plain shell now.")
        case .needsDecision:
            return await openDialog(session, hub: hub)
        case .stopped:
            return MCPToolResult(text: header + "\n\n" + (await lastMessages(session, hub: hub)))
        case .notStarted:
            return MCPToolResult(text: header + "\n\nIt has not started working on the prompt; the screen may show why.\n\n"
                + (await screen(session, hub: hub)))
        }
    }

    /// Okuma başarısızsa bekleyişin sonucu yine döner: durum bilgisi asıl cevaptır.
    private func lastMessages(_ session: RemoteSessionInfo, hub: RemoteHubInfo) async -> String {
        do {
            switch try await controller.readTerminal(hubId: hub.id, sessionId: session.id) {
            case .transcript(let messages): return RemoteMCPFormat.transcript(messages, limit: Self.waitMessageLimit)
            case .screen(let text): return Self.screenSection(text)
            }
        } catch {
            return "(could not read the terminal: \(RemoteControllerStore.describe(error)))"
        }
    }

    private func screen(_ session: RemoteSessionInfo, hub: RemoteHubInfo) async -> String {
        do {
            return Self.screenSection(try await controller.readScreen(hubId: hub.id, sessionId: session.id))
        } catch {
            return "(could not read the screen: \(RemoteControllerStore.describe(error)))"
        }
    }

    private static func screenSection(_ text: String) -> String {
        let tail = RemoteMCPFormat.screenTail(text, lines: defaultScreenLines)
        return "Last screen lines:\n" + (tail.isEmpty ? "(screen is empty)" : tail)
    }

    private static func promptKey(_ hub: RemoteHubInfo, _ sessionId: String) -> String { "\(hub.id)|\(sessionId)" }

    static func waitSeconds(_ raw: Any?) -> Int {
        min(max((raw as? NSNumber)?.intValue ?? RemoteMCPTools.defaultWaitSeconds, 1), RemoteMCPTools.maxWaitSeconds)
    }
}

/// Bir terminale verilen prompt'un izi: hub'ın durumu "çalışıyor"a dönene kadar
/// görülen "bitti" bir önceki turundur.
struct RemotePromptMark {
    enum Baseline: Equatable {
        case newTerminal
        /// Prompt'tan önceki son etkinlik. Yalnız eşitliğe bakılır — hub'ın saatidir,
        /// bu Mac'inkiyle karşılaştırılmaz.
        case sent(lastActivityAt: Date?)
    }

    /// Ajanın çalışmaya başlaması için tanınan pay (yeni terminalde claude'un açılışı dahil).
    static let startGrace: Duration = .seconds(30)

    let startDeadline: ContinuousClock.Instant
    let baseline: Baseline

    init(at instant: ContinuousClock.Instant, baseline: Baseline) {
        startDeadline = instant + Self.startGrace
        self.baseline = baseline
    }

    /// Duran ajan prompt'a başlamış mı? Kısa tur, bekleyiş başlamadan bitmiş olabilir.
    func hasStarted(_ session: RemoteSessionInfo, state: AgentActivityState) -> Bool {
        switch baseline {
        case .newTerminal: state != .idle
        case .sent(let lastActivityAt): session.lastActivityAt != lastActivityAt
        }
    }
}

/// Bekleyişin saf hakemi: sıradaki gözlem bekleyişi bitiriyor mu?
struct RemoteTurnWait {
    enum Outcome: Equatable {
        /// Tur bitti, hata verdi ya da ajan zaten çalışmıyor.
        case stopped
        case needsDecision
        /// Verilen prompt'a başlamadı.
        case notStarted
        case agentExited
        case closed
    }

    /// Durum bu kadar sabit kalınca kesindir (bildirimlerin oturma payı, karar 145):
    /// Stop'tan sonra süren tur ve kendiliğinden onaylanan izin sonuç sayılmaz.
    static let settle: Duration = .milliseconds(1_500)

    /// Bu araçlarla verilmiş, başladığı henüz görülmemiş prompt; yoksa durum olduğu gibi okunur.
    let prompt: RemotePromptMark?
    private(set) var hasStarted = false
    private var resting: (state: AgentActivityState, since: ContinuousClock.Instant)?

    init(prompt: RemotePromptMark?) {
        self.prompt = prompt
    }

    @MainActor
    mutating func observe(_ session: RemoteSessionInfo?, at now: ContinuousClock.Instant) -> Outcome? {
        guard let session else { return .closed }
        guard session.provider != nil else { return .agentExited }
        let state = RemoteMCPToolbox.activity(session)
        guard state != .running else {
            hasStarted = true
            resting = nil
            return nil
        }
        if state == .awaitingDecision || prompt?.hasStarted(session, state: state) == true { hasStarted = true }
        if !hasStarted, let prompt, now < prompt.startDeadline { return nil }
        if resting?.state != state { resting = (state, now) }
        guard let since = resting?.since, now >= since + Self.settle else { return nil }
        if state == .awaitingDecision { return .needsDecision }
        return prompt != nil && !hasStarted ? .notStarted : .stopped
    }
}
