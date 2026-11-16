import Foundation

/// Karar 158: farenin yan tuşları (Rider paritesi) — geri tuşu önceki,
/// ileri tuşu sonraki terminale geçer. Komutlar ⇧⌘← / ⇧⌘→ ile AYNIDIR;
/// hedefi (aktif yüzeyin kart sırası) dispatcher'daki handler belirler.
///
/// AppKit `NSEvent.buttonNumber`: 0 sol, 1 sağ, 2 orta, 3 geri, 4 ileri.
public enum MouseNavigation {
    public static let backButton = 3
    public static let forwardButton = 4

    public static func command(forButton buttonNumber: Int) -> CommandID? {
        switch buttonNumber {
        case backButton: .focusPreviousTerminal
        case forwardButton: .focusNextTerminal
        default: nil
        }
    }
}
