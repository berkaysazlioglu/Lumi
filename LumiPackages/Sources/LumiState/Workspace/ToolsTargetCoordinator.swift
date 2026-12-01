import Foundation

/// Sağ panel hedefinin (karar 136, `NavigationStore.toolsRepoPath`) izleme +
/// yükleme köprüsü.
///
/// Üç sorunu kapatır:
/// - **Ara hedefler.** All Terminals / Custom View'da terminaller arasında hızlı
///   gezinmek (⌃Tab, ok, tık) her ara checkout için dosya ağacı taraması +
///   git/Plastic yüklemesi başlatıyordu. Terminal yüzeylerindeki değişimler
///   `settleDelay` penceresinde birleşir; yalnız son hedef yüklenir. Repo
///   route'u (tab'lı checkout) beklemez — davranışı değişmedi.
/// - **Sızan önbellek.** Açık tab'ı olmayan checkout'un önbelleği (dosya ağacı,
///   git, Plastic, Agent History) yalnız tab kapanınca boşalıyordu; tab'sız
///   checkout'larda hiç boşalmıyordu. Hedef başka bir checkout'a geçince önceki
///   hedef açık tab değilse bırakılır (`Operations.release`).
/// - **Sızan izleyici.** Her değişim kendi `Task`'inde `unwatch → watch`
///   koşuyordu; iki geçiş iç içe geçince ara checkout'un `watch`'u kendi
///   `unwatch`'undan SONRA koşup izleyiciyi kalıcı açık bırakıyordu. Geçişler
///   tek zincirde sıralanır.
///
/// Yükleme zinciri beklemez (ayrı `Task`): uzun bir git yüklemesi bir sonraki
/// hedefin izlenmesini geciktirmez. Bırakılan checkout'un uçuştaki yanıtlarını
/// store'ların kendi `EvictionEpochs`/`LatestRequestTokens` kapıları düşürür.
@MainActor
public final class ToolsTargetCoordinator {
    /// Terminal yüzeylerinde hedef değişimlerinin birleştiği pencere. Kullanıcı
    /// fark etmesin diye kısa: ilk tarama zaten bundan uzun sürer.
    public static let settleDelay: Duration = .milliseconds(150)

    /// Köprünün dış dünyası — servis ve store'lar closure olarak verilir
    /// (koordinatör repo feature'ını tanımaz).
    public struct Operations {
        public var watch: @MainActor (String) async -> Void
        public var unwatch: @MainActor (String) async -> Void
        public var load: @MainActor (String) async -> Void
        public var release: @MainActor (String) -> Void

        public init(
            watch: @escaping @MainActor (String) async -> Void,
            unwatch: @escaping @MainActor (String) async -> Void,
            load: @escaping @MainActor (String) async -> Void,
            release: @escaping @MainActor (String) -> Void
        ) {
            self.watch = watch
            self.unwatch = unwatch
            self.load = load
            self.release = release
        }
    }

    /// İzleyicisi açık checkout.
    public private(set) var watched: String?
    /// Önbelleği tutulan son hedef. Hedef `nil`e inince (Tasks / Remote, seçili
    /// terminal yok, serbest terminal) izleme kapanır ama önbellek kalır:
    /// geri dönüş stale-while-revalidate olur. Bir sonraki FARKLI hedefte bırakılır.
    public private(set) var held: String?

    private let operations: Operations
    private let isOpenTab: (String) -> Bool
    private let sleep: @Sendable (Duration) async throws -> Void
    /// En son istenen hedef — aynı hedefin tekrar duyurulması pencereyi uzatmaz.
    private var requested: String??
    private var pendingSettle: Task<Void, Never>?
    private var chain: Task<Void, Never>?

    public init(
        operations: Operations,
        isOpenTab: @escaping (String) -> Bool,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.operations = operations
        self.isOpenTab = isOpenTab
        self.sleep = sleep
    }

