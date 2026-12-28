import Foundation
import LumiKit
import LumiWire

/// Ajanın sorduğu izin, plan onayı ve soruların chat'ten cevaplanması (karar
/// 211; Codex'in ekranı `+CodexDecision`'da). Kartın içeriği hook'tan,
/// seçenekleri ekrandaki menüden gelir; cevap o menünün rakamı olarak PTY'ye
/// yazılır.
///
/// Güvenlik: rakam yazılmadan hemen önce ekran yeniden okunur. Menü (sorusu ve
/// açıklamasıyla birlikte) kartın gösterdiğiyle aynı değilse yazılmaz —
/// kullanıcı görmediği bir izni onaylamış olmasın.
public extension TerminalChatStore {
    /// Menü satırının metin alanına dönüşmesi / sorunun ilerlemesi için pay.
    nonisolated static let answerStep: Duration = .milliseconds(350)
    /// Cevap bu sürede ekranı değiştirmediyse kart yeniden açılır.
    nonisolated static let answerTimeout: TimeInterval = 5

    /// Hook olayları (izin isteği, izin modu, context penceresi). Chat kapalı
    /// olsa da işlenir: açıldığında bekleyen karar bilinir.
    func noteHook(_ event: AgentHookEvent) {
        let id = event.terminalID
        // Codex'in geçici thread'i (`/side`) aynı terminalde koşar ama bu sohbet değildir.
        guard terminals.meta(for: id) != nil, !(event.provider == .codex && event.isLead && event.isTranscriptPathNull) else { return }
        let composer = composer(for: id)
        switch event.provider {
        case .claude: noteClaudeHook(event, in: composer)
        case .codex: noteCodexHook(event, in: composer)
        }
        if let index = composer.pendingDecisions.firstIndex(where: { $0.isResolved(by: event) }) {
            composer.pendingDecisions.remove(at: index)
        }
        defer { pendingDecisionsChanged(id) }
        guard let decision = TerminalChatDecision.from(event),
              !composer.pendingDecisions.contains(where: { $0.id == decision.id }) else { return }
        composer.pendingDecisions.removeAll { decision.supersedes($0) }
        composer.pendingDecisions.append(decision)
        composer.isDecisionSettled = false
    }

    private func noteClaudeHook(_ event: AgentHookEvent, in composer: TerminalChatComposer) {
        guard event.isLead else { return }
        if let mode = event.permissionMode, !composer.isSwitchingMode, composer.permissionMode != mode {
            composer.permissionMode = mode
        }
        if let window = event.contextWindowSize, composer.contextWindow != window { composer.contextWindow = window }
        switch event.kind {
        case .stop, .stopFailure, .userPromptSubmit, .sessionStart, .sessionEnd: composer.pendingDecisions = []
        default: break
        }
    }

    /// Kartı ekranla eşitler. Görünüm, karar beklenirken düzenli çağırır:
    /// menü hook'tan sonra çizilir ve ardışık izinler sinyali değiştirmez.
    func refreshDecision(_ id: TerminalID, now: Date = Date()) {
        let composer = composer(for: id)
        guard provider(of: id) != .codex else {
            refreshCodexDecision(id, now: now)
            return
        }
        guard isAwaitingAnswer(id) else {
            clearDecision(composer)
            if followsDecision(id) { readUnannouncedScreen(id, line: promptLine(id)) }
            return
        }
        setScreenMenuOpen(false, for: id)
        // Metin isteyen seçeneğe yazılırken menünün etiketi harf harf değişir.
        guard !composer.isTypingAnswer else { return }
        let lines = screen(id)
        let menu = TerminalScreenMenu.parse(lines)
        // Buradan cevaplanan karar ekrandan kalktı: reddedilmişse kapanış
        // olayı gelmez ve sonraki izinle karışırdı.
        if composer.isAnswering, composer.decisionMenu != nil, composer.decisionMenu != menu, let answered = composer.decision {
            composer.pendingDecisions.removeAll { $0.id == answered.id }
            pendingDecisionsChanged(id)
        }
        let isBusy = TerminalChatDecision.isPromptBusy(on: lines)
        // Alt satırdaki mod yazısı yalnız prompt açıkken görünür.
        let isSettled = !isBusy && ClaudePermissionMode.onScreen(lines) != nil && promptLine(id) != .blocked
        if composer.isTerminalPromptBusy != isBusy { composer.isTerminalPromptBusy = isBusy }
        // Üstteki sohbet satırlarında öteki isteklerin adı da yazar.
        let dialog = menu.map { [$0.title, $0.context] } ?? lines
        show(TerminalChatDecision.shown(on: dialog, among: composer.pendingDecisions), menu: menu, isSettled: isSettled, in: composer, now: now)
    }

