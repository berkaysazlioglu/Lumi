import Foundation
import LumiKit
import LumiWire

/// Codex'in izin menüsü, soruları ve plan onayı (karar 214). Menüler numaralıdır
/// ve rakam hemen işler; her rakamdan önce ekran yeniden okunur. Paralel
/// komutların izinleri üst üste yığılır, en son istenen önce sorulur.
extension TerminalChatStore {
    /// Tuşun ekrana yansıması için pay.
    nonisolated static let codexStep: Duration = .milliseconds(200)
    /// Turdan sonra bu kadar okumada plan menüsü çıkmadıysa çıkmayacaktır (~2 sn).
    private nonisolated static let planMenuReads = 5
    private nonisolated static let questionAttempts = 20

    /// Lider thread'in rollout yolu ve kararların kapanışı. Geçici thread'in
    /// (`/side`) yolu yoktur: sohbet ona geçmez.
    func noteCodexHook(_ event: AgentHookEvent, in composer: TerminalChatComposer) {
        guard event.isLead else { return }
        let id = event.terminalID
        if let threadID = event.sessionID, let path = event.transcriptPath,
           codexTranscriptPaths[id]?.threadID != threadID || codexTranscriptPaths[id]?.path != path {
            codexTranscriptPaths[id] = (threadID, path)
        }
        // `/clear`'dan sonra eski thread'e dönüldü (`/resume`): yeniden izlenir.
        if event.kind == .sessionStart || event.kind == .userPromptSubmit,
           event.sessionID != nil, sessions[id]?.clearedSessionID == event.sessionID {
            sessions[id]?.clearedSessionID = nil
        }
        switch event.kind {
        case .stop:
            composer.pendingDecisions = []
            setScreenMenuOpen(false, for: id)
            composer.planMenuReads = 0
            composer.awaitsPlanMenu = true
        case .interrupt, .userPromptSubmit, .sessionEnd:
            composer.pendingDecisions = []
            composer.awaitsPlanMenu = false
            setScreenMenuOpen(false, for: id)
        case .sessionStart where event.source != "compact":
            composer.pendingDecisions = []
        default:
            break
        }
    }

    func refreshCodexDecision(_ id: TerminalID, now: Date) {
        let composer = composer(for: id)
        guard followsDecision(id) else {
            clearDecision(composer)
            return
        }
        guard !composer.isTypingAnswer else { return }
        let screen = liveScreen(id)
        let line = CodexScreen.promptLine(in: screen)
        let menu = CodexScreen.menu(in: screen)
        let isAwaiting = isAwaitingAnswer(id)
        trackScreenMenu(line: line, isAwaiting: isAwaiting, in: id)
        let asyncQuestion = composer.pendingDecisions.last { !$0.isBlocking }
        let isLive = line != .blocked && line != .unknown
        if isAwaiting, !isLive, menu != nil || CodexScreen.question(in: screen) != nil || CodexScreen.showsDialog(screen) {
            composer.decisionWait.noteDialog()
        }
        let decision = isLive || !isAwaiting ? asyncQuestion : shownDecision(menu: menu, screen: screen, in: composer)
        // Soru ekranının seçenekleri de numaralıdır; kart onları sorudan çizer.
        let cardMenu = decision.map(\.isQuestion) == true ? nil : menu.flatMap { CodexScreen.isAnswerable($0) ? $0 : nil }
        // Hook'u yeni gelen onayın menüsü henüz çizilmemiş olabilir (`TerminalChatDecisionWait`).
        let isSettled = isLive && asyncQuestion == nil && composer.decisionWait.trustsPrompt(at: now)
        show(decision, menu: cardMenu, isSettled: isSettled, in: composer, now: now)
    }

    /// Hiçbir hook'un bildirmediği menü: plan onayı, tam erişim uyarısı, açılış.
    private func trackScreenMenu(line: TerminalPromptLine, isAwaiting: Bool, in id: TerminalID) {
        let composer = composer(for: id)
        if isAwaiting {
            setScreenMenuOpen(false, for: id)
        } else {
            readUnannouncedScreen(id, line: line)
        }
        guard composer.awaitsPlanMenu, !composer.isScreenMenuOpen else { return }
        composer.planMenuReads += 1
        if composer.planMenuReads >= Self.planMenuReads || line == .unknown { composer.awaitsPlanMenu = false }
    }

    /// Sohbetin üst satırlarında öteki komutlar da yazar: yalnız menünün kendi
    /// metnine bakılır.
    private func shownDecision(
        menu: TerminalScreenMenu?, screen: TerminalScreen, in composer: TerminalChatComposer
    ) -> TerminalChatDecision? {
        let blocking = composer.pendingDecisions.filter(\.isBlocking)
        if let question = CodexScreen.question(in: screen) {
            return blocking.last { $0.asks(question.title) } ?? blocking.last(where: \.isQuestion)
        }
        guard let menu else { return blocking.last }
        return TerminalChatDecision.shown(on: [menu.title, menu.context], among: blocking.filter { !$0.isQuestion })
    }

