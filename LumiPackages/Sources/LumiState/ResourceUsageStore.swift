import Foundation
import LumiKit
import Observation

/// Alt bar Resource Manager'ın durumu (karar 43; Orca
/// `ResourceUsageStatusSegment` paritesi).
///
/// Periyodik `ps` örneklemesi → terminal başına PTY alt ağacı toplamı +
/// uygulamanın kendi kullanımı. Gruplama repo bazlıdır (Lumi'de worktree yok).
///
/// Örnekleme yalnız gerektiğinde koşar (`ResourceSamplingGate`): uygulama
/// arka plandayken, pencere görünmezken ve alt bar yokken (focus mode) durur;
/// yeniden gerekince HEMEN bir örnek alıp devam eder; popover açıkken sıklaşır.
/// Sinyaller dışarıdan itilir (`setAppActive`, `setWindowVisible`,
/// `segmentAppeared`/`segmentDisappeared`, `isPresented`), bekleme `sleep` ile
/// enjekte edilir — store AppKit'i tanımaz.
@Observable
@MainActor
public final class ResourceUsageStore: StoreLifecycle {
    public enum SortOption: String, Sendable, CaseIterable {
        case name
        case cpu
        case memory
    }

    public struct SessionRow: Identifiable, Sendable, Equatable {
        public let id: TerminalID
        public let title: String
        public let status: TerminalStatus
        /// `nil` = süreç henüz örneklenmedi ya da bitmiş.
        public let metrics: ResourceMetrics?
    }

