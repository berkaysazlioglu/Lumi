import Foundation
import LumiKit

/// Hiçbir hook'un bildirmediği ekranlar (karar 214): klasör onayı, `Hooks need
/// review`, terminalde açık kalmış `/model`, Codex'in plan menüsü. Klavye mesaj
/// kutusunda değilken yazılan Enter o ekranı cevaplardı; chat yazmayı durdurur
/// ve kullanıcıyı kartla terminale yollar.
extension TerminalChatStore {
    /// Ajan bu kadar okumada çizilmediyse izleme bırakılır (~60 sn).
    private nonisolated static let watchReads = 150

    /// Kullanıcıdan cevap bekleniyor mu: terminalin bayrağı ya da hâlâ açık karar.
    func isAwaitingAnswer(_ id: TerminalID) -> Bool {
        terminals.isAwaitingDecision(id) || composers[id]?.holdsDecision == true
    }

    /// Terminalin "karar bekliyor" bayrağı kalktı. Hook ayrı bir kanaldan akar ve
    /// geç kalabilir: bekleyiş buradan da başlar ve önceki kararın "kapandı"
    /// bilgisi yenisine taşınmaz. Hook önce geldiyse bekleyiş onunla başlamıştır.
    func decisionRequested(_ id: TerminalID) {
        guard terminals.meta(for: id) != nil else { return }
        let composer = composer(for: id)
        guard !composer.holdsDecision else { return }
        composer.decisionWait.begin(at: currentDate())
        if composer.isDecisionSettled { composer.isDecisionSettled = false }
    }

    /// Klavye kutuda değil ve ekrandaki bir şey cevap bekliyor.
    func showsDialog(_ id: TerminalID) -> Bool {
        guard promptLine(id) == .blocked else { return false }
        let screen = liveScreen(id)
        return provider(of: id) == .codex ? CodexScreen.showsDialog(screen) : ClaudePromptScreen.showsDialog(screen)
    }

    /// Klavye kutuda görülene dek görünüm ekranı düzenli okutur.
    func watchScreen(_ id: TerminalID) {
        guard screens != nil else { return }
        let composer = composer(for: id)
        composer.screenReads = 0
        if !composer.watchesScreen { composer.watchesScreen = true }
    }

    /// Ekranın kartı açılır / kapanır; kapanınca bekleyen kuyruk yürür.
    func setScreenMenuOpen(_ isOpen: Bool, for id: TerminalID) {
        let composer = composer(for: id)
        guard composer.isScreenMenuOpen != isOpen else { return }
        composer.isScreenMenuOpen = isOpen
        if !isOpen { decisionClosed(id) }
    }

    /// Karar beklenmiyorken bir okuma. Ajan henüz çizilmediyse (açılış) kart
    /// gösterilmez, izlemeye devam edilir.
    func readUnannouncedScreen(_ id: TerminalID, line: TerminalPromptLine) {
        let composer = composer(for: id)
        setScreenMenuOpen(line == .blocked && showsDialog(id), for: id)
        composer.screenReads += 1
        if line != .blocked || composer.screenReads >= Self.watchReads, composer.watchesScreen { composer.watchesScreen = false }
    }

    /// Hook'un açtığı kararlar değişti.
    func pendingDecisionsChanged(_ id: TerminalID) {
        let composer = composer(for: id)
        let holds = composer.pendingDecisions.contains(where: \.isBlocking)
        guard composer.holdsDecision != holds else { return }
        composer.holdsDecision = holds
        if !holds { advanceQueue(id) }
    }

    /// Tur bitti: reddedilen izin hook doğurmaz, kararı kalmış olabilir.
    func forgetDecisionsAfterTurn(_ id: TerminalID) {
        guard let composer = composers[id], !composer.pendingDecisions.isEmpty, !terminals.isAwaitingDecision(id) else { return }
        composer.pendingDecisions.removeAll(where: \.isBlocking)
        pendingDecisionsChanged(id)
    }
}
