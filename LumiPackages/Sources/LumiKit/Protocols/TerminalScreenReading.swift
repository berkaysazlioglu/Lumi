import Foundation

/// Terminalin şu an ekranda görünen satırları (karar 161 — ⌃Tab
/// değiştiricisinin önizlemesi). Canlı emülatörün sahibi view registry'dir.
@MainActor
public protocol TerminalScreenReading: AnyObject {
    /// Görünür alanın satırları, üstten alta; sağdaki boşluklar ve sondaki
    /// boş satırlar kırpılmış. Bilinmeyen terminal → boş.
    func screenLines(_ id: TerminalID) -> [String]
}