    internal func show(
        _ decision: TerminalChatDecision?, menu: TerminalScreenMenu?, isSettled: Bool, in composer: TerminalChatComposer, now: Date
    ) {
        if composer.isDecisionSettled != isSettled { composer.isDecisionSettled = isSettled }
        if composer.decision != decision {
            composer.decision = decision
            composer.questionDraft = PromptDraft()
            composer.isAnswering = false
        }
        if composer.decisionMenu != menu {
            composer.decisionMenu = menu
            composer.isAnswering = false
        }
        if composer.isAnswering, let answeredAt = composer.answeredAt,
           now.timeIntervalSince(answeredAt) > Self.answerTimeout {
            composer.isAnswering = false
        }
    }

    /// Karar kartı ekrandan izleniyor mu; görünüm bu sürece `refreshDecision`'ı
    /// düzenli çağırır. Codex'in plan menüsünü hiçbir sinyal bildirmez.
    func followsDecision(_ id: TerminalID) -> Bool {
        let composer = composer(for: id)
        return isAwaitingAnswer(id) || composer.awaitsPlanMenu || composer.isScreenMenuOpen || composer.watchesScreen
    }

    internal func clearDecision(_ composer: TerminalChatComposer) {
        if composer.decision != nil { composer.decision = nil }
        if composer.decisionMenu != nil { composer.decisionMenu = nil }
        if composer.isDecisionSettled { composer.isDecisionSettled = false }
        if composer.isTerminalPromptBusy { composer.isTerminalPromptBusy = false }
        if composer.isAnswering { composer.isAnswering = false }
    }

    /// İzin / plan kartının seçeneği. `text`: metin isteyen seçenekte (`Tell
    /// Claude what to change`) yazılan geri bildirim.
    func answer(_ option: TerminalScreenMenu.Option, text: String = "", in id: TerminalID) async {
        let composer = composer(for: id)
        guard !composer.isAnswering, isDecisionOpen(id), let shown = composer.decisionMenu else { return }
        let feedback = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !option.takesText || !feedback.isEmpty else { return }
        composer.notice = nil
        beginAnswer(composer)
        await composer.lane.run {
            guard await isAnsweringAgent(id) else { return }
            guard isDecisionOpen(id), currentMenu(id) == shown else {
                composer.isAnswering = false
                refreshDecision(id)
                composer.notice = "\(agentName(for: id))'s question changed — check it and answer again."
                return
            }
            await write(option, feedback: feedback, to: id)
        }
    }

    /// Ajan çöktüyse rakam shell'e yazılırdı.
    internal func isAnsweringAgent(_ id: TerminalID) async -> Bool {
        guard await terminals.isAgentInForeground(id, provider: provider(of: id) ?? .claude) == false else { return true }
        let composer = composer(for: id)
        composer.isAnswering = false
        composer.notice = "\(agentName(for: id)) isn't running in this terminal — the answer wasn't sent."
        return false
    }

    private func write(_ option: TerminalScreenMenu.Option, feedback: String, to id: TerminalID) async {
        let composer = composer(for: id)
        // Codex'in ret satırı kendi hook'unu (`Interrupt`) doğurur; rakamı yazılır.
        guard provider(of: id) != .codex else {
            await answerCodexMenu(option, in: id)
            return
        }
        // `No` Claude'u durdurur ama hiçbir hook doğurmaz; sohbet "çalışıyor"da
        // kalırdı. Esc aynı reddir ve kesme çıkarımı (karar 104) turu kapatır.
        guard !option.isRejection else {
            terminals.press(.esc, in: id)
            return
        }
        composer.isTypingAnswer = option.takesText
        defer { composer.isTypingAnswer = false }
        guard terminals.write(keys: String(option.number), to: id), option.takesText else { return }
        try? await scheduler.sleep(Self.answerStep)
        guard terminals.paste(feedback, into: id) else { return }
        try? await scheduler.sleep(Self.answerStep)
        terminals.press(.enter, in: id)
    }

