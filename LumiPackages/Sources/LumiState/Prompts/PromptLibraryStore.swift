import Foundation
import LumiKit
import Observation

/// Prompt kütüphanesinin store'u (karar 152): kullanıcının Claude'a yazdığı
/// prompt'lar, filtre, yakalama anahtarı, toplu yükleme, silme ve etiketleme.
///
/// Kayıtların doğruluk kaynağı bellektir; her değişiklik diske bir günlük satırı
/// olarak eklenir (`PromptLibraryPersisting`). Liste tarihe göre yeni → eski
/// sıralıdır ve `visible` filtre her değiştiğinde bir kez süzülür — view on
/// binlerce kaydı her çizimde yeniden filtrelemez.
@Observable
@MainActor
public final class PromptLibraryStore {
    /// Onay bekleyen toplu silme.
    public enum Deletion: Equatable, Sendable {
        /// Şu an filtrede görünenler.
        case visible(count: Int)
        /// Kütüphanenin tamamı (silinenlerin belleği dahil — sıfırlama).
        case all(count: Int)
    }

    public struct TaggingProgress: Equatable, Sendable {
        public var done: Int
        public var total: Int
    }

    /// `UserPromptSubmit` hook'u prompt transcript'e yazılmadan ÖNCE gelir;
    /// tarama bu kadar bekler. Kaçarsa turun `Stop` taraması yakalar.
    public static let promptSettleDelay: Duration = .seconds(2)

    public private(set) var records: [PromptRecord] = []
    /// `records`'ın filtreden geçmiş hâli.
    public private(set) var visible: [PromptRecord] = []
    public var filter = PromptFilter() {
        didSet { if filter != oldValue { refilter() } }
    }
    public internal(set) var settings = PromptLibrarySettings()
    /// Filtre seçenekleri: kayıtlarda geçen proje adları / model etiketleri.
    public private(set) var projects: [String] = []
    public private(set) var models: [String] = []
    public private(set) var isLoaded = false
    /// Toplu yükleme sürüyorsa ilerlemesi (`nil` = sürmüyor).
    public private(set) var importProgress: PromptImportProgress?
    public internal(set) var tagging: TaggingProgress?
    public var isTagEditorPresented = false
    public var pendingDeletion: Deletion?

    let persistence: any PromptLibraryPersisting
    let tagger: any PromptTagging
    let toasts: ToastStore
    private let source: any PromptSourceReading
    private let roots: @MainActor () async -> [PromptProjectRoot]
    private let settleDelay: Duration

    private var indexByID: [String: Int] = [:]
    private var deletedIDs = Set<String>()
    private var loadTask: Task<Void, Never>?
    private var importTask: Task<Void, Never>?
    private var captureTasks: [String: Task<Void, Never>] = [:]
    private var lastWrite: Task<Void, Never>?
    var taggingTask: Task<Void, Never>?

    public init(
        persistence: any PromptLibraryPersisting,
        source: any PromptSourceReading,
        tagger: any PromptTagging,
        toasts: ToastStore,
        roots: @escaping @MainActor () async -> [PromptProjectRoot] = { [] },
        settleDelay: Duration = PromptLibraryStore.promptSettleDelay
    ) {
        self.persistence = persistence
        self.source = source
        self.tagger = tagger
        self.toasts = toasts
        self.roots = roots
        self.settleDelay = settleDelay
    }

    public var isImporting: Bool { importProgress != nil }
    public var isEmpty: Bool { records.isEmpty }
    /// Hiç etiketlenmemiş kayıt sayısı (filtre içinde).
    public var untaggedVisibleCount: Int { visible.lazy.filter { $0.tags == nil }.count }

    // MARK: - Yükleme

    /// Diskteki kütüphaneyi bir kez okur; eşzamanlı çağrılar aynı okumayı bekler.
    public func load() async {
        if isLoaded { return }
        if loadTask == nil {
            loadTask = Task { [weak self] in
                guard let self else { return }
                let snapshot = await self.persistence.load()
                self.settings = snapshot.settings
                self.deletedIDs = snapshot.deletedIDs
                self.replaceRecords(snapshot.records)
                self.isLoaded = true
            }
        }
        await loadTask?.value
    }