    /// Hedef değişti. `immediately`: repo route'u — kullanıcı checkout'u
    /// açıkça seçti, beklemeden geçilir (ve bekleyen birleştirme düşer).
    public func targetChanged(to target: String?, immediately: Bool) {
        guard immediately || requested != .some(target) else { return }
        requested = .some(target)
        pendingSettle?.cancel()
        pendingSettle = nil
        if immediately {
            enqueue(target)
            return
        }
        let sleep = self.sleep
        pendingSettle = Task { @MainActor [weak self] in
            do { try await sleep(Self.settleDelay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            pendingSettle = nil
            enqueue(target)
        }
    }

    /// Dosya izleyicisi tik'i bu checkout'u tazelemeli mi: izlenen ya da
    /// tutulan hedef veya açık tab. Bırakılmış checkout'un geç gelen tik'i
    /// önbelleği yeniden doğurmaz.
    public func isLive(_ path: String) -> Bool {
        path == watched || path == held || isOpenTab(path)
    }

    /// Tab kapandı ve önbelleği boşaltıldı (`onTabClosed` → `evict`): checkout
    /// artık ne tutulur ne izlenir. Durum hemen düşer ki kapanışla zincirin
    /// bir sonraki adımı arasında gelen izleyici tik'i ağacı yeniden doğurmasın.
    public func forget(_ path: String) {
        if held == path { held = nil }
        guard watched == path else { return }
        watched = nil
        let unwatch = operations.unwatch
        enqueue { await unwatch(path) }
    }

    /// Kapanış: bekleyen birleştirme düşer (zincirdeki adım biter).
    public func stop() {
        pendingSettle?.cancel()
        pendingSettle = nil
    }

    private func enqueue(_ target: String?) {
        enqueue { [weak self] in await self?.settle(target) }
    }

    private func enqueue(_ step: @escaping @MainActor () async -> Void) {
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            await step()
        }
    }

    /// Zincirin tek adımı. Durum ÖNCE güncellenir: `isLive` sorusu geçişin
    /// ilk `await`'inden itibaren yeni hedefi görür.
    private func settle(_ target: String?) async {
        let plan = ToolsTargetPlan.make(watched: watched, held: held, target: target, isOpenTab: isOpenTab)
        watched = target
        if let target { held = target }
        if let path = plan.release { operations.release(path) }
        if let path = plan.unwatch { await operations.unwatch(path) }
        guard let path = plan.watch else { return }
        await operations.watch(path)
        let load = operations.load
        Task { @MainActor in await load(path) }
    }
}

/// Bir hedef geçişinin saf planı (`ToolsTargetCoordinator.settle`).
public struct ToolsTargetPlan: Equatable, Sendable {
    /// İzleyicisi kapanacak checkout.
    public var unwatch: String?
    /// Önbelleği bırakılacak checkout.
    public var release: String?
    /// İzlenip yüklenecek checkout.
    public var watch: String?

    public init(unwatch: String? = nil, release: String? = nil, watch: String? = nil) {
        self.unwatch = unwatch
        self.release = release
        self.watch = watch
    }

    /// - İzlenen checkout yeni hedef değilse izleyicisi kapanır.
    /// - Tutulan checkout yalnız FARKLI bir hedefe geçilince ve açık tab değilse
    ///   bırakılır; hedef `nil`e inince tutulur (geri dönüşte yeniden tarama yerine tazeleme).
    /// - Yeni hedef zaten izleniyorsa hiçbir şey yüklenmez (A → B → A birleşmesi).
    public static func make(
        watched: String?,
        held: String?,
        target: String?,
        isOpenTab: (String) -> Bool
    ) -> ToolsTargetPlan {
        var plan = ToolsTargetPlan()
        if let watched, watched != target { plan.unwatch = watched }
        if let held, let target, held != target, !isOpenTab(held) { plan.release = held }
        if let target, target != watched { plan.watch = target }
        return plan
    }
}
