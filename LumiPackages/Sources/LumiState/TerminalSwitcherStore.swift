import Foundation
import LumiKit
import Observation

/// ⌃Tab terminal değiştiricisi (karar 161 — Dia / Windows Alt+Tab paritesi).
///
/// ⌃ basılıyken her Tab seçimi en son kullanılan terminaller (`TerminalRecency`)
/// arasında bir ileri taşır; ⌃ bırakılınca seçili terminale geçilir. Hızlı bir
/// ⌃Tab hiç arayüz göstermeden bir önceki terminale döner — panel ancak ⌃
/// `revealDelay` kadar basılı kalırsa ya da Tab ikinci kez basılırsa açılır.
///
/// Store yalnız seçimi bilir; geçişin kendisi (route + odak + maximize)
/// `ShellContext.switchToTerminal`'dadır.
@MainActor
@Observable
public final class TerminalSwitcherStore {
    /// Panelin açılmadan önceki bekleme — hızlı ⌃Tab'da yanıp sönmesin.
    public static let revealDelay: Duration = .milliseconds(150)
    /// Önizlemede gösterilen en fazla satır (ekranın altı).
    public static let previewLineLimit = 18

    public struct Candidate: Identifiable, Equatable {
        public let meta: TerminalMeta
        /// Değiştirici açıldığı andaki ekranın son satırları.
        public let lines: [String]
        public var id: TerminalID { meta.id }
    }

    public private(set) var candidates: [Candidate] = []
    public private(set) var selectedIndex = 0
    /// Panel ekranda mı — `revealDelay` dolana kadar `false`.
    public private(set) var isVisible = false

    /// Değiştirici çalışıyor (⌃ hâlâ basılı); panel henüz görünmüyor olabilir.
    public var isActive: Bool { !candidates.isEmpty }

    public var selectedID: TerminalID? {
        candidates.indices.contains(selectedIndex) ? candidates[selectedIndex].id : nil
    }

    @ObservationIgnored private let recency: TerminalRecency
    @ObservationIgnored private let terminals: TerminalListStore
    @ObservationIgnored private let navigation: NavigationStore
    @ObservationIgnored private let screens: (any TerminalScreenReading)?
    @ObservationIgnored private var revealTask: Task<Void, Never>?

    public init(
        recency: TerminalRecency,
        terminals: TerminalListStore,
        navigation: NavigationStore,
        screens: (any TerminalScreenReading)? = nil
    ) {
        self.recency = recency
        self.terminals = terminals
        self.navigation = navigation
        self.screens = screens
    }

    // MARK: - Intent'ler

    /// ⌃Tab (`reverse` = ⌃⇧Tab). İlk basış değiştiriciyi başlatır, sonrakiler
    /// seçimi taşır ve paneli beklemeden açar.
    public func cycle(reverse: Bool) {
        guard isActive else {
            begin(reverse: reverse)
            return
        }
        move(by: reverse ? -1 : 1)
    }

    /// Ok tuşları; panel kapalıysa açar.
    public func move(by offset: Int) {
        guard isActive else { return }
        let count = candidates.count
        selectedIndex = ((selectedIndex + offset) % count + count) % count
        reveal()
    }

    /// Fare panelde bir karta geldi.
    public func select(_ id: TerminalID) {
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        selectedIndex = index
    }

    /// ⌃ bırakıldı / Return / tık: seçili terminal döner, değiştirici kapanır.
    @discardableResult
    public func commit() -> TerminalID? {
        let id = selectedID
        reset()
        return id
    }

    /// Esc ya da uygulama arka plana geçti.
    public func cancel() {
        reset()
    }

    // MARK: - İç işler

    private func begin(reverse: Bool) {
        let ids = orderedCandidateIDs()
        guard ids.count > 1 else { return }
        candidates = ids.compactMap { id in
            terminals.meta(for: id).map { Candidate(meta: $0, lines: previewLines(id)) }
        }
        guard candidates.count > 1 else {
            reset()
            return
        }
        // Terminal yüzeyindeyken baştaki kart bulunulan yerdir — ilk Tab bir
        // öncekine gider. Tasks/Remote gibi bir route'tayken baştaki kart
        // ekranda değildir; ilk Tab ona döner.
        let isOnCurrent = navigation.activeRoute.terminalScope != nil
        let first = isOnCurrent ? 1 : 0
        selectedIndex = reverse ? candidates.count - 1 : first
        scheduleReveal()
    }

    /// MRU sırası; aktif terminal (geçmişe girmeden önce bile) baştadır.
    private func orderedCandidateIDs() -> [TerminalID] {
        var ids = recency.alive { terminals.meta(for: $0) != nil }
        if let active = terminals.activeTerminalID, terminals.meta(for: active) != nil {
            ids.removeAll { $0 == active }
            ids.insert(active, at: 0)
        }
        return ids
    }

    private func previewLines(_ id: TerminalID) -> [String] {
        Array((screens?.screenLines(id) ?? []).suffix(Self.previewLineLimit))
    }

    private func scheduleReveal() {
        revealTask?.cancel()
        revealTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.revealDelay)
            guard !Task.isCancelled, let self, self.isActive else { return }
            self.isVisible = true
        }
    }

    private func reveal() {
        revealTask?.cancel()
        revealTask = nil
        isVisible = true
    }

    private func reset() {
        revealTask?.cancel()
        revealTask = nil
        candidates = []
        selectedIndex = 0
        isVisible = false
    }
}
