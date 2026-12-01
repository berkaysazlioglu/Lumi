import Foundation
import LumiKit
import Observation

/// Plastic SCM panel cache'leri + checkin akışı (karar 46): çalışma alanı
/// başlığı, değişiklik listesi/seçimi, son changeset'ler.
///
/// Tazeleme: aktif repo değişiminde `loadAll`, FSEvents köprüsünde yalnız
/// `refreshStatus` (changeset sorgusu sunucuya gider — her dosya
/// değişiminde koşmaz), başlıktaki ↻ ile yeniden `loadAll`.
///
/// Yarış kuralı `GitStore` ile aynıdır: her okuma türünün yanıtı yalnız en
/// son başlayan istekse yazılır, `evict` uçuştaki yanıtları geçersiz kılar.
@Observable
@MainActor
public final class PlasticStore {
    /// History'de gösterilen pencere: son 7 gün.
    public static let recentWindow: TimeInterval = 7 * 24 * 60 * 60
    /// Sunucudan çekilen en yeni changeset tavanı; pencere bunun içinde uygulanır.
    public static let changesetLimit = 200
    /// Pencerede hiç changeset yoksa gösterilen en yeni N kayıt.
    public static let fallbackCount = 25

    /// History gövdesinin verisi: pencere içindekiler ya da (boşsa) en yeniler.
    public struct RecentChangesets: Equatable, Sendable {
        public let items: [PlasticChangeset]
        /// true → pencere boştu, `items` en yeni `fallbackCount` kayıttır.
        public let isFallback: Bool

        public init(items: [PlasticChangeset], isFallback: Bool) {
            self.items = items
            self.isFallback = isFallback
        }

        public static let empty = RecentChangesets(items: [], isFallback: false)
    }

    public private(set) var workspaces: [String: PlasticWorkspaceInfo] = [:]
    public private(set) var changesets: [String: [PlasticChangeset]] = [:]
    public private(set) var changes: [String: [PlasticFileChange]] = [:]
    /// History gövdesinin hazır verisi — changeset'ler yüklenince BİR kez
    /// kurulur (`GitStore.historyGraphRows` gibi): lane hesabı view body'sinde
    /// her hover/durum tazelemesinde yeniden koşuyordu.
    public private(set) var histories: [String: PlasticHistory] = [:]
    /// `cm` kurulu mu? Süreç ömrü boyunca bir kez ölçülür.
    public private(set) var isCLIAvailable = true
    @ObservationIgnored private var didProbeCLI = false
    /// Uçuştaki `loadAll` sayısı. Küme değil sayaç: iki örtüşen yüklemede
    /// önce biten, ötekinin "yükleniyor" durumunu erken düşürmesin.
    public private(set) var loadingCounts: [String: Int] = [:]

    /// Checkin seçimi — `GitStore` kuralıyla aynı: kullanıcı dokunmadıysa
    /// hepsi seçili; bir kez toggle ettiyse tazeleme seçimi ezmez, yalnız
    /// kaybolan dosyalar düşer.
    public private(set) var selectedFiles = KeyedToggleSet<String, String>()
    @ObservationIgnored private var reposWithUserSelection: Set<String> = []
    public private(set) var checkinMessages: [String: String] = [:]
    public private(set) var isCheckingIn = false

    @ObservationIgnored private var infoTokens = LatestRequestTokens<String>()
    @ObservationIgnored private var statusTokens = LatestRequestTokens<String>()
    @ObservationIgnored private var changesetTokens = LatestRequestTokens<String>()
    @ObservationIgnored private var evictions = EvictionEpochs<String>()

    @ObservationIgnored private let service: any PlasticReading & PlasticWriting
    @ObservationIgnored private let toasts: ToastStore
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(
        service: any PlasticReading & PlasticWriting,
        toasts: ToastStore,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.service = service
        self.toasts = toasts
        self.now = now
    }

    // MARK: - Yükleme

