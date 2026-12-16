import AppKit
import ImageIO

/// Küçültülmüş önizlemelerin bellek önbelleği (oturumluk; disk önbelleği
/// servis katmanındadır). Task görselleri, yapıştırılan görseller (karar 139)
/// ve chat görselleri (karar 192) aynı önbelleği paylaşır.
enum ThumbnailCache {
    nonisolated(unsafe) static let shared: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        return cache
    }()

    /// ImageIO ile doğrudan küçük boyutta çözer — tam görsel belleğe alınmaz.
    static func downsample(_ file: URL, maxPixel: Int) -> NSImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(file as CFURL, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// Önbellekte varsa o; yoksa main actor DIŞINDA küçültülüp önbelleğe konur.
    static func thumbnail(for file: URL, maxPixel: Int) async -> NSImage? {
        let key = "\(file.path)@\(maxPixel)" as NSString
        if let cached = shared.object(forKey: key) { return cached }
        let made = await Task.detached(priority: .utility) { downsample(file, maxPixel: maxPixel) }.value
        if let made { shared.setObject(made, forKey: key) }
        return made
    }
}
