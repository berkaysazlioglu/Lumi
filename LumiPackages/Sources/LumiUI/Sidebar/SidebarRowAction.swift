import SwiftUI

/// Sürüklenebilir sidebar satırının birincil eylemi (karar 163 eki).
///
/// macOS'ta SwiftUI `Button` fareyi bırakılana dek kendisi izler; satırın
/// üstündeki `.onDrag` bu yüzden hiç başlamıyordu — proje başlığı (tık
/// açıp kapatır) ve sol üst bölümün satırları tutulup sürüklenemiyordu.
/// Satır artık düğme değil, tıkla tetiklenen bir görünümdür: tık eylemi
/// çalıştırır, imleç sürükleme eşiğini aşınca sürükleme başlar. VoiceOver'a
/// düğme olarak görünür ve varsayılan eylemi aynı işi yapar.
extension View {
    /// `isEnabled == false` iken (ör. satır içi yeniden adlandırma) tık ve
    /// erişilebilirlik eylemi bağlanmaz; içerikteki alan tıkları alır.
    func sidebarRowAction(isEnabled: Bool = true, perform action: @escaping () -> Void) -> some View {
        modifier(SidebarRowAction(isEnabled: isEnabled, action: action))
    }
}

private struct SidebarRowAction: ViewModifier {
    let isEnabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .contentShape(Rectangle())
                .onTapGesture(perform: action)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default) { action() }
        } else {
            content
        }
    }
}
