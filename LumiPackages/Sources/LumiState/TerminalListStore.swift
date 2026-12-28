import Foundation
import LumiKit
import Observation
import os

/// Terminal listesinin UI-yüzlü metadata store'u (design/03 §4).
/// Ham çıktı burada ASLA tutulmaz — yalnız TerminalMeta.
///
/// Değişmez kural: minimize edilmiş terminal asla odak alamaz;
/// tek istisna bildirim/bell tıklamasıdır ve `restoreAndFocus` üzerinden
/// (önce restore, sonra odak) akar.
@Observable
@MainActor
public final class TerminalListStore: StoreLifecycle {
    /// Teşhis izi (karar 83).
    private static let logger = LumiLog.logger("terminals")

    /// Tam liste. Bu özelliği OKUYAN her gözlemci, herhangi bir terminalin
    /// herhangi bir alanı değiştiğinde uyanır — görünümler onun yerine
    /// seçicileri (`terminals(in:)`, `meta(for:)`, `visibleIDs(in:)`…) okur:
    /// onlar yalnız yapıyı (`slots`) ve döndürdükleri terminallerin hücrelerini
    /// gözlemler (karar 207 — `TerminalListStore+Cells`).
    public private(set) var terminals: [TerminalMeta] = [] {
        didSet { syncCells() }
    }
    public private(set) var activeTerminalID: TerminalID? {
        didSet { syncActiveCell(previous: oldValue) }
    }
    public private(set) var minimizedIDs: Set<TerminalID> = []
    /// "Karar bekliyor" (izin promptu) sinyali — ephemeral, persist edilmez
    /// (status'ten ayrı sinyal).
    public private(set) var awaitingDecisionIDs: Set<TerminalID> = [] {
        didSet { syncFlagCells(changed: oldValue.symmetricDifference(awaitingDecisionIDs)) }
    }
    /// Feed akışı donmuş terminaller (design/00 Ek A §A.2-10) — ephemeral,
    /// persist EDİLMEZ: `TerminalMeta` formatı değişmez (karar 9).
    public private(set) var stalledIDs: Set<TerminalID> = [] {
        didSet { syncFlagCells(changed: oldValue.symmetricDifference(stalledIDs)) }
    }
    /// Listenin yapısal izi: sıra + kapsamı belirleyen alanlar. Durum / başlık /
    /// etkinlik değişimi bunu değiştirmez; yalnız `syncCells` yazar.
    public internal(set) var slots: [TerminalSlot] = []
    /// Terminal başına gözlemlenebilir hücreler (gözlenmeyen sözlük).
    @ObservationIgnored var cells: [TerminalID: TerminalCell] = [:]
    /// `terminals`'ın gözlem kaydı düşmeyen okuması: seçiciler bağımlılığı
    /// `slots` ve hücreler üzerinden kurar.
    var untrackedTerminals: [TerminalMeta] { _terminals }
    /// Karar 103: All Terminals görünümünün kendi kart sırası. Tam liste
    /// (`terminals`) repo görünümlerinin sırasıdır ve bundan etkilenmez.
    public private(set) var allArrangement = TerminalArrangement()
    /// Karar 135: kullanıcının seçtiği terminallerden oluşan view'lar.
    /// Mutasyonlar `TerminalListStore+CustomViews`'tadır.
    public internal(set) var customViews = CustomTerminalViews()

    /// Karar 24: açıkken working'e geçen terminal otomatik minimize edilir ve
    /// turn bitince / girdi beklenince otomatik restore edilir. Config aynası —
    /// composition root günceller.
    @ObservationIgnored public private(set) var autoMinimizeOnSend = false
    /// Yalnız BU özelliğin minimize ettikleri — elle minimize edilenler otomatik
    /// restore edilmez; elle restore takibi düşürür (kullanıcı niyeti kazanır).
    @ObservationIgnored private var autoMinimizedIDs: Set<TerminalID> = []

    @ObservationIgnored private var lastActiveByRepo: [String: TerminalID] = [:]
    /// Karar 135: view başına son aktif üye — view'a terminal açarken hedef
    /// checkout'u (çapa) verir.
    @ObservationIgnored var lastActiveByView: [CustomViewID: TerminalID] = [:]
    /// Karar 135: view'a açılan terminal store'a `.spawned` ile yansıyınca
    /// view'a katılır (store terminali tanımadan üyelik yazılmaz — kimlik
    /// eşlemesi onu ölü sayıp düşürürdü).
    @ObservationIgnored var pendingViewJoins: [TerminalID: CustomViewID] = [:]
    /// Arka planda açılan (telefon, hub controller'ı, Lumi araçları) ve henüz
    /// `.spawned` ile listeye girmemiş terminaller — `TerminalListStore+Selection`.
    @ObservationIgnored var backgroundSpawnIDs: Set<TerminalID> = []
    /// Terminal yüzeyinin şu an hangi kapsam için önde olduğu (Faz 4.9; karar
    /// 103'te repo → kapsam). Tab/route geçişinde eski kapsamı arkaya almanın
    /// tek kaynağıdır; `activeTerminalID` bundan ayrıdır (yüzey gizliyken de
    /// korunur).
    @ObservationIgnored private var surfaceScope: TerminalScope?
    /// Faz 6.3: orta alan bir terminal yüzeyinde DEĞİL. `surfaceScope` bilerek
    /// korunur (dönüşte aynı repoya foreground uygulanabilsin diye), ama yüzey
    /// arka plandadır — bu aradaki restore/spawn'lar terminali öne almaz.
    @ObservationIgnored private var isSurfaceDeactivated = false
    /// Kullanıcının kapattığı terminaller: exit kodu ne olursa olsun toast
    /// gösterilmez (kendi kill'imiz hata değildir). Tek atımlıdır.
    @ObservationIgnored private var userClosedIDs: Set<TerminalID> = []
    @ObservationIgnored private let service: any TerminalSessionControlling
    @ObservationIgnored private let toasts: ToastStore
    @ObservationIgnored private let consumer = EventConsumer(label: "terminals")

