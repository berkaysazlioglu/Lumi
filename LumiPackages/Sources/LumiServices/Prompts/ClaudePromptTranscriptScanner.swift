import Foundation
import LumiKit

/// Claude transcript'inden (`<oturum>.jsonl`) kullanıcının yazdığı prompt'ları
/// ve her birinin cevaplandığı modeli çıkaran saf tarayıcı (karar 152).
///
/// Transcript'ler yüzlerce MB olabilir ve satırların çoğu araç sonucudur
/// (dosya içeriği, base64 görsel). Bu yüzden satır önce bayt düzeyinde elenir
/// (`memmem`), JSON'a yalnız aday satırlar çevrilir: araç sonucu taşımayan user
/// satırları ve — yalnız modeli bekleyen bir prompt varken — assistant satırları.
enum ClaudePromptTranscriptScanner {
    struct Entry: Equatable {
        let uuid: String
        let text: String
        let date: Date
        let cwd: String
        let sessionID: String?
        var model: String?
    }

    struct Result: Equatable {
        var entries: [Entry]
        /// Sonraki artımlı taramanın başlayacağı bayt. Modeli henüz bilinmeyen
        /// bir prompt varsa onun satırına, yoksa son tam satırın sonuna bakar —
        /// böylece cevap yazılınca aynı prompt modeliyle yeniden okunur.
        var resumeOffset: Int
        /// `/rename` ile verilen ad (son kayıt geçerli) ve Claude'un ürettiği
        /// başlık — sohbet listesi için (karar 153).
        var customTitle: String?
        var aiTitle: String?
    }

    private static let userMarker = Array(#""type":"user""#.utf8)
    private static let assistantMarker = Array(#""type":"assistant""#.utf8)
    private static let customTitleMarker = Array(#""type":"custom-title""#.utf8)
    private static let aiTitleMarker = Array(#""type":"ai-title""#.utf8)
    /// Araç sonucu bloğunun anahtarı. Kullanıcının yazdığı metinde geçse bile
    /// JSON'da kaçışlı (`\"tool_use_id\":`) durur, bu bayt dizisiyle eşleşmez.
    private static let toolResultMarker = Array(#""tool_use_id":"#.utf8)
    private static let newline = Int32(0x0A)
    /// API'nin üretmediği, harness'in yazdığı yer tutucu cevapların modeli.
    private static let syntheticModel = "<synthetic>"
    /// Kullanıcının kendisinin başlattığı turların `promptSource` değerleri.
    private static let humanPromptSources: Set<String> = ["typed", "queued", "suggestion_accepted"]
    private static let sdkEntrypoint = "sdk-cli"

    static func scan(_ data: Data, from offset: Int = 0) -> Result {
        var entries: [Entry] = []
        var awaitingModel: [Int] = []
        var awaitingModelStart: Int?
        var customTitle: String?
        var aiTitle: String?
        var consumed = min(max(offset, 0), data.count)

        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            var lineStart = consumed
            while lineStart < buffer.count {
                // Sonu gelmemiş satır yazılmakta olabilir — bir sonraki taramaya kalır.
                guard let found = memchr(base + lineStart, newline, buffer.count - lineStart) else { break }
                let lineEnd = UnsafeRawPointer(found) - base
                let line = UnsafeRawBufferPointer(start: base + lineStart, count: lineEnd - lineStart)
                if contains(line, userMarker), !contains(line, toolResultMarker) {
                    if let entry = object(line).flatMap(entry(from:)) {
                        awaitingModel.append(entries.count)
                        entries.append(entry)
                        awaitingModelStart = awaitingModelStart ?? lineStart
                    }
                } else if !awaitingModel.isEmpty, contains(line, assistantMarker),
                          let model = object(line).flatMap(model(from:)) {
                    for index in awaitingModel { entries[index].model = model }
                    awaitingModel.removeAll(keepingCapacity: true)
                    awaitingModelStart = nil
                } else if contains(line, customTitleMarker) {
                    customTitle = title(object(line), type: "custom-title", key: "customTitle") ?? customTitle
                } else if contains(line, aiTitleMarker) {
                    aiTitle = title(object(line), type: "ai-title", key: "aiTitle") ?? aiTitle
                }
                lineStart = lineEnd + 1
                consumed = lineStart
            }
        }
        return Result(
            entries: entries, resumeOffset: awaitingModelStart ?? consumed,
            customTitle: customTitle, aiTitle: aiTitle
        )
    }

    private static func title(_ object: [String: Any]?, type: String, key: String) -> String? {
        guard let object, object["type"] as? String == type,
              let title = (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return nil }
        return title
    }

    // MARK: - Satır → kayıt

    /// Kullanıcının yazdığı tur mu? Harness'in user rolüyle eklediği kayıtlar
    /// (araç sonucu, system-reminder, görev bildirimi, compact özeti, SDK
    /// çağrısı, alt ajan zinciri) elenir; skill zarfı `/ad argümanlar` olur.
    static func entry(from object: [String: Any]) -> Entry? {
        guard object["type"] as? String == "user",
              object["isSidechain"] as? Bool != true,
              object["isMeta"] as? Bool != true,
              object["isCompactSummary"] as? Bool != true,
              isHumanTurn(object),
              let uuid = object["uuid"] as? String, !uuid.isEmpty,
              let message = object["message"] as? [String: Any],
              let raw = text(of: message["content"]),
              let shown = HarnessInjectedTurn.displayText(forUserText: raw) else { return nil }
        let trimmed = shown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let date = date(object["timestamp"]) else { return nil }
        return Entry(
            uuid: uuid,
            text: String(trimmed.prefix(PromptRecord.maxTextLength)),
            date: date,
            cwd: object["cwd"] as? String ?? "",
            sessionID: object["sessionId"] as? String,
            model: nil
        )
    }

    /// Yeni Claude Code sürümleri turun kaynağını yazar (`origin.kind`,
    /// `promptSource`); eski kayıtlarda bu alanlar yoktur ve ayrım
    /// `HarnessInjectedTurn`'e kalır.
    private static func isHumanTurn(_ object: [String: Any]) -> Bool {
        if let kind = (object["origin"] as? [String: Any])?["kind"] as? String { return kind == "human" }
        if let source = object["promptSource"] as? String { return humanPromptSources.contains(source) }
        return object["entrypoint"] as? String != sdkEntrypoint
    }

    /// Düz metin ya da blok dizisindeki `text` blokları (görsel blokları atlanır).
    private static func text(of content: Any?) -> String? {
        if let text = content as? String { return text }
        guard let blocks = content as? [[String: Any]] else { return nil }
        let texts = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        return texts.isEmpty ? nil : texts.joined(separator: "\n")
    }

    static func model(from object: [String: Any]) -> String? {
        guard object["type"] as? String == "assistant",
              object["isSidechain"] as? Bool != true,
              let model = (object["message"] as? [String: Any])?["model"] as? String,
              !model.isEmpty, model != syntheticModel else { return nil }
        return model
    }

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }

    // MARK: - Bayt yardımcıları

    private static func contains(_ line: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = line.baseAddress, line.count >= needle.count else { return false }
        return needle.withUnsafeBytes { memmem(base, line.count, $0.baseAddress, $0.count) != nil }
    }

    private static func object(_ line: UnsafeRawBufferPointer) -> [String: Any]? {
        guard let base = line.baseAddress, line.count > 0 else { return nil }
        // Kopyasız: `Data` yalnız bu çağrı boyunca yaşar, tampon ondan uzun ömürlüdür.
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