    public func loadAll(_ workspacePath: String) async {
        loadingCounts[workspacePath, default: 0] += 1
        defer { finishLoading(workspacePath) }

        if !didProbeCLI {
            didProbeCLI = true
            isCLIAvailable = await service.isCLIAvailable()
        }
        guard isCLIAvailable else { return }

        // Tab kapandıysa (evict) kalan adımlar koşmaz: geç dönen sunucu
        // sorgusu kapanmış çalışma alanının cache'ini yeniden doğurmasın.
        let epoch = evictions.current(workspacePath)
        await loadWorkspaceInfo(workspacePath)
        guard evictions.current(workspacePath) == epoch else { return }
        await refreshStatus(workspacePath)
        guard evictions.current(workspacePath) == epoch else { return }
        await loadChangesets(workspacePath)
    }

    private func loadWorkspaceInfo(_ workspacePath: String) async {
        let token = infoTokens.begin(workspacePath)
        let info = await service.workspaceInfo(workspacePath: workspacePath)
        guard infoTokens.isCurrent(workspacePath, token) else { return }
        if let info {
            workspaces[workspacePath] = info
        } else {
            workspaces.removeValue(forKey: workspacePath)
        }
    }

    private func loadChangesets(_ workspacePath: String) async {
        let token = changesetTokens.begin(workspacePath)
        let list = await service.recentChangesets(workspacePath: workspacePath, limit: Self.changesetLimit)
        guard changesetTokens.isCurrent(workspacePath, token) else { return }
        changesets[workspacePath] = list
        rebuildHistory(workspacePath)
    }

    private func finishLoading(_ workspacePath: String) {
        let remaining = (loadingCounts[workspacePath] ?? 1) - 1
        loadingCounts[workspacePath] = remaining > 0 ? remaining : nil
    }

    /// FSEvents köprüsü: yalnız çalışma alanı durumu (sunucu sorgusu yok).
    public func refreshStatus(_ workspacePath: String) async {
        guard isCLIAvailable else { return }
        let token = statusTokens.begin(workspacePath)
        let list = await service.status(workspacePath: workspacePath)
        guard statusTokens.isCurrent(workspacePath, token) else { return }
        changes[workspacePath] = list
        let present = Set(list.map(\.path))
        if reposWithUserSelection.contains(workspacePath) {
            selectedFiles.replace((selectedFiles[workspacePath] ?? []).intersection(present), in: workspacePath)
        } else {
            selectedFiles.replace(present, in: workspacePath)
        }
    }

    public func isLoading(_ workspacePath: String) -> Bool {
        loadingCounts[workspacePath] != nil
    }

    /// Changes listesi en az bir kez okundu mu — "workspace clean" ile
    /// "yükleniyor"u ayırır.
    public func isStatusLoaded(_ workspacePath: String) -> Bool {
        changes[workspacePath] != nil
    }

    // MARK: - Türevler

    public func recentChangesets(_ workspacePath: String) -> RecentChangesets {
        histories[workspacePath]?.recent ?? .empty
    }

    /// History gövdesi; changeset'ler hiç yüklenmediyse nil.
    public func history(_ workspacePath: String) -> PlasticHistory? {
        histories[workspacePath]
    }

    /// Pencere seçimi + lane graph'ı — `select` saf kuralı ve ortak
    /// `CommitGraph` (karar 46 eki). Çalışma alanı bilgisi HEAD işaretini ve
    /// accent lane'i belirler; `loadAll` onu changeset'lerden önce okur.
    private func rebuildHistory(_ workspacePath: String) {
        guard let all = changesets[workspacePath] else { return }
        let info = workspaces[workspacePath]
        let recent = Self.select(from: all, now: now())
        let rows = CommitGraph.build(
            PlasticHistoryGraph.commits(from: recent.items, currentBranch: info?.branch),
            headHash: PlasticHistoryGraph.headHash(workspaceChangesetID: info?.changesetID, in: recent.items)
        )
        histories[workspacePath] = PlasticHistory(recent: recent, rows: rows)
    }