    public init(service: any TerminalSessionControlling, toasts: ToastStore) {
        self.service = service
        self.toasts = toasts
    }

    /// Config aynasının tek yazarı (kapsülleme, refactor 5.4) — bootstrap ve
    /// `configDidChange` buradan geçer.
    public func applyAutoMinimize(_ enabled: Bool) {
        autoMinimizeOnSend = enabled
    }

    /// Event tüketicisi canlı mı — `StoreLifecycle` sözleşmesinin
    /// gözlemlenebilir yüzü (kapanış sırası testleri için).
    public var isConsuming: Bool { consumer.isRunning }

    public func start() {
        consumer.start(service.events(), describe: Self.describe) { [weak self] event in
            self?.apply(event)
        }
    }

    public func stop() {
        consumer.stop()
    }

    // MARK: - Selector'lar

    public func terminals(in repoPath: String) -> [TerminalMeta] {
        observed(untrackedTerminals.filter { $0.repoPath == repoPath })
    }

    public func visibleTerminals(in repoPath: String) -> [TerminalMeta] {
        observed(untrackedTerminals.filter { $0.repoPath == repoPath && !minimizedIDs.contains($0.id) })
    }

    public func minimizedTerminals(in repoPath: String) -> [TerminalMeta] {
        observed(untrackedTerminals.filter { $0.repoPath == repoPath && minimizedIDs.contains($0.id) })
    }

    /// Karar 103: kapsamın terminalleri GÖRÜNTÜLENDİKLERİ sırayla — repo'da tam
    /// listenin sırası, All Terminals'ta `allArrangement`.
    public func terminals(in scope: TerminalScope) -> [TerminalMeta] {
        observed(orderedUntracked(in: scope))
    }

    /// Terminal kapsamın içinde mi. `.custom` üyeliği terminal kimliğine
    /// bağlıdır (karar 135) — saf `TerminalScope.contains` onu yanıtlamaz.
    public func contains(_ meta: TerminalMeta, in scope: TerminalScope) -> Bool {
        switch scope {
        case .repo, .all:
            return scope.contains(meta)
        case .custom(let id):
            _ = slots
            return customViews.members(of: id, among: untrackedTerminals).contains { $0.id == meta.id }
        }
    }

    public func visibleTerminals(in scope: TerminalScope) -> [TerminalMeta] {
        terminals(in: scope).filter { !minimizedIDs.contains($0.id) }
    }

    public func minimizedTerminals(in scope: TerminalScope) -> [TerminalMeta] {
        terminals(in: scope).filter { minimizedIDs.contains($0.id) }
    }

    /// Karar 100 "Mention in Chat" hedefleri: repo'daki ajan koşan terminaller
    /// (minimize edilmişler dahil). İlk eleman varsayılan hedeftir — aktif
    /// terminal, yoksa repo'nun son aktifi, yoksa listedeki sıra.
    public func mentionTargets(in repoPath: String) -> [TerminalMeta] {
        let agents = terminals(in: repoPath).filter { $0.provider != nil }
        let preferred = [activeTerminalID, lastActiveByRepo[repoPath]].compactMap { $0 }
        guard let first = preferred.first(where: { id in agents.contains { $0.id == id } }) else {
            return agents
        }
        return agents.filter { $0.id == first } + agents.filter { $0.id != first }
    }

    /// Metni terminalin prompt'una gönderMEDEN yapıştırır (karar 100).
    @discardableResult
    public func paste(_ text: String, into id: TerminalID) -> Bool {
        toasts.reporting {
            try self.service.write(id: id, text: PromptInjection.encodePaste(text))
        }
    }

    /// Metni prompt'a yapıştırıp GÖNDERİR (bracketed paste + CR) — prompt
    /// kuyruğunun enjeksiyonuyla aynı biçim (karar 155 `send_to_terminal`).
    @discardableResult
    public func submit(_ text: String, to id: TerminalID) -> Bool {
        toasts.reporting {
            try self.service.write(id: id, text: PromptInjection.encode(text))
        }
    }