    private func currentMenu(_ id: TerminalID) -> TerminalScreenMenu? {
        provider(of: id) == .codex ? CodexScreen.menu(in: liveScreen(id)) : TerminalScreenMenu.parse(screen(id))
    }

    private func isDecisionOpen(_ id: TerminalID) -> Bool {
        isAwaitingAnswer(id) || composer(for: id).isScreenMenuOpen
    }

    /// Soru kartı: seçimler soru soru, TUI'nin tuşlarıyla yazılır.
    func answerQuestions(_ id: TerminalID) async {
        let composer = composer(for: id)
        guard !composer.isAnswering, isAwaitingAnswer(id),
              let decision = composer.decision, case .questions(let questions) = decision.content else { return }
        guard provider(of: id) != .codex else {
            await answerCodexQuestions(questions, of: decision, in: id)
            return
        }
        refreshDecision(id)
        guard !composer.isTerminalPromptBusy, composer.decision == decision else { return }
        let groups = buildAskAnswerKeys(
            questions: questions.map(\.asKeyInput), selections: selections(for: questions, in: composer.questionDraft)
        )
        guard !groups.isEmpty else { return }
        composer.notice = nil
        beginAnswer(composer)
        await composer.lane.run {
            guard await isAnsweringAgent(id) else { return }
            await write(groups, answering: decision, in: id)
        }
    }

    internal func selections(for questions: [ChatPromptQuestion], in draft: PromptDraft) -> [AskSelection] {
        questions.indices.map { AskSelection(indices: (draft.selections[$0] ?? []).sorted(), other: draft.texts[$0]) }
    }

    private func write(_ groups: [KeyGroup], answering decision: TerminalChatDecision, in id: TerminalID) async {
        let composer = composer(for: id)
        for (index, group) in groups.enumerated() {
            if index > 0 { try? await scheduler.sleep(Self.answerStep) }
            // Soru bu arada terminalden cevaplandıysa kalan tuşlar prompt'a düşerdi.
            guard isAwaitingAnswer(id), composer.pendingDecisions.contains(where: { $0.id == decision.id }) else { return }
            composer.answeredAt = Date()
            write(group, to: id)
        }
    }

    @discardableResult
    internal func write(_ group: KeyGroup, to id: TerminalID) -> Bool {
        switch group {
        case .raw(let keys): terminals.write(keys: keys, to: id)
        case .text(let text): terminals.paste(TerminalChatOutgoingText.prepared(text, for: nil), into: id)
        }
    }

    /// Esc: soru cevaplanmadan kapanır, ajan durur. Engellemeyen soruda yalnız
    /// kart kapanır; ajan zaten çalışmayı sürdürüyor.
    func dismissDecision(_ id: TerminalID) {
        let composer = composer(for: id)
        guard !composer.isAnswering, isAwaitingAnswer(id), !composer.isDecisionSettled else { return }
        if let decision = composer.decision, !decision.isBlocking {
            composer.pendingDecisions.removeAll { $0.id == decision.id }
            refreshDecision(id)
            return
        }
        // Ekran ilerlediyse Esc boş kutuya düşerdi.
        guard promptLine(id) == .blocked || promptLine(id) == .unknown else {
            refreshDecision(id)
            return
        }
        beginAnswer(composer)
        terminals.press(.esc, in: id)
    }

    internal func beginAnswer(_ composer: TerminalChatComposer) {
        composer.isAnswering = true
        composer.answeredAt = Date()
    }
}

extension ChatPromptQuestion {
    var asKeyInput: AskQuestionInput {
        AskQuestionInput(question: question, header: header, multiSelect: multiSelect, optionLabels: options.map(\.label))
    }
}
