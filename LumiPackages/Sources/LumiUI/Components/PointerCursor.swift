import SwiftUI

extension View {
    /// Tıklanabilir yüzeyin üstünde imleç el olur (karar 187, Orca
    /// `cursor-pointer` paritesi).
    ///
    /// Şimdilik yalnız Settings navigasyonunda kullanılır; uygulamanın geri
    /// kalanındaki tıklanabilir yüzeylere yayılması ayrı bir iştir.
    ///
    /// macOS 15'in `pointerStyle(.link)`'i imleci SwiftUI'ın kendi takibine
    /// bırakır — `NSCursor.push`/`pop` dengesi (görünüm hover altındayken
    /// kaldırılınca imlecin elde takılı kalması) burada yoktur. macOS 14'te
    /// sistem oku kalır.
    @ViewBuilder
    func pointingHandCursor() -> some View {
        if #available(macOS 15, *) {
            pointerStyle(.link)
        } else {
            self
        }
    }
}