    /// Tek tuş basar (karar 155 `press_key`): Esc turn'ü keser, `1`–`3` / oklar /
    /// Enter izin ya da soru menüsünü cevaplar.
    @discardableResult
    public func press(_ key: TerminalKey, in id: TerminalID) -> Bool {
        toasts.reporting {
            try self.service.write(id: id, text: key.sequence)
        }
    }

    /// Ham tuş dizisi (karar 211): chat'in Claude TUI'sinde gezinmesi — menü
    /// rakamı, ⇧⇥, ⌃U. Metin için `paste` kullanılır.
    @discardableResult
    public func write(keys: String, to id: TerminalID) -> Bool {
        toasts.reporting {
            try self.service.write(id: id, text: keys)
        }
    }

    /// Dosya yollarını sürükle-bırakla aynı biçimde (quote'lu, CR'sız) yazar —
    /// Claude Code görsel yolunu `[Image #N]` eki yapar (karar 192, karar 143 ek).
    @discardableResult
    public func insertFilePaths(_ paths: [String], into id: TerminalID) -> Bool {
        toasts.reporting {
            try self.service.write(id: id, text: ShellQuoting.joinedPaths(paths))
        }
    }

    /// Karar 192: ön planda bu ajan koşuyor mu; `nil` = okunamadı.
    public func isAgentInForeground(_ id: TerminalID, provider: AgentProvider) async -> Bool? {
        await service.isAgentInForeground(id, provider: provider)
    }

    public func isMinimized(_ id: TerminalID) -> Bool {
        minimizedIDs.contains(id)
    }

    /// Terminal donmuş mu (feed watchdog sinyali). Kart header'ındaki rozet
    /// bunu okur — siyah/boş kart yerine görünür durum.
    public func isStalled(_ id: TerminalID) -> Bool {
        cell(for: id)?.isStalled ?? false
    }

    public var totalCount: Int {
        slots.count
    }

    public func meta(for id: TerminalID) -> TerminalMeta? {
        cell(for: id)?.meta
    }

    // MARK: - Intent'ler

    /// Açılan terminalin meta'sı döner (Lumi araçları kimliği bildirir —
    /// karar 155); hata toast olur ve `nil` döner.
    @discardableResult
    public func spawn(
        in repoPath: String,
        command: String? = nil,
        task: String? = nil,
        environment: [String: String] = [:],
        joining view: CustomViewID? = nil,
        inBackground: Bool = false
    ) -> TerminalMeta? {
        var spawned: TerminalMeta?
        toasts.reporting {
            spawned = try self.service.spawn(
                repoPath: repoPath, task: task, command: command, environment: environment
            )
        }
        if let view, let spawned {
            pendingViewJoins[spawned.id] = view
        }
        if inBackground, let spawned { noteBackgroundSpawn(spawned.id) }
        return spawned
    }

    public func close(_ id: TerminalID) {
        userClosedIDs.insert(id)
        let didKill = toasts.reporting {
            try self.service.kill(id: id)
        }
        if !didKill {
            userClosedIDs.remove(id)
            // Karar 83: store ile servis ayrışmışsa (hayalet kart) burada görünür.
            Self.logger.log(
                "close failed for \(LumiLog.short(id), privacy: .public): store=[\(Self.ids(self.terminals), privacy: .public)] service=[\(Self.ids(self.service.terminals), privacy: .public)] active=\(LumiLog.short(self.activeTerminalID), privacy: .public)"
            )
        }
    }

    /// Karar 97 elle sıralama: iki terminal tam listede birbirinin yerine
    /// geçer; aradaki (minimize edilmiş dahil) hiçbir terminal kıpırdamaz —
    /// gizli terminal geri açılınca kendi yerine döner. Farklı repo'lar
    /// arasında takas yapılmaz.
    public func swap(_ first: TerminalID, _ second: TerminalID) {
        guard first != second,
              let firstIndex = terminals.firstIndex(where: { $0.id == first }),
              let secondIndex = terminals.firstIndex(where: { $0.id == second }),
              terminals[firstIndex].repoPath == terminals[secondIndex].repoPath else { return }
        terminals.swapAt(firstIndex, secondIndex)
        onOrderChanged?()
    }

    /// Takasın kapsamlı hâli (karar 103): repo'da tam listede takas (yukarıdaki
    /// kural), All Terminals'ta yalnız o görünümün sırasında — repo sınırı
    /// yoktur ve proje görünümlerinin sırası değişmez.
    public func swap(_ first: TerminalID, _ second: TerminalID, in scope: TerminalScope) {
        switch scope {
        case .repo(let repoPath):
            guard meta(for: first)?.repoPath == repoPath else { return }
            swap(first, second)
        case .all:
            guard allArrangement.swap(first, second, among: terminals) else { return }
            onOrderChanged?()
        case .custom(let id):
            guard customViews.swap(first, second, in: id, among: terminals) else { return }
            onOrderChanged?()
        }
    }

