import Foundation

/// Terminalin şu an ekranda görünen satırları (karar 161 — ⌃Tab
/// değiştiricisinin önizlemesi). Canlı emülatörün sahibi view registry'dir.
@MainActor
public protocol TerminalScreenReading: AnyObject {
    /// Görünür alanın satırları, üstten alta; sağdaki boşluklar ve sondaki
    /// boş satırlar kırpılmış. Bilinmeyen terminal → boş.
    func screenLines(_ id: TerminalID) -> [String]
    /// Programın yazdığı canlı bölge, biçimi ve imleciyle (karar 214): kullanıcı
    /// terminali yukarı kaydırmış olsa da TUI'nin şu anki ekranı okunur.
    func screen(_ id: TerminalID) -> TerminalScreen
}

public extension TerminalScreenReading {
    /// Biçim okuyamayan implementasyonlar yalnız metni verir.
    func screen(_ id: TerminalID) -> TerminalScreen {
        TerminalScreen(lines: screenLines(id))
    }
}
