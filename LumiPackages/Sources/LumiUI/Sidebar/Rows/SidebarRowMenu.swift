import SwiftUI

/// Sidebar satırının sağ tık menüsü: açık/kapalı durumu sarmalayıcıda yaşar.
///
/// `items` bir closure'dır ve yalnız menü açılınca çağrılır: öğeler canlı
/// durumdan (oluşturma sürüyor mu, açık oturum var mı…) kurulur; satır
/// çizilirken okunsalardı menüsü kapalı satır da o durumların her
/// değişiminde uyanırdı (karar 207).
struct SidebarRowMenu {
    let isPresented: Binding<Bool>
    let items: () -> [PopoverMenu.Item]

    func present() { isPresented.wrappedValue = true }
    func dismiss() { isPresented.wrappedValue = false }
}

extension View {
    /// Native `contextMenu` koyu panelde sistem görünümüyle çıkıyordu; menü
    /// Lumi'nin kendi `PopoverMenu`suyla çizilir (karar 53 deseni). `nil` →
    /// satırın menüsü yoktur.
    func sidebarRowMenu(_ menu: SidebarRowMenu?) -> some View {
        modifier(SidebarRowMenuModifier(menu: menu))
    }
}

private struct SidebarRowMenuModifier: ViewModifier {
    let menu: SidebarRowMenu?

    func body(content: Content) -> some View {
        if let menu {
            content
                .onRightClick { menu.present() }
                .popover(isPresented: menu.isPresented, arrowEdge: .bottom) {
                    PopoverMenu(items: menu.items(), dismiss: { menu.dismiss() })
                }
        } else {
            content
        }
    }
}
