import Foundation

/// Transkript kayıtlarından chat satırlarına saf dönüşüm (karar 192, 196, 214).
///
/// - Kullanıcı metni/görseli → sağdaki balon (yer tutucular kırpılır).
/// - Asistan metni → soldaki markdown.
/// - İki düzyazı arasındaki bütün çağrılar, biten düşünceler ve plan
///   güncellemeleri → TEK araç satırı (`steps`); yalnız düşünceden oluşan dizi
///   düşünce satırları olarak kalır. Sonuçlar çağrı kimliğiyle bağlanır.
///   `Read`'in okuduğu görselin özgün dosyası (`file_path`) ilk adaydır.
/// - Alt ajan çağrısı → kendi kartı; sonucu, görev bildirimi ve teslim raporu
///   karta işlenir. Arka planda başlatılan `Bash` da bildirimiyle güncellenir.
/// - Slash komutu → komut satırı, yerel çıktısı → not satırı (`/context`'te
///   tablolu döküm kartı), sıkıştırma sınırı + özeti → tek ayraç satırı. Claude
///   Code `/compact` zarfını sınırdan SONRA yazar; chat'te komut ayracın önüne
///   alınır (önce komut, sonra sonucu).
/// - Her satır bir tura aittir (`turnID`); katlama `TerminalChatTurnProjection`'da.
public enum TerminalChatTimeline {
    static let blockSeparator = "\n\n"
    static let shellPrefix = "! "

    public static func entries(from records: [TerminalTranscriptRecord]) -> [TerminalChatEntry] {
        snapshot(from: records).entries
    }

    /// - Parameter liveSince: Ajan sürecinin en erken başlamış olabileceği an
    ///   (terminalin doğuşu). Bundan ÖNCE başlatılıp bitişi hiç bildirilmemiş
    ///   arka plan görevi ya da tur artık koşmuyordur (uygulama yeniden açıldı,
    ///   oturum resume edildi).
    public static func snapshot(
        from records: [TerminalTranscriptRecord],
        liveSince: Date? = nil
    ) -> TerminalChatSnapshot {
        var builder = TerminalChatTimelineBuilder()
        builder.add(records)
        return builder.snapshot(liveSince: liveSince)
    }

    /// `Read` bir görsel dosyasını okuduysa ilk görselin özgün dosyası odur.
    static func preferOriginalFile(_ images: [TerminalChatImage], of call: TerminalChatToolCall) -> [TerminalChatImage] {
        guard let path = call.filePath, TerminalChatToolSummary.isImagePath(path), let first = images.first else {
            return images
        }
        return [first.with(candidatePaths: [path] + first.candidatePaths)] + images.dropFirst()
    }
}
