import AppKit
import UniformTypeIdentifiers

/// Panodaki görsel içerik (karar 143 ek, karar 192): Finder'dan kopyalanan
/// görsel dosyaları (en çok `maxFilesPerPaste`) ya da metinsiz görsel verisi
/// (ekran görüntüsü). Metin varsa görsel sayılmaz — Office gibi uygulamalar
/// metne görsel temsil de ekler, kullanıcı metni yapıştırmak istiyordur.
public enum PasteboardImages {
    public enum Item: Equatable, Sendable {
        /// Diskteki görsel dosyası — kopyalanmadan yolu kullanılır.
        case file(URL)
        /// Ham görsel verisi (PNG/TIFF/JPEG/HEIC).
        case data(Data)
    }

    public static let maxFilesPerPaste = 5

    public static func items(from pasteboard: NSPasteboard) -> [Item] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty {
            return urls.filter(isImageFile).prefix(maxFilesPerPaste).map(Item.file)
        }
        guard hasImageData(pasteboard) else { return [] }
        for type in dataTypes {
            if let data = pasteboard.data(forType: type) { return [.data(data)] }
        }
        return []
    }

    /// Panoda metinsiz görsel verisi var mı; veriyi okumaz (menü doğrulaması sık sorar).
    public static func hasImageData(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.string]) == nil && pasteboard.availableType(from: dataTypes) != nil
    }

    private static let dataTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init(UTType.jpeg.identifier), .init(UTType.heic.identifier),
    ]

    public static func isImageFile(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }
}