    /// Rakam menüyü hemen kapatır. Tam erişim uyarısında vazgeçilince izin
    /// ekranı geri gelir; o da kapatılır.
    func answerCodexMenu(_ option: TerminalScreenMenu.Option, in id: TerminalID) async {
        let composer = composer(for: id)
        let isAwaiting = isAwaitingAnswer(id)
        // Görünüm bu arada kartı ekrandaki YENİ menüye çevirebilir.
        let answered = composer.decisionMenu
        let isPicked = terminals.write(keys: String(option.number), to: id)
        // Tam erişim onayının arkasından izin ekranı da kapatılır: rakam son adım değildir.
        guard await isAnswerStepWritten(id, isLast: composer.pendingPermission == nil) else {
            // Uyarı gitti ama kimin kapattığı bilinmiyor: seçilmiş gibi gösterilmez.
            if CodexScreen.menu(in: liveScreen(id)) != answered { composer.pendingPermission = nil }
            return
        }
        guard isPicked, !isAwaiting else { return }
        composer.awaitsPlanMenu = false
        _ = await waitForLiveScreen(id) { CodexScreen.menu(in: $0) == answered ? nil : true }
        if composer.pendingPermission != nil {
            await closeCodexMenus(id)
            confirmPendingPermission(id, accepted: option.number == 1)
        }
        refreshDecision(id)
    }

    // MARK: - Sorular

    func answerCodexQuestions(_ questions: [ChatPromptQuestion], of decision: TerminalChatDecision, in id: TerminalID) async {
        let composer = composer(for: id)
        let answers = selections(for: questions, in: composer.questionDraft)
        guard answers.contains(where: \.isAnswered) else { return }
        composer.notice = nil
        guard decision.isBlocking else {
            await replyToAsyncQuestions(questions, answers: answers, of: decision, in: id)
            return
        }
        beginAnswer(composer)
        composer.isTypingAnswer = true
        let isDone = await composer.lane.run {
            guard await isAnsweringAgent(id) else { return false }
            return await type(answers, to: questions, of: decision, in: id)
        }
        composer.isTypingAnswer = false
        composer.isAnswering = isDone
        refreshDecision(id)
        if !isDone { composer.notice = composer.notice ?? "Codex's question changed — finish answering in the terminal." }
    }

    /// Her sorunun ekranı görülmeden tuş basılmaz.
    private func type(
        _ answers: [AskSelection], to questions: [ChatPromptQuestion], of decision: TerminalChatDecision, in id: TerminalID
    ) async -> Bool {
        let composer = composer(for: id)
        guard beginHubAnswer(to: decision, in: id) else { return false }
        let hasUnanswered = answers.contains { !$0.isAnswered }
        for (index, question) in questions.enumerated() {
            let isLast = index == questions.count - 1
            guard await waitForQuestion(index + 1, question.question, in: id) else { return false }
            let groups = codexAnswerKeys(for: question.asKeyInput, answers[index], isLast: isLast)
            for (step, group) in groups.enumerated() {
                if step > 0 { try? await scheduler.sleep(Self.codexStep) }
                guard CodexScreen.question(in: liveScreen(id))?.index == index + 1 else { return false }
                let isTyped = write(group, to: id)
                let isEnd = isLast && step == groups.count - 1 && !hasUnanswered
                guard await isAnswerStepWritten(id, of: decision, isLast: isEnd), isTyped else { return false }
                composer.answeredAt = currentDate()
            }
        }
        guard hasUnanswered else { return true }
        guard await waitForLiveScreen(id, { CodexScreen.asksToSubmitUnanswered($0) ? true : nil }) != nil else { return false }
        let isSubmitted = terminals.press(.enter, in: id)
        return await isAnswerStepWritten(id, of: decision, isLast: true) && isSubmitted
    }

    private func waitForQuestion(_ number: Int, _ text: String, in id: TerminalID) async -> Bool {
        let isShown = await waitForLiveScreen(id, attempts: Self.questionAttempts) { screen -> Bool? in
            guard let shown = CodexScreen.question(in: screen), shown.index == number, !shown.isTypingNote,
                  TerminalPromptLine.draft(text, isComplete: true).contains(shown.title) else { return nil }
            return true
        }
        return isShown == true
    }

    /// Engellemeyen soru: cevap, soruyu alıntılayan düz bir mesajdır.
    private func replyToAsyncQuestions(
        _ questions: [ChatPromptQuestion], answers: [AskSelection], of decision: TerminalChatDecision, in id: TerminalID
    ) async {
        let composer = composer(for: id)
        let blocks = zip(questions, answers).compactMap { question, answer -> String? in
            let text = answer.other?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let picked = answer.indices.compactMap { question.options.indices.contains($0) ? question.options[$0].label : nil }
            let reply = (picked + (text.isEmpty ? [] : [text])).joined(separator: ", ")
            return reply.isEmpty ? nil : "> \(question.question)\n\n\(reply)"
        }
        composer.pendingDecisions.removeAll { $0.id == decision.id }
        refreshDecision(id)
        if await deliverMessage(text: blocks.joined(separator: "\n\n"), attachments: [], to: id) { return }
        composer.pendingDecisions.append(decision)
        refreshDecision(id)
    }
}

private extension TerminalChatDecision {
    var isQuestion: Bool {
        if case .questions = content { return true }
        return false
    }

    /// Ekrandaki başlık dar kartta kırpılmış olabilir.
    func asks(_ title: String) -> Bool {
        guard case .questions(let questions) = content, !title.isEmpty else { return false }
        return questions.contains { TerminalPromptLine.draft($0.question, isComplete: true).contains(title) }
    }
}
