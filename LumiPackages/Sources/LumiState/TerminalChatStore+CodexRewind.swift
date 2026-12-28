import Foundation
import LumiKit

/// Codex'te konuşmayı bir mesajdan öncesine sarmak (karar 214). TUI'nin yolu:
/// boş kutuda Esc, Esc, sonra ← ile eski mesajlara gidilir, Enter geri sarar ve
/// mesajı kutuya yazar. İki Esc'in arasında ekranın ilkini tanıdığı görülür.
extension TerminalChatStore {
    private nonisolated static let previousPrompt = "\u{1B}[D"
    /// Dar kartta uzun mesajın yalnız başı görünür.
    private nonisolated static let recognizablePrefix = 60

    func beginCodexRewind(to entryID: String, prompt: String, later: [String], in id: TerminalID) async {
        let composer = composer(for: id)
        guard await isAgentReady(id, "nothing was changed"), await preparePromptLine(id) else { return }
        guard await browsePrompts(id), await selectPrompt(prompt, later: later, in: id), isOpen(id) else {
            await closeCodexBrowsing(id)
            composer.notice = "This message couldn't be found in Codex's transcript."
            return
        }
        composer.rewind = TerminalChatComposer.Rewind(
            entryID: entryID, prompt: prompt, menu: Self.codexRewindMenu, detail: "File changes are unchanged."
        )
    }

    /// Codex tek seçenek sunar; kart Claude'unkiyle aynıdır.
    private static let codexRewindMenu = TerminalScreenMenu(
        title: "Rewind", options: [.init(number: 1, label: "Restore conversation")]
    )

    private func browsePrompts(_ id: TerminalID) async -> Bool {
        guard canWrite(id), terminals.press(.esc, in: id),
              await waitForLiveScreen(id, attempts: 10, { CodexScreen.isRewindArmed($0) ? true : nil }) != nil,
              canWrite(id), terminals.press(.esc, in: id) else { return false }
        return await waitForLiveScreen(id, { CodexScreen.selectedPrompt(in: $0) }) != nil
    }

    /// Aynı metin birden çok kez gönderilmiş olabilir: daha yeni kopyalar atlanır.
    private func selectPrompt(_ prompt: String, later: [String], in id: TerminalID) async -> Bool {
        var newerCopies = later.filter { TerminalPromptLine.draft($0, isComplete: true).holds(prompt) }.count
        for _ in 0..<Self.rewindLimit {
            let screen = liveScreen(id)
            guard isOpen(id), let selected = CodexScreen.selectedPrompt(in: screen) else { return false }
            if Self.isSamePrompt(selected, prompt) {
                if newerCopies == 0 { return true }
                newerCopies -= 1
            }
            // En eski mesajda ← ekranı değiştirmez.
            guard terminals.write(keys: Self.previousPrompt, to: id),
                  await waitForLiveScreen(id, attempts: 5, { $0 == screen ? nil : true }) != nil else { return false }
        }
        return false
    }

    static func isSamePrompt(_ shown: String, _ prompt: String) -> Bool {
        let text = shown.replacingOccurrences(of: #"\[Image #\d+\]"#, with: "", options: .regularExpression)
        let line = TerminalPromptLine.draft(prompt, isComplete: true)
        return line.holds(text) || (text.count >= recognizablePrefix && line.contains(text))
    }

    /// Enter'dan hemen önce işaretin hâlâ o mesajda olduğu görülür.
    func applyCodexRewind(_ rewind: TerminalChatComposer.Rewind, in id: TerminalID) async {
        guard let selected = CodexScreen.selectedPrompt(in: liveScreen(id)), Self.isSamePrompt(selected, rewind.prompt),
              terminals.press(.enter, in: id),
              await waitForLiveScreen(id, { CodexScreen.composer(isVisibleIn: $0) && !CodexScreen.isBrowsingPrompts($0) ? true : nil }) != nil else {
            await closeCodexBrowsing(id)
            composer(for: id).notice = "Codex's transcript changed — try again."
            return
        }
        // Mesaj kutuya yazılır; chat'in taslağında durduğu için oradan silinir.
        _ = await waitForLiveScreen(id, attempts: 10) { [weak self] _ in self?.promptLine(id).draft }
        _ = await emptyPromptLine(id)
        await dropEntries(from: rewind.entryID, in: id)
    }

    func closeCodexBrowsing(_ id: TerminalID) async {
        let screen = liveScreen(id)
        guard CodexScreen.isBrowsingPrompts(screen) else { return }
        terminals.press(.esc, in: id)
        _ = await waitForLiveScreen(id, attempts: 10) { CodexScreen.isBrowsingPrompts($0) ? nil : true }
    }
}