    /// Karar 103: açılışta diskteki All Terminals sırası (`persistedKeys`)
    /// kurulur. Resume spawn'larından ÖNCE çağrılır ki doğan oturumlar eski
    /// yerlerine otursun; o ana dek doğmuş terminaller sona dizilir.
    public func restoreAllArrangement(_ keys: [String]) {
        var restored = TerminalArrangement(restoring: keys)
        restored.pin(terminals)
        allArrangement = restored
    }

    public func closeAll(in repoPath: String) {
        for meta in terminals(in: repoPath) {
            close(meta.id)
        }
    }

    /// setActiveTerminal paritesi: id map'te olmasa bile set edilir
    /// (yeni spawn henüz yansımamış olabilir); minimize edilmişe odak verilmez.
    public func focus(_ id: TerminalID?) {
        guard let id else {
            activeTerminalID = nil
            service.setFocused(nil)
            onActiveTerminalChanged?()
            return
        }
        guard !minimizedIDs.contains(id) else { return }
        if meta(for: id) == nil {
            // Karar 83: listede olmayan kimliğe odak (bayat bildirim/aktif id şüphesi).
            Self.logger.log("focus on id not in store: \(LumiLog.short(id), privacy: .public)")
        }
        activeTerminalID = id
        if let meta = meta(for: id) {
            lastActiveByRepo[meta.repoPath] = id
            rememberActiveMember(meta)
        }
        service.setFocused(id)
        onActiveTerminalChanged?()
    }

    /// Orta alanın terminal yüzeyini gösteren/gizleyen TEK intent (Faz 4.9).
    ///
    /// Üç odak otoritesi (`activeTerminalID` / `statusMachine.focused` /
    /// AppKit first responder) burada birleşir: yüzey gizlenince servise
    /// `setFocused(nil)` gider — ekranda olmayan terminal "odaklı" sayılmaz,
    /// `waitingUnseen` doğru yükselir ve karar 24 auto-minimize'ı bozulmaz —
    /// ama `activeTerminalID` KORUNUR, böylece dönüşte aynı terminal geri
    /// odaklanır. Route değişimi (Faz 6.3) ve tab geçişi aynı intent'i kullanır.
    public func setTerminalSurfaceVisible(_ visible: Bool, in repoPath: String) {
        setTerminalSurfaceVisible(visible, in: .repo(repoPath))
    }

    /// Kapsamlı hâli (karar 103): `.all` servisin "tüm terminaller" kanalına
    /// (`repoPath == nil`) iner; `.custom` üyeler terminal başına geçer (karar 135).
    public func setTerminalSurfaceVisible(_ visible: Bool, in scope: TerminalScope) {
        let state: TerminalSurfaceState = visible ? .foreground : .background
        if case .custom = scope {
            for meta in terminals(in: scope) {
                service.setSurfaceState(state, for: meta.id)
            }
        } else {
            service.setSurfaceState(state, in: scope.repoPath)
        }
        guard visible else {
            service.setFocused(nil)
            return
        }
        // Toplu foreground minimize kartları ayırmaz; ekranda olmayan kart 16 ms
        // akışa geçmesin diye niyeti geri yazılır (All Terminals'ta bu TÜM
        // projelerin minimize kartları demektir).
        for meta in terminals(in: scope) where minimizedIDs.contains(meta.id) {
            service.setSurfaceState(.minimized, for: meta.id)
        }
        guard let active = activeTerminalID,
              let activeMeta = meta(for: active), contains(activeMeta, in: scope),
              !minimizedIDs.contains(active) else { return }
        service.setFocused(active)
    }

    /// Faz 6.3 route geçişi: aktif yüzey arka plana alınır. Hangi kapsamın
    /// önde olduğu KORUNUR — aynı kapsama dönüşte `activateSurface`
    /// foreground'u yeniden uygular (idempotent tur).
    public func deactivateSurface() {
        guard let scope = surfaceScope, !isSurfaceDeactivated else { return }
        isSurfaceDeactivated = true
        setTerminalSurfaceVisible(false, in: scope)
    }

    /// Minimize: aktifse görünür komşuya proaktif odak kayar.
    public func minimize(_ id: TerminalID) {
        guard let meta = meta(for: id) else { return }
        let repoPath = meta.repoPath
        minimizedIDs.insert(id)
        // Karar 24 akışı dahil: gizlenen kart arka plan politikasına düşer
        // (coalescer 100ms + onBlur) — "görünmüyor ama odaklı" hâli kalmaz.
        service.setSurfaceState(.minimized, for: id)
        if activeTerminalID == id {
            let visibleBefore = terminals(in: neighborScope(for: meta)).filter {
                $0.id == id || !minimizedIDs.contains($0.id)
            }
            focus(Self.neighborID(closing: id, among: visibleBefore))
        }
        if lastActiveByRepo[repoPath] == id {
            lastActiveByRepo[repoPath] = visibleTerminals(in: repoPath).first?.id
        }
    }

