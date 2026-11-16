import Foundation

/// Farenin yan tuşları (Rider paritesi, karar 158 → 159): geri tuşu gezinme
/// geçmişinde bir önceki durağa döner (en son bulunulan terminal / görünüm /
/// sağ panel sekmesi), ileri tuşu geri gidilen yolu yeniden yürür. Geçmişin
/// kendisi `NavigationHistory`'dedir; burada yalnız tuş → komut eşlemesi durur.
///
/// AppKit `NSEvent.buttonNumber`: 0 sol, 1 sağ, 2 orta, 3 geri, 4 ileri.
public enum MouseNavigation {
    public static let backButton = 3
    public static let forwardButton = 4

    public static func command(forButton buttonNumber: Int) -> CommandID? {
        switch buttonNumber {
        case backButton: .navigateBack
        case forwardButton: .navigateForward
        default: nil
        }
    }
}
