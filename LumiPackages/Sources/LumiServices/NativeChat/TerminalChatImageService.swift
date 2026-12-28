import Foundation
import LumiKit

/// Chat görsellerinin dosya G/Ç'si (karar 192).
///
/// **Çözüm sırası:** özgün dosya duruyorsa o (yapıştırılan görselin Claude
/// kopyası `/private/tmp/claude-<uid>/…/images/N.png`, `Read`'in okuduğu
/// dosya); yoksa transkriptteki base64 — o satır yeniden okunur, çözülür ve
/// önbellek dizinine yazılır (`<cache>/<oturum>/<görsel kimliği>.<uzantı>`).
/// Bellekte base64 tutulmaz; `/tmp` yeniden başlatmada silinse de transkript
/// kalıcıdır. Bütün G/Ç main actor dışında koşar.
public struct TerminalChatImageService: TerminalChatImageServicing {
    /// Pano eklerinin ömrü: Claude eki gönderimde okur, sonra gerekmez.
    static let attachmentRetention: TimeInterval = 24 * 60 * 60

    private let cacheDirectory: URL
    private let attachmentsDirectory: URL

    public init(cacheDirectory: URL, attachmentsDirectory: URL) {
        self.cacheDirectory = cacheDirectory
        self.attachmentsDirectory = attachmentsDirectory
    }

    /// `~/Library/Caches/com.lumi.app/chat-images` + Lumi'nin geçici dizini.
    public static func live(temporaryDirectory: URL) -> TerminalChatImageService {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return TerminalChatImageService(
            cacheDirectory: caches.appendingPathComponent("com.lumi.app/chat-images", isDirectory: true),
            attachmentsDirectory: temporaryDirectory.appendingPathComponent("chat-attachments", isDirectory: true)
        )
    }

    public func file(for image: TerminalChatImage) async -> URL? {
        await Task.detached(priority: .utility) { self.resolve(image) }.value
    }

    public func storeAttachment(_ data: Data) async throws -> URL {
        try await Task.detached(priority: .userInitiated) { try self.writeAttachment(data) }.value
    }

    // MARK: - Çözüm

    func resolve(_ image: TerminalChatImage) -> URL? {
        let fileManager = FileManager.default
        if let original = image.candidatePaths.first(where: { fileManager.fileExists(atPath: $0) }) {
            return URL(fileURLWithPath: original)
        }
        guard let location = image.location,
              let cached = cacheFile(for: image, sessionID: location.line.sessionID) else { return nil }
        if fileManager.fileExists(atPath: cached.path) { return cached }
        guard let data = Self.imageData(at: location) else { return nil }
        do {
            try fileManager.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cached, options: .atomic)
            return cached
        } catch {
            return nil
        }
    }

    /// Önbellek yolu; oturum kimliği ya da görsel kimliği dizin dışına
    /// çıkabilecek karakter taşıyorsa önbelleğe yazılmaz.
    func cacheFile(for image: TerminalChatImage, sessionID: String) -> URL? {
        guard Self.isSafeComponent(sessionID) else { return nil }
        let name = image.id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        guard !name.isEmpty else { return nil }
        return cacheDirectory
            .appendingPathComponent(sessionID, isDirectory: true)
            .appendingPathComponent(name + "." + Self.fileExtension(forMediaType: image.mediaType))
    }

    /// Transkriptin yalnız o satırı okunur ve yoldaki görsel bloğunun base64'ü çözülür.
    static func imageData(at location: TranscriptImageLocation) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: location.line.transcriptPath) else { return nil }
        defer { try? handle.close() }
        do { try handle.seek(toOffset: location.line.offset) } catch { return nil }
        guard let line = try? handle.read(upToCount: location.line.length), line.count == location.line.length,
              let record = try? JSONSerialization.jsonObject(with: line),
              let encoded = value(at: location.path, in: record).flatMap(base64(in:)) else { return nil }
        return Data(base64Encoded: encoded, options: .ignoreUnknownCharacters)
    }

    /// Claude'un `source` bloğu, Codex'in data URL'i (`image_url`) ya da çıplak
    /// base64 (`image_gen` sonucu).
    private static func base64(in value: Any) -> String? {
        if let block = value as? [String: Any] {
            if let source = block["source"] as? [String: Any] {
                return source["type"] as? String == "base64" ? source["data"] as? String : nil
            }
            return dataURL(of: block).flatMap(base64(in:))
        }
        guard let text = value as? String, !text.isEmpty else { return nil }
        guard text.hasPrefix(dataURLPrefix) else { return text }
        return text.range(of: ";base64,").map { String(text[$0.upperBound...]) }
    }

    private static let dataURLPrefix = "data:"

    /// Codex'in görsel bloğundaki gömülü görsel; ağ adresi görsel sayılmaz.
    private static func dataURL(of block: Any) -> String? {
        guard let block = block as? [String: Any], let url = (block["image_url"] ?? block["url"]) as? String,
              url.hasPrefix(dataURLPrefix) else { return nil }
        return url
    }

    private static func value(at path: [TranscriptJSONPathStep], in root: Any) -> Any? {
        path.reduce(Optional(root)) { current, step in
            switch step {
            case .key(let key): return (current as? [String: Any])?[key]
            case .index(let index):
                guard let array = current as? [Any], array.indices.contains(index) else { return nil }
                return array[index]
            case .image(let ordinal):
                let images = (current as? [Any])?.compactMap(dataURL) ?? []
                return images.indices.contains(ordinal) ? images[ordinal] : nil
            }
        }
    }

    static func fileExtension(forMediaType mediaType: String?) -> String {
        switch mediaType?.lowercased() {
        case "image/jpeg", "image/jpg": "jpg"
        case "image/gif": "gif"
        case "image/webp": "webp"
        default: "png"
        }
    }

    static func isSafeComponent(_ value: String) -> Bool {
        !value.isEmpty && value.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
    }

    // MARK: - Pano eki

    func writeAttachment(_ data: Data, now: Date = Date()) throws -> URL {
        // Claude PNG/JPEG/GIF/WebP kabul eder; TIFF/HEIC panosu PNG/JPEG'e çevrilir.
        guard let image = RemoteImageEncoder.encode(data) else { throw TerminalChatImageError.unsupportedImage }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
        pruneAttachments(now: now)
        let stamp = Int(now.timeIntervalSince1970)
        let url = attachmentsDirectory.appendingPathComponent(
            "chat-\(stamp)-\(UUID().uuidString.prefix(8).lowercased()).\(image.ext)"
        )
        try image.data.write(to: url, options: .atomic)
        return url
    }

    private func pruneAttachments(now: Date) {
        let fileManager = FileManager.default
        let files = (try? fileManager.contentsOfDirectory(
            at: attachmentsDirectory, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, now.timeIntervalSince(modified) > Self.attachmentRetention {
                try? fileManager.removeItem(at: file)
            }
        }
    }
}

public enum TerminalChatImageError: Error, Equatable {
    case unsupportedImage
}