    /// Restore odaklamaz — odaklı restore yalnız bildirim/bell tıklamasıyla.
    /// Yüzey öne alınır ama odak verilmez (`setSurfaceState` odağı servisin
    /// kendi otoritesinden okur). Arka plandaki tab'da restore edilen terminal
    /// (karar 24 otomatik restore'u her repoda çalışır) ekrana dönmediği için
    /// arka plan politikasında kalır; tab'a geçişte `activateRepo` öne alır.
    public func restore(_ id: TerminalID) {
        minimizedIDs.remove(id)
        autoMinimizedIDs.remove(id)
        guard let meta = meta(for: id), isSurfaceForeground(meta) else { return }
        service.setSurfaceState(.foreground, for: id)
    }

    /// Terminal aktif, minimize değil ve yüzeyi önde mi (karar 145: bildirim
    /// atlanır). Pencere odağı bu sorunun parçası değildir.
    public func isFocusedOnSurface(_ id: TerminalID) -> Bool {
        guard activeTerminalID == id, !minimizedIDs.contains(id), let meta = meta(for: id) else { return false }
        return isSurfaceForeground(meta)
    }

    /// Terminal yüzeyi şu an bu terminal için önde mi. Henüz hiçbir yüzey
    /// aktive edilmediyse (bootstrap penceresi) kısıtlama uygulanmaz.
    private func isSurfaceForeground(_ meta: TerminalMeta) -> Bool {
        guard !isSurfaceDeactivated else { return false }
        return surfaceScope.map { contains(meta, in: $0) } ?? true
    }

    /// Odak kaydığında komşu adaylarının kapsamı: All Terminals ya da terminalin
    /// üyesi olduğu bir Custom View öndeyse ekranda yan yana duran kartlar o
    /// yüzeyindir; aksi hâlde odak başka repo'ya atlamaz (Electron paritesi).
    private func neighborScope(for meta: TerminalMeta) -> TerminalScope {
        guard let scope = surfaceScope, !isSurfaceDeactivated, scope.repoPath == nil,
              contains(meta, in: scope) else { return .repo(meta.repoPath) }
        return scope
    }

    /// Bildirim tıklaması istisnası: önce restore, sonra odak.
    public func restoreAndFocus(_ id: TerminalID) {
        restore(id)
        focus(id)
    }

    /// Tab değişimi yan etkisi: repo'nun lastActive'i geçerli ve
    /// görünürse o, değilse ilk görünür, hiç yoksa nil.
    ///
    /// Faz 4.9 davranış düzeltmesi: eski reponun terminalleri artık gerçekten
    /// arkaya alınır (`onBlur` + 100ms). Önceden yalnız SwiftUI detach'i
    /// coalescer aralığını genişletiyor, odak bayrağı eski repoda takılı
    /// kalıyordu. Yüzey geçişi odak seçiminden ÖNCE yapılır: o an
    /// `activeTerminalID` hâlâ eski repoya aittir, dolayısıyla foreground
    /// geçişi odağı yeniden yaymaz — odağı aşağıdaki tek `focus` çağrısı verir.
    public func activateRepo(_ repoPath: String) {
        activateSurface(.repo(repoPath))
    }

    /// Karar 103: yüzeyi bir kapsama alır. All Terminals'a geçişte önceki repo
    /// arkaya ALINMAZ — zaten yeni kapsamın içindedir; tersi yönde (All →
    /// repo) önce hepsi arkaya alınır, sonra yalnız seçilen repo öne gelir.
    public func activateSurface(_ scope: TerminalScope) {
        if let previous = surfaceScope, previous != scope, scope != .all, !isSurfaceDeactivated {
            setTerminalSurfaceVisible(false, in: previous)
        }
        isSurfaceDeactivated = false
        surfaceScope = scope
        setTerminalSurfaceVisible(true, in: scope)

        focus(lastActiveVisible(in: scope))
    }

    /// Repo'nun son aktif görünür terminali; yoksa ilk görünür terminal.
    public func lastActiveVisible(in repoPath: String) -> TerminalID? {
        let visible = visibleTerminals(in: repoPath)
        if let last = lastActiveByRepo[repoPath], visible.contains(where: { $0.id == last }) {
            return last
        }
        return visible.first?.id
    }

    /// Kapsamlı hâli (karar 103). All Terminals'ta "son aktif" global aktif
    /// terminaldir — hangi projede olursa olsun ekrandadır.
    public func lastActiveVisible(in scope: TerminalScope) -> TerminalID? {
        switch scope {
        case .repo(let repoPath):
            return lastActiveVisible(in: repoPath)
        case .all, .custom:
            let visible = visibleTerminals(in: scope)
            if let active = activeTerminalID, visible.contains(where: { $0.id == active }) {
                return active
            }
            if let view = scope.customViewID, let last = lastActiveByView[view],
               visible.contains(where: { $0.id == last }) {
                return last
            }
            return visible.first?.id
        }
    }

    // MARK: - Klavye navigasyonu (görünür küme, aynı kapsam)

