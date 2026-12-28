import Foundation
import LumiKit

/// Composer'da yazmayı kolaylaştıranlar (karar 211): `@dosya` menüsü, ↑ / ↓ ile
/// önceki mesajlar ve dışarıdan (kod seçimi, yapıştırılan görsel) eklenen
/// referanslar.
public extension TerminalChatStore {
    // MARK: - @dosya

    /// Taslak ya da imleç değişti. Eski menü yeni sonuç gelene dek durur —
    /// her harfte açılıp kapanmaz.
    func updateMentions(_ id: TerminalID) {
        let composer = composer(for: id)
        composer.mentionTask?.cancel()
        guard let files, composerAvailability(id).acceptsInput, let repoPath = terminals.meta(for: id)?.repoPath,
              let query = TerminalChatFileMention.query(in: composer.draft, caret: composer.caret),
              query != composer.dismissedMention else {
            if composer.mentionMenu != nil { composer.mentionMenu = nil }
            return
        }
        composer.mentionTask = Task { [weak composer] in
            let paths = await files.search(query.text, in: repoPath)
            guard !Task.isCancelled, let composer else { return }
            composer.mentionMenu = paths.isEmpty ? nil : TerminalChatComposer.MentionMenu(query: query, paths: paths)
        }
    }

    func moveMentionSelection(by delta: Int, in id: TerminalID) {
        let composer = composer(for: id)
        guard let menu = composer.mentionMenu else { return }
        let count = menu.paths.count
        composer.mentionMenu?.selection = ((menu.selection + delta) % count + count) % count
    }

    func acceptMention(_ path: String, in id: TerminalID) {
        let composer = composer(for: id)
        guard let menu = composer.mentionMenu else { return }
        composer.mentionMenu = nil
        let completed = TerminalChatFileMention.complete(menu.query, with: path, in: composer.draft)
        composer.setDraft(completed.draft, caret: completed.caret)
        composer.requestFocus()
    }

    /// Esc: bu yazım için menü kapanır.
    func dismissMentions(_ id: TerminalID) {
        let composer = composer(for: id)
        composer.dismissedMention = composer.mentionMenu?.query
        composer.mentionMenu = nil
    }

    /// Kod seçimi (`Mention in Chat`) ya da `[Image #N]` taslağın sonuna eklenir.
    func insertReference(_ reference: String, into id: TerminalID) {
        let composer = composer(for: id)
        let needsSpace = composer.draft.last.map { !$0.isWhitespace } ?? false
        composer.setDraft(composer.draft + (needsSpace ? " " : "") + reference)
        composer.requestFocus()
    }

    // MARK: - Önceki mesajlar

    /// ↑: `true` = taslağa önceki mesaj yazıldı (tuş tüketildi).
    func showOlderPrompt(_ id: TerminalID) -> Bool {
        stepHistory(id, TerminalChatPromptHistory.older)
    }

    func showNewerPrompt(_ id: TerminalID) -> Bool {
        stepHistory(id, TerminalChatPromptHistory.newer)
    }

    private func stepHistory(_ id: TerminalID, _ step: (Int?, String, [String]) -> Int?) -> Bool {
        let composer = composer(for: id)
        let prompts = TerminalChatPromptHistory.prompts(in: sessions[id]?.rawEntries ?? [])
        guard let index = step(composer.historyIndex, composer.draft, prompts) else { return false }
        let text = prompts.indices.contains(index) ? prompts[index] : ""
        composer.historyDraft = text
        composer.setDraft(text)
        composer.historyIndex = text.isEmpty ? nil : index
        return true
    }
}