    public struct RepoGroup: Identifiable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let metrics: ResourceMetrics
        public let sessions: [SessionRow]
    }

    public static let idleInterval: Duration = .seconds(5)
    public static let openInterval: Duration = .seconds(2)
    /// Sparkline geçmişi (uygulama RSS'i).
    public static let historyLength = 30

    public private(set) var snapshot: ResourceUsageSnapshot?
    public private(set) var appMemoryHistory: [Double] = []
    public private(set) var isSampling = false
    public var sortOption: SortOption = .name
    public var collapsedRepos: Set<String> = []
    public var isAppCollapsed = true
    /// Popover görünürlüğü — açıkken örnekleme sıklaşır.
    public var isPresented = false {
        didSet {
            guard isPresented != oldValue else { return }
            gate.isPopoverOpen = isPresented
            applyCadence()
        }
    }

    /// Örneklemenin o anki temposu (gözlenmez; yalnız teşhis ve testler okur).
    public var cadence: ResourceSamplingGate.Cadence { runningCadence }

    @ObservationIgnored private let terminals: TerminalListStore
    @ObservationIgnored private let terminalService: any TerminalSessionControlling
    @ObservationIgnored private let sampler: any ProcessSampling
    @ObservationIgnored private let appPID: Int32
    @ObservationIgnored private let hostMemoryBytes: UInt64
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var gate = ResourceSamplingGate()
    /// `start()` ile `stop()` arası.
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var runningCadence: ResourceSamplingGate.Cadence = .paused
    /// Ekrandaki Resource Manager segmenti sayısı. Sayaç, bool değil: arayüz
    /// yeniden kurulurken (zoom, yazı tipi) yeni segmentin `onAppear`'ı eskinin
    /// `onDisappear`'ından önce gelebilir.
    @ObservationIgnored private var visibleSegments = 0

    public init(
        terminals: TerminalListStore,
        terminalService: any TerminalSessionControlling,
        sampler: any ProcessSampling,
        appPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        hostMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.terminals = terminals
        self.terminalService = terminalService
        self.sampler = sampler
        self.appPID = appPID
        self.hostMemoryBytes = hostMemoryBytes
        self.now = now
        self.sleep = sleep
    }

    // MARK: - Yaşam döngüsü

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        applyCadence()
    }

    public func stop() {
        isStarted = false
        applyCadence()
    }

    // MARK: - Görünürlük sinyalleri

    /// Uygulama öne geldi / arka plana geçti.
    public func setAppActive(_ active: Bool) {
        guard gate.isAppActive != active else { return }
        gate.isAppActive = active
        applyCadence()
    }

    /// Pencere ekranda mı (küçültülmüş, tamamen örtülmüş, başka Space → hayır).
    public func setWindowVisible(_ visible: Bool) {
        guard gate.isWindowVisible != visible else { return }
        gate.isWindowVisible = visible
        applyCadence()
    }

    /// Resource Manager segmenti ekrana geldi (alt bar görünür).
    public func segmentAppeared() {
        visibleSegments += 1
        updateStatusBarVisibility()
    }

    /// Segment ekrandan kalktı (focus mode, arayüzün yeniden kurulması).
    public func segmentDisappeared() {
        visibleSegments = max(0, visibleSegments - 1)
        updateStatusBarVisibility()
    }

    private func updateStatusBarVisibility() {
        let visible = visibleSegments > 0
        guard gate.isStatusBarVisible != visible else { return }
        gate.isStatusBarVisible = visible
        applyCadence()
    }

    /// Tempo değiştiyse döngü yeniden kurulur. Duraklamadan çıkış ve sıklaşma
    /// hemen bir örnek alır (öne gelen kullanıcı bayat değer görmesin);
    /// seyrekleşme bir sonraki tik'i bekler.
    private func applyCadence() {
        let next = isStarted ? gate.cadence : .paused
        guard next != runningCadence else { return }
        let previous = runningCadence
        runningCadence = next
        loop?.cancel()
        loop = nil
        guard let interval = Self.interval(for: next) else { return }
        loop = makeLoop(interval: interval, sampleFirst: previous == .paused || next == .frequent)
    }

    private static func interval(for cadence: ResourceSamplingGate.Cadence) -> Duration? {
        switch cadence {
        case .paused: nil
        case .idle: idleInterval
        case .frequent: openInterval
        }
    }

    /// Bekleme enjekte edilir; iptal edilen bekleme döngüyü bitirir (karar 86:
    /// bloklayıcı bekleme yok, `ps` süreç I/O'su sampler'ın işidir).
    private func makeLoop(interval: Duration, sampleFirst: Bool) -> Task<Void, Never> {
        let sleep = self.sleep
        return Task { @MainActor [weak self] in
            if sampleFirst { await self?.refresh() }
            while !Task.isCancelled {
                do { try await sleep(interval) } catch { return }
                guard !Task.isCancelled, let self else { return }
                await self.refresh()
            }
        }
    }

    /// Tek örnekleme turu. Tablo alınamazsa önceki snapshot korunur.
    public func refresh() async {
        guard !isSampling else { return }
        isSampling = true
        defer { isSampling = false }
        let roots = Dictionary(uniqueKeysWithValues: terminals.terminals.compactMap { meta in
            terminalService.processID(for: meta.id).map { (meta.id, $0) }
        })
        guard let table = await sampler.sampleProcessTable() else { return }
        let next = ResourceUsageSnapshot.make(
            table: table, appPID: appPID, terminalRoots: roots,
            hostMemoryBytes: hostMemoryBytes, sampledAt: now()
        )
        snapshot = next
        appMemoryHistory = (appMemoryHistory + [Double(next.app.total.residentBytes)]).suffix(Self.historyLength)
    }

    // MARK: - Türevler

    /// Alt bar rozeti: CANLI terminallerin son örnekteki Σ RSS'i. Örnekleme
    /// duraklamışken (arka plan, focus mode) kapanan terminal rozetten ve
    /// popover başlığından hemen düşer — yanındaki oturum sayısı (canlı)
    /// ile çelişmez; yeni terminal bir sonraki örnekte eklenir.
    public var terminalMemoryBytes: UInt64 { liveTerminalTotal.residentBytes }
    public var terminalCPUPercent: Double { liveTerminalTotal.cpuPercent }
    public var sessionCount: Int { terminals.terminals.count }

    private var liveTerminalTotal: ResourceMetrics {
        guard let snapshot else { return .zero }
        return terminals.terminals.compactMap { snapshot.terminals[$0.id] }.reduce(.zero, +)
    }

    /// Repo grupları, seçili sıralamayla (gruplar ve içindeki oturumlar).
    public var repoGroups: [RepoGroup] {
        let grouped = Dictionary(grouping: terminals.terminals, by: \.repoPath)
        let groups = grouped.map { repoPath, metas -> RepoGroup in
            let rows = metas.map { meta in
                SessionRow(
                    id: meta.id, title: meta.displayTitle, status: meta.status,
                    metrics: snapshot?.terminals[meta.id]
                )
            }
            let total = rows.compactMap(\.metrics).reduce(.zero, +)
            return RepoGroup(
                id: repoPath,
                name: (repoPath as NSString).lastPathComponent,
                metrics: total,
                sessions: sort(rows, by: sortOption)
            )
        }
        return sort(groups, by: sortOption)
    }

    private func sort(_ rows: [SessionRow], by option: SortOption) -> [SessionRow] {
        switch option {
        case .name: return rows.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .cpu: return rows.sorted { ($0.metrics?.cpuPercent ?? -1) > ($1.metrics?.cpuPercent ?? -1) }
        case .memory: return rows.sorted { ($0.metrics?.residentBytes ?? 0) > ($1.metrics?.residentBytes ?? 0) }
        }
    }

    private func sort(_ groups: [RepoGroup], by option: SortOption) -> [RepoGroup] {
        switch option {
        case .name: return groups.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .cpu: return groups.sorted { $0.metrics.cpuPercent > $1.metrics.cpuPercent }
        case .memory: return groups.sorted { $0.metrics.residentBytes > $1.metrics.residentBytes }
        }
    }

    // MARK: - Eylemler

    public func toggleRepo(_ id: String) {
        collapsedRepos = collapsedRepos.contains(id) ? collapsedRepos.subtracting([id]) : collapsedRepos.union([id])
    }

    /// Oturumu sonlandırır (terminal kapanır; onay UI tarafındadır).
    public func kill(_ id: TerminalID) {
        terminals.close(id)
    }

    public func killAll() {
        for meta in terminals.terminals { terminals.close(meta.id) }
    }
}
