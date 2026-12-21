import Foundation

/// Anahtar başına "uçuşta ise atla, bitince bir kez daha" yenileme koalesansı
/// (karar 28). FSEvents üreticisi (~4 event/sn) yavaş bir tüketiciden (tam
/// file-tree taraması) hızlıysa kuyruk şişmez: uçuş sırasında gelen N istek
/// tek bir follow-up taramaya çöker, böylece ağaç daima son duruma yakınsar.
///
/// **Alt sınır (karar 199).** Aynı anahtarın iki koşusu arasında en az
/// `minimumInterval` geçer: ilk istek hemen koşar (ön kenar), ardından gelenler
/// aralık dolana dek bekleyip TEK koşuya çöker. Eskiden koşular arka arkaya
/// diziliyordu — bir ajan dosya yazdıkça her 0,5 sn'de tam tarama + git taburu
/// + SwiftUI yeniden çizimi. `expedite` bekleyeni hemen koşturur (panel
/// görünür oldu).
@MainActor
public final class KeyedRefreshCoalescer {
    public typealias Perform = @MainActor (String) async -> Void

    private let perform: Perform
    private let minimumInterval: @MainActor (String) -> Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @MainActor () -> ContinuousClock.Instant
    private var inFlight: Set<String> = []
    private var pending: Set<String> = []
    private var lastStart: [String: ContinuousClock.Instant] = [:]
    private var waiters: [String: Task<Void, Never>] = [:]

    public init(
        minimumInterval: @escaping @MainActor (String) -> Duration = { _ in .zero },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now },
        perform: @escaping Perform
    ) {
        self.perform = perform
        self.minimumInterval = minimumInterval
        self.sleep = sleep
        self.now = now
    }

    public func request(_ key: String) {
        if inFlight.contains(key) {
            pending.insert(key)
            return
        }
        inFlight.insert(key)
        Task { @MainActor [weak self] in
            await self?.drain(key)
        }
    }

    public func isInFlight(_ key: String) -> Bool {
        inFlight.contains(key)
    }

    /// Aralık beklemesindeki koşuyu hemen başlatır; bekleyen yoksa etkisizdir.
    public func expedite(_ key: String) {
        waiters[key]?.cancel()
    }

    /// Anahtarın zaman damgası — artık izlenmeyen anahtar bellekte kalmasın.
    public func forget(_ key: String) {
        lastStart.removeValue(forKey: key)
    }

    private func drain(_ key: String) async {
        repeat {
            await waitForInterval(key)
            // Bekleme sırasında gelen istekleri bu koşu karşılar.
            pending.remove(key)
            lastStart[key] = now()
            await perform(key)
        } while pending.remove(key) != nil
        inFlight.remove(key)
    }

    private func waitForInterval(_ key: String) async {
        guard let last = lastStart[key] else { return }
        let remaining = minimumInterval(key) - (now() - last)
        guard remaining > .zero else { return }
        let sleep = self.sleep
        let waiter = Task { _ = try? await sleep(remaining) }
        waiters[key] = waiter
        await waiter.value
        waiters[key] = nil
    }
}