    public func focusIndex(_ index: Int, in repoPath: String) {
        focusIndex(index, in: .repo(repoPath))
    }

    public func focusNext(in repoPath: String) {
        stepFocus(in: .repo(repoPath), offset: 1)
    }

    public func focusPrevious(in repoPath: String) {
        stepFocus(in: .repo(repoPath), offset: -1)
    }

    /// Karar 103: indeks ekranda görünen kart sırasına vurur — All Terminals'ta
    /// o görünümün kendi sırası.
    public func focusIndex(_ index: Int, in scope: TerminalScope) {
        guard let id = terminalID(atVisibleIndex: index, in: scope) else { return }
        focus(id)
    }

    public func focusNext(in scope: TerminalScope) {
        stepFocus(in: scope, offset: 1)
    }

    public func focusPrevious(in scope: TerminalScope) {
        stepFocus(in: scope, offset: -1)
    }

    private func stepFocus(in scope: TerminalScope, offset: Int) {
        guard let id = visibleNeighbor(offset: offset, in: scope) else { return }
        focus(id)
    }

    // MARK: - Karar 191: terminal başına Claude hesabı

    /// Servisin meta'sı (bayraklar ve oturum kimliği oradadır) — yoksa store'unki.
    public func liveMeta(_ id: TerminalID) -> TerminalMeta? {
        service.terminals.first { $0.id == id } ?? terminals.first { $0.id == id }
    }

    /// Turn sürüyor ya da karar bekliyor: yeniden başlatma onu keser.
    public func isBusyForRestart(_ id: TerminalID) -> Bool {
        awaitingDecisionIDs.contains(id) || liveMeta(id)?.status == .working
    }

    /// Terminalin claude'unu verilen hesapla yeniden başlatır (kart yerinde kalır).
    public func restartClaude(_ id: TerminalID, claudeConfigDirectory: String?, continuesSession: Bool) async throws {
        try await service.restartClaude(
            id: id, claudeConfigDirectory: claudeConfigDirectory, continuesSession: continuesSession
        )
    }

    // MARK: - Teşhis izi (karar 83)

    nonisolated static func ids(_ metas: [TerminalMeta]) -> String {
        metas.map { LumiLog.short($0.id) }.joined(separator: ",")
    }

    /// Log satırı için olayın kısa tarifi: tür + kısa kimlik, payload YOK.
    nonisolated static func describe(_ event: TerminalEvent) -> String {
        switch event {
        case .spawned(let meta):
            return "spawned \(LumiLog.short(meta.id)) in \((meta.repoPath as NSString).lastPathComponent)"
        case .exited(let id, let code):
            return "exited \(LumiLog.short(id)) code \(code)"
        case .statusChanged(let id, let status):
            return "status \(LumiLog.short(id)) \(status.rawValue)"
        case .titleChanged(let id, _):
            return "title \(LumiLog.short(id))"
        case .providerChanged(let id, let provider):
            return "provider \(LumiLog.short(id)) \(provider.map { $0.rawValue } ?? "nil")"
        case .codexSessionIDChanged(let id, _):
            return "codexSessionID \(LumiLog.short(id))"
        case .claudeSessionIDChanged(let id, _):
            return "claudeSessionID \(LumiLog.short(id))"
        case .claudeLaunchArgumentsChanged(let id):
            return "claudeLaunchArguments \(LumiLog.short(id))"
        case .claudeAccountChanged(let id, _):
            return "claudeAccount \(LumiLog.short(id))"
        case .awaitingDecisionChanged(let id, let awaiting):
            return "awaitingDecision \(LumiLog.short(id)) \(awaiting)"
        case .interruptInferred(let id):
            return "interruptInferred \(LumiLog.short(id))"
        case .bell(let id):
            return "bell \(LumiLog.short(id))"
        case .writeFailed(let id, let errno):
            return "writeFailed \(LumiLog.short(id)) errno \(errno)"
        case .stalled(let id, let stalled):
            return "stalled \(LumiLog.short(id)) \(stalled)"
        case .viewFocused(let id):
            return "viewFocused \(LumiLog.short(id))"
        case .linkActivated(let activation):
            return "linkActivated \(LumiLog.short(activation.terminalID))"
        }
    }

    // MARK: - Event uygulama (testler doğrudan sürebilsin diye internal)

    /// Karar 57: terminalde link tıklandı. Composition root bunu
    /// `TerminalLinkActionStore`'a bağlar; bağlanmazsa sinyal sessizce düşer.
    @ObservationIgnored public var onLinkActivated: ((TerminalLinkActivation) -> Void)?
    /// Karar 97: elle sıralama değişti. Servis olayı doğmadığı için resume
    /// checkpoint'i (karar 90) bu kanaldan tetiklenir.
    @ObservationIgnored public var onOrderChanged: (() -> Void)?
    /// Karar 135: boş kalan view'lar silindi — açık route'u ve yerleşimini
    /// temizlemek composition root'un işidir (store navigasyonu tanımaz).
    @ObservationIgnored public var onCustomViewsRemoved: (([CustomViewID]) -> Void)?
    /// Karar 136: aktif terminal değişti — sağ panelin hedefi (All Terminals /
    /// Custom View'da seçili terminalin checkout'u) yeniden hesaplanır.
    @ObservationIgnored public var onActiveTerminalChanged: (() -> Void)?
    /// Karar 195: terminal listeye girdi — chat görünümünün varsayılanı
    /// (`TerminalChatStore.terminalSpawned`) composition root'ta buna bağlanır.
    @ObservationIgnored public var onSpawned: ((TerminalMeta) -> Void)?

