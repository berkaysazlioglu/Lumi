import AppKit
import LumiKit
import SwiftTerm

/// Uzak aynanın terminal view'ı: yapıştırma görsel içeriyorsa metin yerine görseli
/// hub'a yollar (karar 143 ek). Görsel, hub'da diske yazılıp yolu terminale yazılır.
final class RemoteMirrorTerminalView: TerminalView {
    /// Panodaki görselin ham baytları (kodlama çağıranda, main dışında yapılır).
    var onPasteImage: ((Data) -> Void)?

    override func paste(_ sender: Any) {
        if pasteImageIfAvailable() { return }
        super.paste(sender)
    }

    /// ⌘V ve Claude'un görsel tuşu ⌃V: yerel panoda görsel varsa gönderir. Aksi halde
    /// `false` — ⌃V hub'a gider (hub'ın kendi panosu).
    func pasteImageIfAvailable() -> Bool {
        guard let onPasteImage else { return false }
        let images = Self.imageData(from: .general)
        guard !images.isEmpty else { return false }
        images.forEach(onPasteImage)
        return true
    }

    /// Görsel dosyaları (Finder'dan kopyalanan) ya da metinsiz görsel verisi (ekran görüntüsü);
    /// kural `PasteboardImages`'tadır (chat composer'ı da kullanır — karar 192).
    static func imageData(from pasteboard: NSPasteboard) -> [Data] {
        PasteboardImages.items(from: pasteboard).compactMap { item in
            switch item {
            case .file(let url): try? Data(contentsOf: url)
            case .data(let data): data
            }
        }
    }
}
