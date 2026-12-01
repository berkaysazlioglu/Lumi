import Foundation
import LumiKit
import Observation

/// Bir sağlayıcının (Claude/Codex) kullanım snapshot'ının store'u (design/05 §6).
/// Servis sonucu buraya yazılır, UI `@Observable` ile dinler (Combine yok).
/// Tek-yön: servis → store → UI. Sağlayıcı başına bir örnek yaşar.
///
/// Yenileme MANUEL (kullanıcı kararı 2026-06-12: auto-refresh YOK). Yine de art
/// arda tıklama spam'ine karşı minimum aralık (`minRefreshInterval`) zorlanır
/// (design/05 §cache). Hata/timeout son başarılı snapshot'ı KORUR — ekran
/// boşaltılmaz; hata `errorMessage` ile görünür kılınır (karar 5).
///
/// **Kapalı gösterge hiç istek atmaz (karar 32):** `isEnabled` false iken hem
/// manuel hem otomatik yol no-op'tur. Kapı burada, tek yerdedir — çağıranların
/// ayrıca kontrol etmesi gerekmez.
@Observable
@MainActor
public final class UsageStore {
    public let provider: AgentProvider
    public private(set) var snapshot: UsageSnapshot?
    public private(set) var isLoading = false
    /// Son başarısızlığın kullanıcıya dönük mesajı (snapshot korunurken gösterilir).
    public private(set) var errorMessage: String?
    /// Topbar'da gösterilip gösterilmeyeceği + istek atılıp atılmayacağı.
    public private(set) var isEnabled = true

    /// Manuel yenileme için minimum aralık (anti-spam, design/05).
    public static let minRefreshInterval: TimeInterval = 60

    @ObservationIgnored private let service: any UsageServicing
    /// Servis zincirinde bir TTL cache varsa onun boşaltma yüzü (K38-A).
    /// Opsiyonel: cache'siz bir kaynakta store aynen çalışır (ISP —
    /// `UsageServicing` cache kavramını taşımaz).
    @ObservationIgnored private let cache: (any UsageCacheInvalidating)?
    @ObservationIgnored private let now: @MainActor () -> Date
    /// GÖZLEMLENİR: popover'ın refresh butonu bekleme süresinin bittiği anı
    /// (`refreshAvailableAt`) buradan öğrenir.
    private var lastAttemptAt: Date?
    @ObservationIgnored private var hasLoadedOnce = false
    /// Son başlatılan isteğin sırası — yalnız en yeni isteğin sonucu yazılır.
    @ObservationIgnored private var fetchGeneration = 0

    public init(
        service: any UsageServicing,
        cache: (any UsageCacheInvalidating)? = nil,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.provider = service.provider
        self.service = service
        self.cache = cache
        self.now = now
    }

    /// Topbar göstergesinin gösterdiği limit: 5 saatlik oturum varsa o, yoksa
    /// raporlanan ilk pencere (`UsageSnapshot.indicatorLimit`).
    public var indicatorLimit: UsageLimit? { snapshot?.indicatorLimit }

    /// Topbar göstergesinin gösterdiği yüzde.
    public var indicatorPercent: Int? { indicatorLimit?.window.percentUsed }

    /// Durum satırının TEK kaynağı (refactor 7.5/7.9). Topbar popover'ı ve
    /// Settings satırı aynı üçlüyü iki farklı kuralla türetiyordu; sıra artık
    /// burada bir kez kararlaştırılır. `.staleWithError` ayrı bir hâldir:
    /// snapshot korunurken hata gizlenmez (karar 5).
    public var statusKind: UsageStatusKind {
        if isLoading { return .loading }
        if let fetchedAt = snapshot?.fetchedAt {
            guard let errorMessage else { return .updated(fetchedAt: fetchedAt) }
            return .staleWithError(fetchedAt: fetchedAt, message: errorMessage)
        }
        if let errorMessage { return .failed(message: errorMessage) }
        return .idle
    }

