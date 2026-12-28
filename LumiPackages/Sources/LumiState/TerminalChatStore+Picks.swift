import Foundation
import LumiKit

/// Composer'ın model / effort seçimleri (karar 214). Komut terminale yazılır ve
/// ajan yeni değeri birkaç yüz ms sonra bildirir: arada seçilen değer gösterilir.
/// Art arda basışlar (⇧↑ ⇧↑, kaydırıcı) tek komutta toplanır.
public extension TerminalChatStore {
    /// Son basıştan sonra komut yazılmadan önceki pay.
    nonisolated static let pickSettle: Duration = .milliseconds(450)
    private nonisolated static let confirmPoll: Duration = .milliseconds(250)
    /// Ajanın yeni değeri bildirmesi için en çok bu kadar yoklama (~5 sn).
    private nonisolated static let confirmAttempts = 20

    /// Çubuğun gösterdiği effort: seçilmiş olan, yoksa oturumunki.
    func shownEffortID(for id: TerminalID) -> String? {
        composer(for: id).pickedEffortID ?? modelState(for: id)?.currentEffortID
    }

    func shownModelID(for id: TerminalID) -> String? {
        composer(for: id).pickedModelID ?? modelState(for: id)?.currentModelID
    }

    func chooseEffort(_ optionID: String, in id: TerminalID) {
        let composer = composer(for: id)
        // Yazılmakta olan bir seçimin üstüne yenisi basılabilir.
        guard composer.effortTask != nil || modelState(for: id)?.isEnabled == true,
              shownEffortID(for: id) != optionID else { return }
        composer.pickedEffortID = optionID
        guard composer.effortTask == nil else { return }
        composer.effortTask = Task { [weak self, weak composer] in
            guard let self, let composer else { return }
            await settlePick(
                "effort", in: id,
                current: { composer.pickedEffortID },
                send: { await self.pickEffort($0, in: id) },
                isConfirmed: { self.modelState(for: id)?.currentEffortID == $0 }
            )
            composer.pickedEffortID = nil
            composer.effortTask = nil
        }
    }

    func chooseModel(_ optionID: String, in id: TerminalID) {
        let composer = composer(for: id)
        guard composer.modelTask != nil || modelState(for: id)?.isEnabled == true,
              shownModelID(for: id) != optionID else { return }
        composer.pickedModelID = optionID
        guard composer.modelTask == nil else { return }
        composer.modelTask = Task { [weak self, weak composer] in
            guard let self, let composer else { return }
            await settlePick(
                "model", in: id,
                current: { composer.pickedModelID },
                send: { await self.pickModel($0, in: id) },
                isConfirmed: { self.modelState(for: id)?.currentModelID == $0 }
            )
            composer.pickedModelID = nil
            composer.modelTask = nil
        }
    }

    /// ⇧↑ / ⇧↓: `true` = tuş tüketildi (uçta da).
    func stepEffort(by delta: Int, in id: TerminalID) -> Bool {
        guard let state = modelState(for: id), state.efforts.count > 1, !state.opensTerminal,
              state.isEnabled || composer(for: id).effortTask != nil,
              let current = shownEffortID(for: id),
              let index = state.efforts.firstIndex(where: { $0.id == current }) else { return false }
        let target = min(max(index + delta, 0), state.efforts.count - 1)
        if target != index { chooseEffort(state.efforts[target].id, in: id) }
        return true
    }

    /// Seçim durulunca gönderir, ajan bildirene kadar bekler; arada değişen
    /// seçim yeniden gönderilir. Komut yazılamadıysa (oturma payında ajan
    /// çalışmaya başladı, karar belirdi) seçim sessizce geri dönmez: nedeni yazılır.
    private func settlePick(
        _ setting: String, in id: TerminalID,
        current: @MainActor () -> String?, send: @MainActor (String) async -> Bool, isConfirmed: @MainActor (String) -> Bool
    ) async {
        var sent: String?
        while let target = current(), target != sent, !Task.isCancelled {
            try? await scheduler.sleep(Self.pickSettle)
            guard current() == target else { continue }
            let noticeBefore = composers[id]?.notice
            let isSent = await send(target)
            sent = target
            guard isSent else {
                notePickNotSent(setting, in: id, unless: noticeBefore)
                continue
            }
            for _ in 0..<Self.confirmAttempts where current() == target && !isConfirmed(target) {
                try? await scheduler.sleep(Self.confirmPoll)
            }
        }
    }

    /// Gönderim kendi nedenini yazdıysa (ajan terminalde değil, ekran beklenmedik) o
    /// kalır. Gönderim eski bildirimi silip neden yazmadan da dönebilir: boş kalan
    /// bildirim de "neden yazılmadı" demektir.
    internal func notePickNotSent(_ setting: String, in id: TerminalID, unless noticeBefore: String?) {
        guard let composer = composers[id], composer.notice == nil || composer.notice == noticeBefore else { return }
        composer.notice = "\(agentName(for: id)) wasn't ready, so the \(setting) wasn't changed — pick it again when it's idle."
    }
}