    /// Saf seçim: `now - recentWindow`dan yeni olanlar; hiç yoksa en yeni
    /// `fallbackCount` kayıt `isFallback` bayrağıyla. Çıktı changeset id'sine
    /// göre yeniden eskiye sıralıdır — graph'ın topolojik sırası (id'ler
    /// repo içinde monoton artar; tarih replikasyonla bozulabilir).
    public static func select(from all: [PlasticChangeset], now: Date) -> RecentChangesets {
        let sorted = all.sorted { $0.changesetID > $1.changesetID }
        let cutoff = now.addingTimeInterval(-recentWindow)
        let recent = sorted.filter { $0.date >= cutoff }
        if !recent.isEmpty { return RecentChangesets(items: recent, isFallback: false) }
        return RecentChangesets(items: Array(sorted.prefix(fallbackCount)), isFallback: !sorted.isEmpty)
    }

    // MARK: - Seçim

    public func toggleFile(_ workspacePath: String, path: String) {
        reposWithUserSelection.insert(workspacePath)
        selectedFiles.toggle(path, in: workspacePath)
    }

    public func toggleSelectAll(_ workspacePath: String) {
        reposWithUserSelection.insert(workspacePath)
        let all = Set((changes[workspacePath] ?? []).map(\.path))
        let current = selectedFiles[workspacePath] ?? []
        selectedFiles.replace(current.count == all.count ? [] : all, in: workspacePath)
    }

    /// Grup başlığı kutusu: grup tamamen seçiliyse hepsi kalkar, aksi halde
    /// (kısmi/boş) hepsi seçilir. Diğer grupların seçimi değişmez.
    public func toggleSelection(_ workspacePath: String, paths: [String]) {
        reposWithUserSelection.insert(workspacePath)
        var current = selectedFiles[workspacePath] ?? []
        let set = Set(paths)
        if set.isSubset(of: current) { current.subtract(set) } else { current.formUnion(set) }
        selectedFiles.replace(current, in: workspacePath)
    }

    /// Changes listesinin gruplu görünümü (arama dahil).
    public func changeGroups(_ workspacePath: String, query: String = "") -> [PlasticChangeGroup] {
        PlasticChangeGroup.group(changes[workspacePath] ?? [], selected: selectedFiles[workspacePath] ?? [], query: query)
    }

    public func isSelected(_ workspacePath: String, path: String) -> Bool {
        selectedFiles.contains(path, in: workspacePath)
    }

    /// Toplu undo'nun kapsamı: işaretli ve `cm undo`nun anlamlı olduğu
    /// (private olmayan) öğe sayısı — menü etiketi ve görünürlüğü.
    public func selectedUndoableCount(_ workspacePath: String) -> Int {
        (changes[workspacePath] ?? [])
            .filter { $0.status != .untracked && isSelected(workspacePath, path: $0.path) }
            .count
    }

    // MARK: - Checkin

    /// Karar 47: seçili öğeler + çalışma alanı changeset'ine göre diff metni
    /// (`cm cat` tabanı ↔ yerel dosya). Başlık bilgisi yoksa yalnız liste gider.
    public func checkinMessageRequest(_ workspacePath: String) async -> CommitMessageRequest {
        let selected = selectedFiles[workspacePath] ?? []
        let selectedChanges = (changes[workspacePath] ?? []).filter { selected.contains($0.path) }
        let changes = selectedChanges.map { CommitMessageRequest.Change(path: $0.path, status: $0.status) }
        guard !changes.isEmpty, let changesetID = workspaces[workspacePath]?.changesetID else {
            return CommitMessageRequest(vcsName: "Plastic SCM", changes: changes)
        }
        let diff = await service.workingTreeDiffText(
            workspacePath: workspacePath, changesetID: changesetID, changes: selectedChanges
        )
        return CommitMessageRequest(vcsName: "Plastic SCM", changes: changes, diff: diff)
    }

    public func checkinMessage(for workspacePath: String) -> String {
        checkinMessages[workspacePath] ?? ""
    }

    public func setCheckinMessage(_ message: String, for workspacePath: String) {
        checkinMessages[workspacePath] = message
    }

