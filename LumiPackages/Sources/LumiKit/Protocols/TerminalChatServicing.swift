import Foundation

/// Karar 192: terminal kartı chat görünümünün transkript akışı. Telefon
/// chat'inin `ChatTranscriptSourcing`'inden ayrıdır — o kaynağın çıktısı
/// (wire payload'ı) bu özellikten etkilenmez.
public protocol TerminalChatTranscriptSourcing: Sendable {
    /// İlk `.snapshot`, sonra dosya büyüdükçe `.append`. Tüketici iptal edince biter.
    func stream(sessionID: String, repoPath: String) -> AsyncStream<TerminalChatTranscriptEvent>
}

/// Karar 192: chat görsellerinin dosya G/Ç'si — çözüm (özgün dosya ya da
/// transkriptteki base64'ün önbellek kopyası) ve pano ekinin geçici dosyası.
public protocol TerminalChatImageServicing: Sendable {
    /// Görselin diskteki dosyası; bulunamazsa `nil`. Main actor'ı tutmaz.
    func file(for image: TerminalChatImage) async -> URL?
    /// Pano görselini Claude'un okuyabileceği biçimde (PNG/JPEG) Lumi'nin
    /// geçici dizinine yazar; yazılan dosyanın yolu döner.
    func storeAttachment(_ data: Data) async throws -> URL
}
