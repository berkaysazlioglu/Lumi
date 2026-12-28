import Foundation
import LumiKit
import os

/// Transkript okuma arızalarının günlüğü (karar 83, `chat` kategorisi).
///
/// Açılamayan dosya ve çözülemeyen satır sohbette "boş" görünür; neden boş
/// olduğu yalnız buradan anlaşılır. Okuyucu dosyayı 500 ms'de bir yoklar: aynı
/// arıza anahtarı başına bir kez yazılır, okuma düzelince anahtar bırakılır ki
/// yinelenirse yine görülsün. Transkriptin içeriği asla yazılmaz — yalnız dosya
/// adı, yer ve sistemin hata metni.
final class TranscriptReadLog: @unchecked Sendable {
    static let shared = TranscriptReadLog { message in
        logger.error("\(message, privacy: .public)")
    }

    private static let logger = LumiLog.logger("chat")

    private let sink: @Sendable (String) -> Void
    private let lock = NSLock()
    /// Yalnız `lock` altında okunur ve yazılır.
    private var reported: Set<String> = []

    init(sink: @escaping @Sendable (String) -> Void) {
        self.sink = sink
    }

    /// `key` için ilk bildirimde yazar; anahtar bırakılana dek susar.
    func report(_ key: String, _ message: @autoclosure () -> String) {
        guard lock.withLock({ reported.insert(key).inserted }) else { return }
        sink(message())
    }

    /// Arıza geçti.
    func clear(_ key: String) {
        lock.withLock { _ = reported.remove(key) }
    }

    // MARK: - Anahtarlar

    static func fileKey(_ file: URL) -> String { "file:" + file.path }
    static func lineKey(_ file: URL) -> String { "line:" + file.path }

    /// Henüz yaratılmamış transkript arıza değildir: ajan onu ilk mesajda yazar.
    static func isMissingFile(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain { return error.code == Int(ENOENT) }
        guard error.domain == NSCocoaErrorDomain else { return false }
        return error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError
    }
}
