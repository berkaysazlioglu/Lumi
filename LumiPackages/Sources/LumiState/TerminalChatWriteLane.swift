import Foundation

/// Bir terminale yazan akışların sırası (karar 214). Gönderim (temizle →
/// yapıştır → bekle → Enter), menü cevabı, seçici ve geri sarma çok adımlıdır;
/// iç içe geçerse bir akışın Enter'ı ötekinin metnini gönderirdi. Sıradaki akış
/// öncekinin bitmesini bekler, geliş sırası korunur.
@MainActor
final class TerminalChatWriteLane {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var isBusy = false

    func run<Result>(_ body: () async -> Result) async -> Result {
        await enter()
        defer { leave() }
        return await body()
    }

    /// Sıra boşsa tek adımlık yazımı hemen yapar; doluysa `false`.
    func runIfFree(_ body: () -> Void) -> Bool {
        guard !isBusy else { return false }
        body()
        return true
    }

    private func enter() async {
        guard isBusy else {
            isBusy = true
            return
        }
        // Sıra devredilir: `isBusy` düşmez, araya başka akış giremez.
        await withCheckedContinuation { waiters.append($0) }
    }

    private func leave() {
        guard !waiters.isEmpty else {
            isBusy = false
            return
        }
        waiters.removeFirst().resume()
    }
}
