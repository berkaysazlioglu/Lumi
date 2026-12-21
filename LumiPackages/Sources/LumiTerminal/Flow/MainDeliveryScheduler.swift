import Foundation

/// Bütün terminallerin io queue → MainActor teslimlerinin tek kapısı (karar 200).
///
/// Eskiden her teslim kendi `DispatchQueue.main.async` bloğuydu: ana kuyruk
/// bekleyen bütün blokları tek seferde boşaltır, yani aynı anda çıktı üreten N
/// terminal ana thread'i N feed'in TOPLAMI kadar kesintisiz tutuyor ve görünür
/// terminalin karesi, hiç bakılmayan terminallerin parse'ının arkasında
/// bekliyordu. Burada:
///
/// - **Dilim bütçesi.** Bir boşaltma turu `sliceBudget`'i aşınca kalan iş bir
///   sonraki runloop turuna bırakılır — arada olaylar işlenir, kare çizilir.
/// - **Öncelik.** Görünür terminalin şeridi (`Lane.isPriority`) önce boşalır.
///   Gizli şerit en fazla `maxDeferral` bekler; süre dolunca sırası gelir
///   (aç kalmaz, akış kontrolü ve stall gözetimi yanlış alarm vermez).
/// - **Sıra.** Bir terminalin BÜTÜN sıçramaları (batch, durum, başlık, kitty
///   kaydı, exit) aynı şeritten geçer; şerit FIFO'dur. Terminaller arası sıra
///   garanti edilmez — hiçbir tüketici ona dayanmaz (design/00 Ek A §A.1-7:
///   teslim sırası oturum başınadır).
final class MainDeliveryScheduler: @unchecked Sendable {
    typealias Work = @MainActor @Sendable () -> Void

    /// Bir terminalin teslim şeridi. Durumu yalnız zamanlayıcının kilidi
    /// altında okunur/yazılır.
    final class Lane: @unchecked Sendable {
        fileprivate var pending: [Work] = []
        fileprivate var isQueued = false
        fileprivate var queuedAt: TimeInterval = 0
        fileprivate var isPriority = false
    }

    static let shared = MainDeliveryScheduler()

    /// Frame bütçesinin (16 ms) yarısı: kalan yarı olaylara ve çizime kalır.
    static let defaultSliceBudget: TimeInterval = 0.008
    static let defaultMaxDeferral: TimeInterval = 0.25

    private let sliceBudget: TimeInterval
    private let maxDeferral: TimeInterval
    private let clock: any MonotonicClock
    /// İlk tetik: ana kuyruk (FIFO — tek başına gelen teslim eski davranışla
    /// aynı sırada iner).
    private let scheduleDrain: @Sendable (@escaping @Sendable () -> Void) -> Void
    /// Bütçe dolduktan sonraki devam: ana kuyruğa geri koymak aynı boşaltmanın
    /// içinde hemen koşardı; runloop bloğu olaylara ve çizime yer açar.
    private let scheduleContinuation: @Sendable (@escaping @Sendable () -> Void) -> Void

    private let lock = NSLock()
    private var ready: [Lane] = []
    private var isScheduled = false

    init(
        sliceBudget: TimeInterval = MainDeliveryScheduler.defaultSliceBudget,
        maxDeferral: TimeInterval = MainDeliveryScheduler.defaultMaxDeferral,
        clock: any MonotonicClock = SystemMonotonicClock(),
        scheduleDrain: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
            DispatchQueue.main.async(execute: work)
        },
        scheduleContinuation: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, work)
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    ) {
        self.sliceBudget = sliceBudget
        self.maxDeferral = maxDeferral
        self.clock = clock
        self.scheduleDrain = scheduleDrain
        self.scheduleContinuation = scheduleContinuation
    }

    /// Herhangi bir thread'den çağrılabilir.
    func post(_ work: @escaping Work, on lane: Lane) {
        lock.lock()
        lane.pending.append(work)
        if !lane.isQueued {
            lane.isQueued = true
            lane.queuedAt = clock.now
            ready.append(lane)
        }
        let needsSchedule = !isScheduled
        isScheduled = true
        lock.unlock()
        if needsSchedule {
            scheduleDrain { [self] in MainActor.assumeIsolated { drain() } }
        }
    }

    /// Görünür terminalin şeridi önce boşalır.
    func setPriority(_ isPriority: Bool, for lane: Lane) {
        lock.lock()
        lane.isPriority = isPriority
        lock.unlock()
    }

    /// Bir dilim: bütçe dolana ya da iş bitene dek teslim eder. Dilim en az bir
    /// işi koşturur (bütçesi sıfır bile olsa ilerleme garantilidir).
    @MainActor
    func drain() {
        let deadline = clock.now + sliceBudget
        while let work = nextWork() {
            work()
            guard clock.now >= deadline else { continue }
            lock.lock()
            let hasMore = !ready.isEmpty
            if !hasMore { isScheduled = false }
            lock.unlock()
            if hasMore {
                scheduleContinuation { [self] in MainActor.assumeIsolated { drain() } }
            }
            return
        }
    }

    /// Sıradaki iş; hiç yoksa zamanlama bayrağını indirir ve `nil` döner.
    private func nextWork() -> Work? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = nextLaneIndex() else {
            isScheduled = false
            return nil
        }
        let lane = ready[index]
        let work = lane.pending.removeFirst()
        if lane.pending.isEmpty {
            lane.isQueued = false
            ready.remove(at: index)
        }
        return work
    }

    /// Süresi dolmuş gizli şerit > görünür şerit > bekleyen ilk şerit.
    /// `ready` kuyruğa giriş sırasındadır: ilk eşleşen en eskisidir.
    private func nextLaneIndex() -> Int? {
        guard !ready.isEmpty else { return nil }
        let overdueBefore = clock.now - maxDeferral
        if let overdue = ready.firstIndex(where: { !$0.isPriority && $0.queuedAt <= overdueBefore }) {
            return overdue
        }
        return ready.firstIndex(where: \.isPriority) ?? 0
    }
}
