import Foundation
import LumiKit

/// Yan soru (karar 211): `/btw` Claude Code'da konuşmaya yazılmayan bir soru
/// panelidir; cevabı transkripte düşmediği için chat onu kendi panelinde,
/// oturumun bir kopyasına sorarak gösterir (`ClaudeSideQuestioning`). Claude
/// çalışırken de sorulur ve ana turu bölmez.
public extension TerminalChatStore {
    /// Yalnız Anthropic modelleriyle, Lumi'nin doğrudan açtığı oturumda:
    /// sarmalanmış launch (özel model kaydı) başka bir sunucuya konuşur.
    func canAskSideQuestions(_ id: TerminalID) -> Bool {
        sideQuestions != nil && canSwitchModel(id) && terminals.meta(for: id)?.claudeSessionID != nil
    }

    /// Bu taslak bir yan soru mu (gönderim listeyi oynatmaz).
    func isSideQuestion(_ draft: String, in id: TerminalID) -> Bool {
        TerminalChatSlashCommands.parse(draft)?.name == TerminalChatSlashCommands.sideQuestionName && canAskSideQuestions(id)
    }

    func openSideThread(_ id: TerminalID) {
        let thread = composer(for: id).sideThread
        thread.isOpen = true
        thread.focusRequest += 1
    }

    /// Sorular durur; `/btw` paneli kaldığı yerden açar.
    func closeSideThread(_ id: TerminalID) {
        composer(for: id).sideThread.isOpen = false
        focusComposer(id)
    }

    func clearSideThread(_ id: TerminalID) {
        composer(for: id).sideThread.exchanges.removeAll { $0.state != .asking }
    }

    func askSideQuestion(_ text: String, in id: TerminalID) async {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, canAskSideQuestions(id), let sideQuestions,
              let meta = terminals.meta(for: id), let sessionID = meta.claudeSessionID else { return }
        let thread = composer(for: id).sideThread
        let previous = thread.exchanges.compactMap { exchange in
            exchange.answer.map { ClaudeSideQuestionRequest.Exchange(question: exchange.question, answer: $0) }
        }
        let exchange = TerminalChatSideThread.Exchange(id: UUID(), question: question, state: .asking)
        thread.exchanges = Array((thread.exchanges + [exchange]).suffix(TerminalChatSideThread.limit))
        thread.draft = ""
        let request = ClaudeSideQuestionRequest(
            sessionID: sessionID,
            workingDirectory: meta.repoPath,
            configDirectory: meta.claudeConfigDir,
            modelID: sessions[id]?.modelID,
            effort: sessions[id]?.effort,
            previous: previous,
            question: question
        )
        let state: TerminalChatSideThread.Exchange.State
        do {
            state = .answered(try await sideQuestions.ask(request))
        } catch {
            state = .failed(error.localizedDescription)
        }
        guard let index = thread.exchanges.firstIndex(where: { $0.id == exchange.id }) else { return }
        thread.exchanges[index].state = state
    }
}
