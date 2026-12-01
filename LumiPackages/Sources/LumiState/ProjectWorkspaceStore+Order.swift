import Foundation
import LumiKit

/// Projects sırası (karar 163): Mac'te sürükle-bırak, telefonda `reorder_projects`
/// (karar 132) — ikisi de `sidebarProjectPaths`'i aynı kuralla yazar.
extension ProjectWorkspaceStore {
    /// `path` projesi görünen sırada `target`'ın yerine geçer (aşağı taşınınca
    /// hedefin altına, yukarı taşınınca üstüne — `ProjectOrder.moving`).
    /// Görünmeyen favoriler (diski kaybolmuş repo, workspace kaydı) yuvalarında
    /// kalır (`ProjectOrder.applying`).
    ///
    /// Panel yeni sırayı hemen gösterir; kayıt başarısız olursa eski sıra geri
    /// gelir ve uyarı çıkar. ⌃1–⌃9 (karar 65) `addedProjects`'i okuduğu için
    /// yeni sırayı kendiliğinden izler; telefonun `projects` yayını config
    /// değişiminden tetiklenir.
    public func moveProject(_ path: String, onto target: String) async {
        let visible = addedProjects.map(\.path)
        let reordered = ProjectOrder.moving(path, onto: target, in: visible)
        guard reordered != visible else { return }
        let previous = sidebarProjectPaths
        updateSidebarProjects(ProjectOrder.applying(reordered, to: previous))
        do {
            try await config.updateConfig { config in
                config.sidebarProjectPaths = ProjectOrder.applying(reordered, to: config.sidebarProjectPaths)
            }
            updateSidebarProjects(await config.config().sidebarProjectPaths)
        } catch {
            updateSidebarProjects(previous)
            toasts.show(.error, title: "Projects could not be reordered", message: error.localizedDescription)
        }
    }
}