    // MARK: - Sekme

    /// Ekranın seçili sekmesi; kalıcıdır (karar 153).
    public func selectTab(_ tab: PromptLibraryTab) {
        guard settings.selectedTab != tab else { return }
        settings.selectedTab = tab
        persistSettings()
    }

    // MARK: - Yakalama

    public func setCaptureEnabled(_ enabled: Bool) {
        guard settings.captureEnabled != enabled else { return }
        settings.captureEnabled = enabled
        if !enabled {
            captureTasks.values.forEach { $0.cancel() }
            captureTasks = [:]
        }
        persistSettings()
    }

    /// Lumi terminallerinden gelen hook olayı. Yalnız Claude'un lider olayları
    /// bir taramayı tetikler; prompt'un kendisi transcript'ten okunur, böylece
    /// kayıt toplu yüklemeyle aynı kimliği ve modeli taşır.
    public func handleHook(_ event: AgentHookEvent) {
        guard settings.captureEnabled, event.provider == .claude, event.isLead,
              let sessionID = event.sessionID else { return }
        switch event.kind {
        case .userPromptSubmit where !event.isCompactContinuationPrompt:
            scheduleCapture(sessionID, after: settleDelay)
        case .stop, .stopFailure, .sessionEnd:
            // Tur bitti: cevabın modeli artık transcript'te.
            scheduleCapture(sessionID, after: .zero)
        default:
            break
        }
    }

