import CoreGraphics
import Foundation
import ImageIO

/// Terminal önizlemesi için PNG'yi hücre kutusuna indirip ham RGBA'ya çeviren
/// üretim implementasyonu (karar 203, `KittyImageTransmissionRewriter`).
///
/// Terminalin io queue'sunda koşar (ana thread'de DEĞİL): büyük bir PNG'nin
/// çözümü ~30–60 ms sürer ve görsel başına bir kez ödenir — Claude Code aynı
/// görseli yeniden aktarırsa küçük önbellekten gelir. Tek kuyruğa confine'dır.
final class KittyImageDownsampler {
    /// Hücre başına ayrılan piksel: Retina (2×) + arayüz zoom'u ve büyük
    /// terminal puntosu payı. Kutudan büyük görsel indirilir, küçüğü büyütülmez.
    static let pixelsPerColumn = 24
    static let pixelsPerRow = 52
    /// Yerleşim boyutu verilmemiş aktarımın kutusu (uzun kenar).
    static let fallbackBox = 1024
    /// Bundan küçük ve kutuya zaten sığan PNG'ye dokunulmaz: çözümü ucuzdur.
    static let smallFileBytes = 256 * 1024
    static let cacheLimit = 6

    private struct Entry {
        let key: String
        let image: KittyImageTransmissionRewriter.RawImage
    }

    private var cache: [Entry] = []

    func image(path: String, columns: Int?, rows: Int?) -> KittyImageTransmissionRewriter.RawImage? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = attributes[.size] as? Int else { return nil }
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(path)|\(modified)|\(fileSize)|\(columns ?? 0)x\(rows ?? 0)"
        if let index = cache.firstIndex(where: { $0.key == key }) {
            let hit = cache.remove(at: index)
            cache.append(hit)
            return hit.image
        }
        guard let image = Self.downsample(path: path, fileSize: fileSize, columns: columns, rows: rows) else { return nil }
        cache.append(Entry(key: key, image: image))
        if cache.count > Self.cacheLimit { cache.removeFirst() }
        return image
    }

    private static func downsample(
        path: String, fileSize: Int, columns: Int?, rows: Int?
    ) -> KittyImageTransmissionRewriter.RawImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        let boxWidth = columns.map { $0 * pixelsPerColumn } ?? fallbackBox
        let boxHeight = rows.map { $0 * pixelsPerRow } ?? fallbackBox
        let scale = min(1, Double(boxWidth) / Double(width), Double(boxHeight) / Double(height))
        if scale >= 1, fileSize <= smallFileBytes { return nil }

        let longEdge = max(1, Int((Double(max(width, height)) * scale).rounded()))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return rawImage(thumbnail)
    }

    /// Premultiplied RGBA8 — SwiftTerm'in `f=32` aktarımını yorumladığı düzen.
    private static func rawImage(_ image: CGImage) -> KittyImageTransmissionRewriter.RawImage? {
        let width = image.width
        let height = image.height
        var pixels = Data(count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? KittyImageTransmissionRewriter.RawImage(rgba: pixels, width: width, height: height) : nil
    }

    /// Emülatörün okuyup sileceği geçici dosya. Ad kitty'nin geçici dosya
    /// kuralını taşır (`tty-graphics-protocol`); SwiftTerm başka adı reddeder.
    static func writeTemporary(_ rgba: Data) -> String? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumi-tty-graphics-protocol-\(UUID().uuidString).rgba")
        do {
            try rgba.write(to: url)
            return url.path
        } catch {
            return nil
        }
    }
}
