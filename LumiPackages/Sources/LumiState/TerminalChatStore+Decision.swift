import Foundation
import LumiKit
import LumiWire

/// Claude'un sorduğu izin, plan onayı ve soruların chat'ten cevaplanması
/// (karar 211). Kartın içeriği hook'tan, seçenekleri ekrandaki menüden gelir;
/// cevap o menünün rakamı olarak PTY'ye yazılır.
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
        guard event.provider == .claude, terminals.meta(for: id) != nil else { return }
        let composer = composer(for: id)
        if event.isLead {
            if let mode = event.permissionMode, !composer.isSwitchingMode, composer.permissionMode != mode {
                composer.permissionMode = mode
            }
            if let window = event.contextWindowSize, composer.contextWindow != window { composer.contextWindow = window }
            switch event.kind {
            case .stop, .stopFailure, .userPromptSubmit, .sessionStart, .sessionEnd:
                composer.pendingDecisions = []
            default:
                break
            }
        }
        if let index = composer.pendingDecisions.firstIndex(where: { $0.isResolved(by: event) }) {
            composer.pendingDecisions.remove(at: index)
        }
        guard let decision = TerminalChatDecision.from(event),
              !composer.pendingDecisions.contains(where: { $0.id == decision.id }) else { return }
        composer.pendingDecisions.removeAll { decision.supersedes($0) }
        composer.pendingDecisions.append(decision)
        composer.isDecisionSettled = false
    }

    /// Kartı ekranla eşitler. Görünüm, karar beklenirken düzenli çağırır:
    /// menü hook'tan sonra çizilir ve ardışık izinler sinyali değiştirmez.
    func refreshDecision(_ id: TerminalID, now: Date = Date()) {
        let composer = composer(for: id)
        guard terminals.isAwaitingDecision(id) else {
            clearDecision(composer)
            return
        }
        // Metin isteyen seçeneğe yazılırken menünün etiketi harf harf değişir.
        guard !composer.isTypingAnswer else { return }
        let lines = screen(id)
        let menu = TerminalScreenMenu.parse(lines)
        // Buradan cevaplanan karar ekrandan kalktı: reddedilmişse kapanış
        // olayı gelmez ve sonraki izinle karışırdı.
        if composer.isAnswering, composer.decisionMenu != nil, composer.decisionMenu != menu, let answered = composer.decision {
            composer.pendingDecisions.removeAll { $0.id == answered.id }
        }
        let isBusy = TerminalChatDecision.isPromptBusy(on: lines)
        // Alt satırdaki mod yazısı yalnız prompt açıkken görünür.
        let isSettled = !isBusy && ClaudePermissionMode.onScreen(lines) != nil
        let decision = TerminalChatDecision.shown(on: lines, among: composer.pendingDecisions)
        if composer.isDecisionSettled != isSettled { composer.isDecisionSettled = isSettled }
        if composer.isTerminalPromptBusy != isBusy { composer.isTerminalPromptBusy = isBusy }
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

    private func clearDecision(_ composer: TerminalChatComposer) {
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
        guard !composer.isAnswering, terminals.isAwaitingDecision(id), let shown = composer.decisionMenu else { return }
        composer.notice = nil
        guard TerminalScreenMenu.parse(screen(id)) == shown else {
            refreshDecision(id)
            composer.notice = "Claude's question changed — check it and answer again."
            return
        }
        let feedback = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !option.takesText || !feedback.isEmpty else { return }
        beginAnswer(composer)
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

    /// Soru kartı: seçimler soru soru, TUI'nin tuşlarıyla yazılır.
    func answerQuestions(_ id: TerminalID) async {
        let composer = composer(for: id)
        guard !composer.isAnswering, terminals.isAwaitingDecision(id),
              let decision = composer.decision, case .questions(let questions) = decision.content else { return }
        refreshDecision(id)
        guard !composer.isTerminalPromptBusy, composer.decision == decision else { return }
        let draft = composer.questionDraft
        let groups = buildAskAnswerKeys(
            questions: questions.map {
                AskQuestionInput(
                    question: $0.question, header: $0.header, multiSelect: $0.multiSelect, optionLabels: $0.options.map(\.label)
                )
            },
            selections: questions.indices.map {
                AskSelection(indices: (draft.selections[$0] ?? []).sorted(), other: draft.texts[$0])
            }
        )
        guard !groups.isEmpty else { return }
        composer.notice = nil
        beginAnswer(composer)
        for (index, group) in groups.enumerated() {
            if index > 0 { try? await scheduler.sleep(Self.answerStep) }
            // Soru bu arada terminalden cevaplandıysa kalan tuşlar prompt'a düşerdi.
            guard terminals.isAwaitingDecision(id), composer.pendingDecisions.contains(where: { $0.id == decision.id }) else { return }
            composer.answeredAt = Date()
            switch group {
            case .raw(let keys): terminals.write(keys: keys, to: id)
            case .text(let text): terminals.paste(text, into: id)
            }
        }
    }

    /// Esc: soru cevaplanmadan kapanır, Claude durur.
    func dismissDecision(_ id: TerminalID) {
        let composer = composer(for: id)
        guard !composer.isAnswering, terminals.isAwaitingDecision(id), !composer.isDecisionSettled else { return }
        beginAnswer(composer)
        terminals.press(.esc, in: id)
    }

    private func beginAnswer(_ composer: TerminalChatComposer) {
        composer.isAnswering = true
        composer.answeredAt = Date()
    }
}
