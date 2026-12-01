import LumiKit
import LumiState
import SwiftUI

/// Sol üst bölümün satırlarını sürükle-bırakla sıralar (karar 151).
///
/// Projects paneliyle aynı bileşen (`SidebarReorderController`, karar 163):
/// satır tutulup sürüklenir, bırakılacak yer satırların arasında accent bir
/// çizgiyle gösterilir, sıra değişince satırlar animasyonla yer değiştirir.
/// Yük bölüme özel bir türdür — Projects'e, terminale ya da başka bir
/// uygulamaya bırakılamaz. Sıra `LayoutStore`'da tutulur ve `ui-state`'e iner.
extension View {
    /// Karar 151: satırı sol üst bölümde sürüklenebilir yapar; kabı
    /// `TasksPanelItem`'dır.
    func sidebarNavigationReorder(
        _ item: SidebarNavigationItem,
        title: String,
        icon: String,
        isEnabled: Bool = true
    ) -> some View {
        sidebarReorderFrame(item.key)
            .sidebarReorderHandle(item.key, isEnabled: isEnabled) {
                SidebarDragPreview(title: title) {
                    Image(systemName: icon)
                        .font(Theme.Typography.ui(.body))
                        .foregroundStyle(Theme.accentPrimary)
                }
            }
    }
}

extension ShellContext {
    /// Bölümde `key` satırı `target`'ın yerine geçer (aşağı taşınınca arkasına,
    /// yukarı taşınınca önüne). Tanınmayan anahtar sırayı değiştirmez.
    func moveSidebarNavigationItem(_ key: String, onto target: String) {
        guard let item = SidebarNavigationItem(key: key),
              let target = SidebarNavigationItem(key: target) else { return }
        layout.moveSidebarNavigationItem(item, onto: target, views: terminals.customViews.views.map(\.id))
    }
}
