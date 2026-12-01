import Foundation
import LumiKit

/// Bir terminale GİTMENİN tek kural seti (karar 51/82/103/108/135/159/161).
///
/// Önceden aynı "minimize ise geri getir, odakla, yüzey maximize modundaysa
/// solo kartı hedefe çevir" dizisi üç yerde ayrı ayrı yazılıydı
/// (`ShellContext.focusAgent`, `NavigationHistory.apply`, toast/bildirim
/// tıklaması) ve bildirim tıklaması yüzeyi hiç değiştirmiyordu: başka bir
/// checkout'taki ya da Tasks/Remote'tayken gelen "Claude finished" toast'ına
/// tıklamak ekranda olmayan bir terminale odak veriyordu. Kurallar artık
/// LumiState'te, view'sız test edilir; `ShellContext` ve AppKit köprüleri
/// yalnız çağırır.
///
/// Durum tutmaz — üç store'un üstünde saf bir intent katmanıdır.
@MainActor
public struct TerminalNavigator {
    private let navigation: NavigationStore
    private let terminals: TerminalListStore
    private let layout: LayoutStore

    public init(navigation: NavigationStore, terminals: TerminalListStore, layout: LayoutStore) {
        self.navigation = navigation
        self.terminals = terminals
        self.layout = layout
    }

    /// Projects ajan satırı (karar 51/108/135): açık Custom View'ın üyesi
    /// view'dan çıkmadan öne gelir; diğerleri kendi checkout'una, serbest
    /// terminal All Terminals'a gider (`NavigationStore.openTerminalSurface`).
    /// All Terminals'tayken checkout terminali seçmek o repo'ya geçer (karar 103).
    public func goToAgent(_ meta: TerminalMeta) {
        if !isMemberOfActiveCustomView(meta) {
            navigation.openTerminalSurface(for: meta.repoPath)
        }
        focusOnActiveSurface(meta.id)
    }

    /// ⌃Tab seçimi (karar 161), toast ve bildirim tıklaması: terminal açık
    /// yüzeyde (repo / All Terminals / Custom View) zaten varsa yüzey
    /// değişmez; yoksa `goToAgent` yoluyla kendi yüzeyine gidilir. Kapanmış
    /// terminal için hiçbir şey yapılmaz.
    public func reveal(_ id: TerminalID) {
        guard let meta = terminals.meta(for: id) else { return }
        if let scope = navigation.activeRoute.terminalScope, terminals.contains(meta, in: scope) {
            focus(id, on: scope)
        } else {
            goToAgent(meta)
        }
    }

    /// Aktif yüzeyde odak (yüzey yoksa no-op).
    public func focusOnActiveSurface(_ id: TerminalID) {
        guard let scope = navigation.activeRoute.terminalScope else { return }
        focus(id, on: scope)
    }

    /// Minimize edilmişse geri getirir ve odaklar; yüzey maximize modundaysa
    /// solo kart hedefe döner (karar 82).
    public func focus(_ id: TerminalID, on scope: TerminalScope) {
        let switchesMaximized = layout.maximizedTerminal(in: scope) != nil
        terminals.restoreAndFocus(id)
        if switchesMaximized { layout.maximize(id, in: scope) }
    }

    private func isMemberOfActiveCustomView(_ meta: TerminalMeta) -> Bool {
        guard let view = navigation.activeRoute.terminalScope?.customViewID else { return false }
        return terminals.contains(meta, in: .custom(view))
    }
}

public extension SharedStores {
    /// AppKit köprülerinin (bildirim tıklaması) `ShellContext`'siz kapısı.
    var terminalNavigator: TerminalNavigator {
        TerminalNavigator(navigation: navigation, terminals: terminals, layout: layout)
    }
}
