import Foundation
import LumiKit
import Observation

/// Gezinme geçmişinin bir durağı (karar 159): orta alanın route'u, o yüzeyde
/// seçili terminal ve sağ panelin sekmesi.
public struct NavigationLocation: Equatable, Sendable {
    public var route: WorkspaceRoute
    /// Yalnız terminal yüzeylerinde doludur; Tasks/Remote gibi route'larda
    /// arka planda korunan aktif terminal durağın parçası DEĞİLDİR.
    public var terminalID: TerminalID?
    public var toolsTab: ProjectToolsTab

    public init(route: WorkspaceRoute, terminalID: TerminalID?, toolsTab: ProjectToolsTab) {
        self.route = route
        self.terminalID = terminalID
        self.toolsTab = toolsTab
    }
}

/// Tarayıcı / Rider tarzı geri–ileri geçmişi (karar 159).
///
/// Farenin geri tuşu en son bulunulan durağa döner, ileri tuşu geri gidilen
/// yolu yeniden yürür; yeni bir yere gidilince ileri kolu düşer. Durak üç
/// şeyin anlık görüntüsüdür (`NavigationLocation`) — terminal seçimi, sol
/// üstteki görünümler (All Terminals / Custom View / Tasks / Remote / Prompts)
/// ve repo checkout'ları arasındaki route geçişi, sağ panel sekmesi.
///
/// **Kayıt.** Store'lar değişimi `noteChange()` ile haber verir; kayıt aynı
/// main-actor turunun SONUNA ertelenir ki tek kullanıcı eylemi (ör. Projects'ten
/// ajan seçimi = route + odak) tek durak üretsin. Geçmişin kendi uyguladığı
/// geçiş, vardığı yeri durağa yazdığı için yeniden kaydedilmez.
///
/// **Ölü duraklar.** Kapanmış terminal, silinmiş view ya da kaldırılmış
/// projenin durağı gezinirken atlanır ve geçmişten düşer.
@Observable
@MainActor
public final class NavigationHistory {
    public static let capacity = 50

    public private(set) var entries: [NavigationLocation] = []
    public private(set) var index = -1

    @ObservationIgnored private let navigation: NavigationStore
    @ObservationIgnored private let terminals: TerminalListStore
    @ObservationIgnored private let layout: LayoutStore
    @ObservationIgnored private var isCommitScheduled = false

    public init(navigation: NavigationStore, terminals: TerminalListStore, layout: LayoutStore) {
        self.navigation = navigation
        self.terminals = terminals
        self.layout = layout
    }

    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index >= 0 && index < entries.count - 1 }

    /// Şu an bulunulan yer.
    public var currentLocation: NavigationLocation {
        let route = navigation.activeRoute
        return NavigationLocation(
            route: route,
            terminalID: route.terminalScope == nil ? nil : terminals.activeTerminalID,
            toolsTab: layout.projectToolsTab
        )
    }

    // MARK: - Kayıt

    /// Açılış: geçmiş, yüklenen yerle başlar (ilk geri adımının dönecek yeri olsun).
    public func reset() {
        entries = [currentLocation]
        index = 0
    }

    /// Route / aktif terminal / sağ panel sekmesi değişti. Kayıt turun sonuna
    /// ertelenir; testler `flush()` ile hemen işletir.
    public func noteChange() {
        guard !isCommitScheduled else { return }
        isCommitScheduled = true
        Task { @MainActor [weak self] in self?.flush() }
    }

    /// Bekleyen değişimi geçmişe işler. Bulunulan yer son durakla aynıysa no-op.
    public func flush() {
        isCommitScheduled = false
        let location = currentLocation
        guard !entries.indices.contains(index) || entries[index] != location else { return }
        entries.removeSubrange((index + 1)...)
        entries.append(location)
        if entries.count > Self.capacity {
            entries.removeFirst(entries.count - Self.capacity)
        }
        index = entries.count - 1
    }

    // MARK: - Gezinme

    public func goBack() { step(-1) }
    public func goForward() { step(1) }

    private func step(_ direction: Int) {
        flush()
        let origin = currentLocation
        var candidate = index + direction
        while entries.indices.contains(candidate) {
            let target = entries[candidate]
            if isReachable(target) {
                apply(target)
                let landed = currentLocation
                if landed != origin {
                    entries[candidate] = landed
                    index = candidate
                    return
                }
            }
            // Ölü ya da bizi yerimizden oynatmayan durak: düşer, sıradakine bakılır.
            entries.remove(at: candidate)
            if direction < 0 {
                index -= 1
                candidate -= 1
            }
        }
    }

    private func isReachable(_ location: NavigationLocation) -> Bool {
        switch location.route {
        case .none:
            return false
        case .repo(let path):
            guard navigation.openTabs.contains(path) || !navigation.isLooseTerminalPath(path) else { return false }
        case .content(let id):
            if let view = id.customViewID, terminals.customViews.view(view) == nil { return false }
        }
        guard let id = location.terminalID else { return true }
        guard let meta = terminals.meta(for: id), let scope = location.route.terminalScope else { return false }
        return terminals.contains(meta, in: scope)
    }

    private func apply(_ location: NavigationLocation) {
        if navigation.activeRoute != location.route {
            if case .repo(let path) = location.route {
                navigation.openTab(path)
            } else {
                navigation.setRoute(location.route)
            }
        }
        if let id = location.terminalID, let scope = location.route.terminalScope {
            // `ShellContext.focusAgent` ile aynı: minimize edilmişse geri gelir,
            // yüzey maximize modundaysa solo kart hedefe döner (karar 82).
            let switchesMaximized = layout.maximizedTerminal(in: scope) != nil
            terminals.restoreAndFocus(id)
            if switchesMaximized { layout.maximize(id, in: scope) }
        }
        layout.setProjectToolsTab(location.toolsTab)
    }
}