    /// Yenilenebilir mi? (açık + yüklenmiyor + son denemeden bu yana min aralık geçti)
    public var canRefresh: Bool { canRefresh(at: now()) }

    /// `canRefresh`'in verilen andaki değeri — popover bekleme bittiğinde
    /// kendi zaman çizelgesinin anıyla sorar (`IndicatorRefreshButton`).
    public func canRefresh(at date: Date) -> Bool {
        if !isEnabled || isLoading { return false }
        guard let available = refreshAvailableAt else { return true }
        return date >= available
    }

    /// Anti-spam beklemesinin bittiği an; hiç deneme yoksa nil.
    ///
    /// `canRefresh` zamana bağlıdır ama zaman gözlemlenmez: popover açıkken
    /// bekleme dolunca hiçbir şey yeniden çizim tetiklemiyor, buton popover
    /// kapatılıp açılana kadar soluk kalıyordu. View bu anı zaman çizelgesine
    /// koyar.
    public var refreshAvailableAt: Date? {
        lastAttemptAt?.addingTimeInterval(Self.minRefreshInterval)
    }

    /// Config'ten gelen açık/kapalı durumu. Kapatıldığında "ilk yükleme yapıldı"
    /// bayrağı sıfırlanır: tekrar açıldığında gösterge boş kalmasın diye bir
    /// kez daha yüklenir.
    public func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if !enabled { hasLoadedOnce = false }
    }

    /// İlk açılışta bir kez (uygulama bootstrap'i tetikler); auto-refresh değil.
    public func loadInitialIfNeeded() async {
        guard isEnabled, !hasLoadedOnce else { return }
        await performFetch()
    }

    /// Kullanıcı refresh butonu; min aralık dışında ise yeniden çeker.
    ///
    /// Açık yenileme niyeti TTL cache'ini geçersizler (K38-A): aksi hâlde
    /// kullanıcı 5 dk boyunca aynı bayat yüzdeyi görür ve buton "bozuk" sanılır.
    /// Otomatik tazeleme de bu yoldan geçer; en küçük aralık (5 dk) TTL'e eşit
    /// olduğundan pratikte fazladan istek üretmez.
    public func refresh() async {
        guard canRefresh else { return }
        await cache?.invalidateCache()
        await performFetch()
    }

    /// Verinin KAYNAĞI değişti (karar 56: Claude hesabı switch'lendi).
    /// Anti-spam aralığı burada uygulanmaz — ekrandaki yüzde artık başka bir
    /// hesaba ait olduğu için beklemek yanlış bilgiyi korumak olurdu.
    public func refreshAfterSourceChange() async {
        guard isEnabled else { return }
        await cache?.invalidateCache()
        await performFetch()
    }

    /// Yalnız EN YENİ isteğin sonucu yazılır. Hesap değişince
    /// (`refreshAfterSourceChange`) eski hesabın uçuştaki isteği yenisinden
    /// sonra dönerse eski yüzde ekrana geri geliyordu; ayrıca ilk dönen istek
    /// `isLoading`'i erkenden düşürüyordu.
    private func performFetch() async {
        fetchGeneration += 1
        let generation = fetchGeneration
        isLoading = true
        hasLoadedOnce = true
        lastAttemptAt = now()
        let result: Result<UsageSnapshot, any Error>
        do {
            result = .success(try await service.fetch())
        } catch {
            result = .failure(error)
        }
        guard generation == fetchGeneration else { return }
        isLoading = false
        switch result {
        case .success(let fetched):
            snapshot = fetched
            errorMessage = nil
        case .failure(let error):
            errorMessage = UsageErrorMessage.describe(error)
        }
    }
}

/// Servis hatasının kullanıcıya dönük metni — kullanım ve DeepSeek bakiye
/// store'larının ortak kuralı.
enum UsageErrorMessage {
    static func describe(_ error: any Error) -> String {
        if let error = error as? LumiError, let description = error.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
