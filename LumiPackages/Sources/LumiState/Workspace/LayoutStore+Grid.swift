import Foundation
import LumiKit

/// Terminal yüzeyi başına grid yerleşimi, maximize/solo, Edit modu ve
/// yüzey kayıtlarının düşürülmesi (kararlar 31, 97, 103, 135).
///
/// Karar 103: yüzeye bağlı durum `TerminalScope` ile anahtarlanır;
/// `in repoPath:` imzaları `.repo` kapsamının kısayoludur.
extension LayoutStore {
    // MARK: - Grid layout

    public func gridLayout(for repoPath: String?) -> GridLayout {
        guard let repoPath else { return Self.defaultGridLayout }
        return gridLayout(for: .repo(repoPath))
    }

    public func gridLayout(for scope: TerminalScope) -> GridLayout {
        switch scope {
        case .repo(let repoPath): projectGridLayouts[repoPath] ?? Self.defaultGridLayout
        case .all: allTerminalsGridLayout ?? Self.defaultGridLayout
        case .custom(let id): customViewGridLayouts[id] ?? Self.defaultGridLayout
        }
    }

    public func setGridLayout(_ layout: GridLayout, for repoPath: String) {
        guard !repoPath.isEmpty else { return }
        setGridLayout(layout, for: .repo(repoPath))
    }

    public func setGridLayout(_ layout: GridLayout, for scope: TerminalScope) {
        switch scope {
        case .repo(let repoPath):
            guard !repoPath.isEmpty else { return }
            projectGridLayouts[repoPath] = layout
        case .all:
            allTerminalsGridLayout = layout
        case .custom(let id):
            customViewGridLayouts[id] = layout
        }
        persist() // disk yazımı servis tarafında 500ms debounce'lu
    }

    // MARK: - Maximize / solo

    /// Görünür olmayan (kapanmış/minimize) id maximize edilmez. Başarılıysa
    /// odak da verilir (enjekte edilen `focusTerminal` üzerinden) — layout
    /// terminal listesinin tipini yine tanımaz.
    @discardableResult
    public func maximize(_ id: TerminalID, in repoPath: String) -> Bool {
        maximize(id, in: .repo(repoPath))
    }

    @discardableResult
    public func maximize(_ id: TerminalID, in scope: TerminalScope) -> Bool {
        guard isTerminalVisible(id, scope) else { return false }
        // Edit modu grid üzerinde çalışır (karar 97): solo yüzeye geçiş onu bitirir —
        // aksi hâlde grid unmount olur, mod açık kalır ve klavye terminale döner.
        if isArranging(in: scope) { endArranging() }
        maximizedByScope[scope] = id
        focusTerminal(id)
        return true
    }

    /// Aynı id ikinci kez → restore (menü Cmd+Ctrl+M ve kart butonu aynı intent).
    public func toggleMaximize(_ id: TerminalID, in repoPath: String) {
        toggleMaximize(id, in: .repo(repoPath))
    }

    public func toggleMaximize(_ id: TerminalID, in scope: TerminalScope) {
        if isMaximized(id, in: scope) {
            restoreMaximize(in: scope)
        } else {
            maximize(id, in: scope)
        }
    }

    public func restoreMaximize(in repoPath: String) {
        restoreMaximize(in: .repo(repoPath))
    }

    public func restoreMaximize(in scope: TerminalScope) {
        maximizedByScope[scope] = nil
    }

    public func isMaximized(_ id: TerminalID, in repoPath: String) -> Bool {
        isMaximized(id, in: .repo(repoPath))
    }

    public func isMaximized(_ id: TerminalID, in scope: TerminalScope) -> Bool {
        maximizedByScope[scope] == id
    }

    /// Aktif maximize hedefi — kart kapanmış/minimize olmuşsa nil döner
    /// (görünür değil); stale dict girdisi okuma sırasında zararsızca yok sayılır.
    public func maximizedTerminal(in repoPath: String) -> TerminalID? {
        maximizedTerminal(in: .repo(repoPath))
    }

    public func maximizedTerminal(in scope: TerminalScope) -> TerminalID? {
        guard let id = maximizedByScope[scope], isTerminalVisible(id, scope) else {
            return nil
        }
        return id
    }

    // MARK: - Elle sıralama (karar 97)

    public func isArranging(in repoPath: String) -> Bool {
        isArranging(in: .repo(repoPath))
    }

    public func isArranging(in scope: TerminalScope) -> Bool {
        arrangingScope == scope
    }

    /// Edit modu grid üzerinde çalışır: açılırken maximize/solo bırakılır.
    public func toggleArranging(in repoPath: String) {
        toggleArranging(in: .repo(repoPath))
    }

    public func toggleArranging(in scope: TerminalScope) {
        if isArranging(in: scope) {
            endArranging()
        } else {
            restoreMaximize(in: scope)
            arrangingScope = scope
        }
    }

    public func endArranging() {
        arrangingScope = nil
    }

    // MARK: - Cache eviction (refactor 5.5)

    /// Tab kapanınca oturumluk maximize kaydı düşer. `projectGridLayouts`
    /// KASITLI olarak korunur: persist edilen bir kullanıcı tercihidir
    /// (karar 9) — tab yeniden açıldığında yerleşimi geri gelmelidir.
    /// All Terminals'ın kayıtları repo'ya ait değildir, dokunulmaz.
    public func evict(_ repoPath: String) {
        maximizedByScope.removeValue(forKey: .repo(repoPath))
        if arrangingScope == .repo(repoPath) { endArranging() }
    }

    /// Karar 135: silinen view'ların oturumluk (maximize, Edit) ve kalıcı
    /// (grid) kayıtları düşer.
    public func forgetCustomViews(_ ids: [CustomViewID]) {
        var changed = false
        for id in ids {
            maximizedByScope.removeValue(forKey: .custom(id))
            if arrangingScope == .custom(id) { endArranging() }
            changed = customViewGridLayouts.removeValue(forKey: id) != nil || changed
        }
        if changed { persist() }
    }

    /// Karar 135: açılışta artık var olmayan view'ların yerleşimleri düşer.
    public func pruneCustomViewLayouts(keeping ids: Set<CustomViewID>) {
        forgetCustomViews(customViewGridLayouts.keys.filter { !ids.contains($0) })
    }
}