    private func scheduleCapture(_ sessionID: String, after delay: Duration) {
        captureTasks[sessionID]?.cancel()
        captureTasks[sessionID] = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            await self.captureSession(sessionID)
            self.captureTasks[sessionID] = nil
        }
    }

    /// Oturumun transcript'indeki yeni prompt'ları kütüphaneye ekler.
    public func captureSession(_ sessionID: String) async {
        await load()
        let found = await source.scanSession(sessionID, roots: await roots())
        guard !Task.isCancelled else { return }
        merge(found)
    }

    // MARK: - Toplu yükleme

    /// Tüm Claude projelerindeki prompt'ları bulup ekler. Zaten kütüphanede
    /// olanlar ve kullanıcının sildikleri tekrar eklenmez.
    public func importAll() {
        guard importTask == nil else { return }
        importProgress = PromptImportProgress(filesDone: 0, filesTotal: 0, promptsFound: 0)
        importTask = Task { [weak self] in
            guard let self else { return }
            await self.load()
            let known = Set(self.records.lazy.filter { !$0.isFromHistory }.compactMap(\.sessionID))
            let found = await self.source.importAll(knownSessions: known, roots: await self.roots()) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self, self.importProgress != nil else { return }
                    self.importProgress = progress
                }
            }
            let added = self.merge(found)
            self.importProgress = nil
            self.importTask = nil
            self.toasts.show(
                .success,
                title: "Prompts",
                message: added == 0
                    ? "No new prompts — all \(found.count) are already here."
                    : "Added \(added) prompts (\(found.count) found)."
            )
        }
    }

    /// Yüklemeyi durdurur; o ana kadar bulunanlar eklenir.
    public func cancelImport() {
        importTask?.cancel()
    }

    // MARK: - Birleştirme

    /// Gelen kayıtları kütüphaneye işler: yenisi eklenir, var olanın yalnız
    /// eksik modeli tamamlanır (etiketler ve metin korunur), silinmiş kimlik
    /// atlanır. Eklenen kayıt sayısını döner.
    @discardableResult
    func merge(_ incoming: [PromptRecord]) -> Int {
        var changes: [PromptLibraryChange] = []
        var added = 0
        for record in incoming where !deletedIDs.contains(record.id) {
            if let index = indexByID[record.id] {
                guard records[index].model == nil, let model = record.model else { continue }
                records[index].model = model
                changes.append(.upsert(records[index]))
            } else {
                indexByID[record.id] = records.count
                records.append(record)
                changes.append(.upsert(record))
                added += 1
            }
        }
        guard !changes.isEmpty else { return 0 }
        replaceRecords(records)
        persist(changes)
        return added
    }

    /// Listeyi sıralar, dizini ve filtre seçeneklerini yeniden kurar.
    func replaceRecords(_ updated: [PromptRecord]) {
        records = updated.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
        indexByID = Dictionary(uniqueKeysWithValues: records.enumerated().map { ($1.id, $0) })
        projects = Set(records.map(\.project)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        models = Set(records.map(\.modelLabel)).sorted()
        // Seçili seçenek artık yoksa (son kaydı silindi) filtre boş listeye kilitlenmesin.
        if let project = filter.project, !projects.contains(project) { filter.project = nil }
        if let model = filter.model, !models.contains(model) { filter.model = nil }
        refilter()
    }

    func record(_ id: String) -> PromptRecord? {
        indexByID[id].map { records[$0] }
    }

    /// Kayıtları yerinde günceller (etiketleme); sıra değişmez.
    func update(_ ids: some Sequence<String>, _ mutate: (inout PromptRecord) -> Void) {
        var changes: [PromptLibraryChange] = []
        for id in ids {
            guard let index = indexByID[id] else { continue }
            let before = records[index]
            mutate(&records[index])
            if records[index] != before { changes.append(.upsert(records[index])) }
        }
        guard !changes.isEmpty else { return }
        refilter()
        persist(changes)
    }

    private func refilter() {
        visible = filter.apply(to: records)
    }

    // MARK: - Silme

    public func delete(_ id: String) {
        guard indexByID[id] != nil else { return }
        remove([id])
    }

    public func requestDeleteVisible() {
        guard !visible.isEmpty else { return }
        pendingDeletion = filter.isActive ? .visible(count: visible.count) : .all(count: records.count)
    }

    public func requestDeleteAll() {
        guard !records.isEmpty else { return }
        pendingDeletion = .all(count: records.count)
    }

    public func confirmDeletion() {
        guard let deletion = pendingDeletion else { return }
        pendingDeletion = nil
        switch deletion {
        case .visible:
            remove(Set(visible.map(\.id)))
        case .all:
            deleteEverything()
        }
    }

    /// Bir oturumun kütüphanedeki prompt sayısı.
    public func promptCount(inSession sessionID: String) -> Int {
        records.lazy.filter { $0.sessionID == sessionID }.count
    }

    /// Silinen sohbetin prompt'larını kütüphaneden de kaldırır (karar 153).
    public func removeSession(_ sessionID: String) {
        let ids = Set(records.lazy.filter { $0.sessionID == sessionID }.map(\.id))
        guard !ids.isEmpty else { return }
        remove(ids)
    }

    private func remove(_ ids: Set<String>) {
        deletedIDs.formUnion(ids)
        replaceRecords(records.filter { !ids.contains($0.id) })
        persist(ids.sorted().map { .delete(id: $0) })
    }

    /// Sıfırlama: kayıtlarla birlikte "sildiklerim" belleği de gider, böylece
    /// `Load All` her şeyi baştan getirebilir.
    private func deleteEverything() {
        taggingTask?.cancel()
        deletedIDs = []
        filter = PromptFilter()
        replaceRecords([])
        enqueueWrite { try await $0.reset() }
    }

    // MARK: - Disk

    /// Yazımlar sırayla gider: aynı kimliğin ekleme ve silme satırları günlüğe
    /// oluştukları sırada düşmek zorunda (son satır geçerlidir).
    private func enqueueWrite(_ operation: @escaping @Sendable (any PromptLibraryPersisting) async throws -> Void) {
        let previous = lastWrite
        lastWrite = Task { [persistence, toasts] in
            await previous?.value
            do {
                try await operation(persistence)
            } catch {
                toasts.show(.error, title: "Prompts", message: error.localizedDescription)
            }
        }
    }

    func persist(_ changes: [PromptLibraryChange]) {
        guard !changes.isEmpty else { return }
        enqueueWrite { try await $0.append(changes) }
    }

    func persistSettings() {
        let settings = settings
        enqueueWrite { try await $0.saveSettings(settings) }
    }

    /// Bekleyen yazımlar diske inene kadar bekler (kapanış ve testler).
    public func flush() async {
        await lastWrite?.value
    }
}