    /// Checkin butonunun kapısı: en az bir dosya seçili, mesaj boşluk-dışı
    /// dolu, uçuşta checkin yok. `checkin(_:)` aynı koşulları guard'lar.
    public func canCheckin(_ workspacePath: String) -> Bool {
        guard !isCheckingIn, isCLIAvailable else { return false }
        guard !(selectedFiles[workspacePath] ?? []).isEmpty else { return false }
        return !checkinMessage(for: workspacePath)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }

    public func checkin(_ workspacePath: String) async {
        guard canCheckin(workspacePath) else { return }
        let files = Array(selectedFiles[workspacePath] ?? []).sorted()
        let message = checkinMessage(for: workspacePath).trimmingCharacters(in: .whitespacesAndNewlines)

        isCheckingIn = true
        defer { isCheckingIn = false }

        let succeeded = await toasts.reporting {
            try await self.service.checkin(workspacePath: workspacePath, message: message, files: files)
        }
        if succeeded {
            setCheckinMessage("", for: workspacePath)
            await loadAll(workspacePath)
        }
    }

    /// Verilen öğelerin yerel değişikliğini tek `cm undo` ile atar; başarıda
    /// yalnız durum tazelenir (changeset listesi değişmez). Private öğeler
    /// `cm undo` için anlamsızdır ve çağrıdan düşer.
    public func undo(_ workspacePath: String, paths: [String]) async {
        let untracked = Set((changes[workspacePath] ?? []).filter { $0.status == .untracked }.map(\.path))
        let files = paths.filter { !untracked.contains($0) }.sorted()
        guard !files.isEmpty else { return }
        let succeeded = await toasts.reporting {
            try await self.service.undo(workspacePath: workspacePath, files: files)
        }
        if succeeded { await refreshStatus(workspacePath) }
    }

    public func undo(_ workspacePath: String, path: String) async {
        await undo(workspacePath, paths: [path])
    }

    /// Seçili (işaretli) öğelerin tümünü geri alır.
    public func undoSelected(_ workspacePath: String) async {
        await undo(workspacePath, paths: Array(selectedFiles[workspacePath] ?? []))
    }

    /// İçeriği değişmemiş checkout'ları çalışma alanı genelinde geri alır.
    public func undoUnchanged(_ workspacePath: String) async {
        let succeeded = await toasts.reporting {
            try await self.service.undoUnchanged(workspacePath: workspacePath)
        }
        if succeeded { await refreshStatus(workspacePath) }
    }

    // MARK: - Cache eviction

    /// Sağ panel hedefi açık tab'ı olmayan bir çalışma alanından ayrılınca
    /// okunan veri bırakılır; checkin yorumu ve seçim kalır (`GitStore.release`
    /// ile aynı kural). Uçuştaki `loadAll` sayacını kendi `defer`'i düşürür.
    public func release(_ workspacePath: String) {
        evictions.advance(workspacePath)
        infoTokens.invalidate(workspacePath)
        statusTokens.invalidate(workspacePath)
        changesetTokens.invalidate(workspacePath)
        workspaces.removeValue(forKey: workspacePath)
        changesets.removeValue(forKey: workspacePath)
        histories.removeValue(forKey: workspacePath)
        changes.removeValue(forKey: workspacePath)
    }

    public func evict(_ workspacePath: String) {
        release(workspacePath)
        checkinMessages.removeValue(forKey: workspacePath)
        selectedFiles.evict(workspacePath)
        reposWithUserSelection.remove(workspacePath)
        loadingCounts.removeValue(forKey: workspacePath)
    }
}

/// Plastic History gövdesinin hazır verisi (`PlasticStore.histories`).
public struct PlasticHistory: Equatable, Sendable {
    public let recent: PlasticStore.RecentChangesets
    public let rows: [CommitGraphRow]
    public let laneCount: Int

    public init(recent: PlasticStore.RecentChangesets, rows: [CommitGraphRow]) {
        self.recent = recent
        self.rows = rows
        self.laneCount = CommitGraph.maxLaneCount(rows)
    }
}