    /// Karar 214: listeye işlenmiş her olay — chat kuyruğu tur bitişini,
    /// kesmeyi ve kapanışı buradan öğrenir (composition root bağlar).
    @ObservationIgnored public var onEvent: ((TerminalEvent) -> Void)?

    func apply(_ event: TerminalEvent) {
        defer { onEvent?(event) }
        applyToList(event)
        if Self.affectsArrangement(event) {
            allArrangement.pin(terminals)
            pinCustomViews()
        }
        if case .spawned(let meta) = event {
            joinPendingView(meta.id)
        }
    }

    /// Karar 103: All Terminals sırasının kimlik eşlemesini değiştiren olaylar —
    /// küme değişimi ve resume kimliği değişimi (`TerminalArrangement.pin`).
    static func affectsArrangement(_ event: TerminalEvent) -> Bool {
        switch event {
        case .spawned, .exited, .codexSessionIDChanged, .claudeSessionIDChanged:
            return true
        case .statusChanged, .titleChanged, .providerChanged, .awaitingDecisionChanged, .bell,
             .claudeLaunchArgumentsChanged, .claudeAccountChanged,
             .writeFailed, .stalled, .viewFocused, .linkActivated, .interruptInferred:
            return false
        }
    }

    private func applyToList(_ event: TerminalEvent) {
        switch event {
        case .spawned(let meta):
            terminals.append(meta)
            // Spawn eden path açıkça odaklar (store sözleşmesi); arka planda
            // açılan terminal seçili olanın yerini almaz.
            if takesSelectionAtBirth(meta.id) { focus(meta.id) }
            onSpawned?(meta)
        case .exited(let id, let code):
            let name = meta(for: id)?.name ?? "Terminal"
            let wasUserClose = userClosedIDs.remove(id) != nil
            remove(id)
            if !wasUserClose, Self.isFailureExit(code) {
                toasts.show(.error, title: name, message: "Terminal exited with code \(code)")
            }
        case .statusChanged(let id, let status):
            // Karar 49: sidebar ajan satırındaki "9m / 2h" etiketi son durum
            // değişiminden ölçülür; aynı durumun tekrarı saati ilerletmez.
            let now = Date()
            update(id) { meta in
                if meta.status != status { meta.statusChangedAt = now }
                meta.status = status
            }
            applyAutoMinimize(id, status: status)
        case .titleChanged(let id, let title):
            update(id) { $0.oscTitle = title }
        case .providerChanged(let id, let provider):
            // Karar 45: kart header'ındaki kimlik ikonu (Claude / Codex / shell).
            update(id) { $0.provider = provider }
        case .codexSessionIDChanged(let id, let sessionID):
            // Karar 90: store'daki meta kopyası servisle aynı thread kimliğini taşısın.
            update(id) { $0.codexSessionID = sessionID }
        case .claudeSessionIDChanged(let id, let sessionID):
            // Karar 94: `/clear` sonrası store kopyası da yeni konuşmayı taşısın.
            // Karar 140: elle başlatılan claude'un kimliği gelir / çıkınca düşer.
            update(id) { $0.claudeSessionID = sessionID }
        case .claudeLaunchArgumentsChanged:
            // Karar 141: bayraklar yalnız resume'un işi (servis meta'sından okunur).
            break
        case .claudeAccountChanged(let id, let directory):
            // Karar 191: kart yerinde kalır, yalnız hesabı değişir.
            update(id) { $0.claudeConfigDir = directory }
        case .awaitingDecisionChanged(let id, let awaiting):
            if awaiting {
                awaitingDecisionIDs.insert(id)
                // İzin promptu da "girdi bekliyor"dur (karar 24) — status
                // working'de kalsa bile otomatik minimize edilen geri açılır.
                if autoMinimizedIDs.contains(id) {
                    restore(id)
                }
            } else {
                awaitingDecisionIDs.remove(id)
            }
        case .writeFailed(let id, let errno):
            // Karar 5: ölü PTY'ye yazım sessizce yutulmaz
            toasts.show(
                .error,
                title: meta(for: id)?.name ?? "Terminal",
                message: "Write failed (errno \(errno))"
            )
        case .stalled(let id, let stalled):
            // Ephemeral donma sinyali: yalnız rozet; status/odak etkilenmez.
            if stalled {
                stalledIDs.insert(id)
            } else {
                stalledIDs.remove(id)
            }
        case .viewFocused(let id):
            // Terminal NSView'ına tıklama: store odağı senkronlanır. `focus`
            // kuralları aynen geçerli (minimize edilmiş odak alamaz).
            focus(id)
        case .interruptInferred:
            // Karar 104: yalnız remote turn-status'ü içindir; status ayrıca akar.
            break
        case .linkActivated(let activation):
            // Karar 57: hedef çözümlemesi ve eylemler link store'unda; burada
            // yalnız kanal köprülenir (repo/workspace bilgisi bu store'da yok).
            onLinkActivated?(activation)
        case .bell(let id):
            // Emülatör BEL karakteri — status-güdümlü bell'ler ayrıca
            // NotificationService'ten gelir
            if let meta = meta(for: id) {
                toasts.show(.bell, title: meta.name, message: "Bell", terminalID: id)
            }
        }
    }

    /// Kullanıcıya bildirilecek çıkışlar: sıfır olmayan ve kill sinyalinden
    /// (SIGHUP/SIGTERM/SIGKILL → 128+signo) doğmayan kodlar. Negatif kod
    /// "çözülemedi" demektir (PTYProcess.exitCode) — gürültü yapılmaz.
    static let normalExitCodes: Set<Int32> = [0, 128 + 1, 128 + 15, 128 + 9]

    static func isFailureExit(_ code: Int32) -> Bool {
        code > 0 && !normalExitCodes.contains(code)
    }

    /// Karar 24: working → otomatik minimize (yalnız toggle açıkken ve zaten
    /// minimize değilken); diğer tüm durumlar (waiting-*/idle/error) turn'ün
    /// bittiği ya da girdi beklendiği anlamına gelir → otomatik minimize edilen
    /// restore edilir. Restore branch'i toggle'a bakmaz — özellik kapatılsa bile
    /// önceden gizlenen terminal minimize'da mahsur kalmaz. Odak verilmez
    /// (odaklı restore yalnız bildirim tıklamasıyla).
    private func applyAutoMinimize(_ id: TerminalID, status: TerminalStatus) {
        if status == .working {
            guard autoMinimizeOnSend, !minimizedIDs.contains(id) else { return }
            minimize(id)
            autoMinimizedIDs.insert(id)
        } else if autoMinimizedIDs.contains(id) {
            restore(id)
        }
    }

    private func update(_ id: TerminalID, _ mutate: (inout TerminalMeta) -> Void) {
        guard let index = terminals.firstIndex(where: { $0.id == id }) else { return }
        var copy = terminals[index]
        mutate(&copy)
        // Karar 199: eşit değeri yazmak da `terminals` gözlemcilerini uyandırır.
        guard copy != terminals[index] else { return }
        terminals[index] = copy
    }

    /// Kapanışta komşu odaklama (Electron paritesi): silmeden ÖNCE hesaplanır;
    /// adaylar aynı repo'nun görünür terminalleridir — odak başka repo'ya atlamaz.
    private func remove(_ id: TerminalID) {
        guard let index = terminals.firstIndex(where: { $0.id == id }) else {
            Self.logger.log("remove: \(LumiLog.short(id), privacy: .public) not in store (count \(self.terminals.count))")
            return
        }
        let repoPath = terminals[index].repoPath

        if activeTerminalID == id {
            let candidates = terminals(in: neighborScope(for: terminals[index])).filter {
                $0.id == id || !minimizedIDs.contains($0.id)
            }
            let neighbor = Self.neighborID(closing: id, among: candidates)
            activeTerminalID = neighbor
            if let neighbor {
                // All Terminals'ta komşu başka projede olabilir (karar 103).
                lastActiveByRepo[meta(for: neighbor)?.repoPath ?? repoPath] = neighbor
                service.setFocused(neighbor)
            } else {
                service.setFocused(nil)
            }
            onActiveTerminalChanged?()
        }

        if lastActiveByRepo[repoPath] == id {
            let remaining = terminals.filter {
                $0.repoPath == repoPath && $0.id != id && !minimizedIDs.contains($0.id)
            }
            if let first = remaining.first {
                lastActiveByRepo[repoPath] = first.id
            } else {
                lastActiveByRepo.removeValue(forKey: repoPath)
            }
        }

        minimizedIDs.remove(id)
        autoMinimizedIDs.remove(id)
        awaitingDecisionIDs.remove(id)
        stalledIDs.remove(id)
        pendingViewJoins.removeValue(forKey: id)
        terminals.remove(at: index)
    }

    /// Komşu kuralı: önceki; ilk kapanıyorsa sonraki; id listede
    /// yoksa ilki; liste boşsa nil. `candidates` kapanan terminali İÇERİR.
    static func neighborID(closing id: TerminalID, among candidates: [TerminalMeta]) -> TerminalID? {
        let others = candidates.filter { $0.id != id }
        guard !others.isEmpty else { return nil }
        guard let index = candidates.firstIndex(where: { $0.id == id }) else {
            return others.first?.id
        }
        if index > 0 {
            return candidates[index - 1].id
        }
        return others.first?.id
    }
}
