import Foundation

/// Kullanıcının kendi sunucusundan gelen JSON'u hoşgörüyle okuyan saf
/// yardımcılar (karar 138): her ajan protokolü biraz farklı yazar — sayı
/// olarak gelen kimlik string'e, string olarak gelen sayı sayıya çevrilir.
enum ServerJSON {
    /// `{ "error": { "code", "message" } }` — yoksa nil'ler.
    static func envelope(_ json: Any?) -> (code: String?, message: String?) {
        guard let error = (json as? [String: Any])?["error"] else { return (nil, nil) }
        if let object = error as? [String: Any] {
            return (object["code"] as? String, object["message"] as? String)
        }
        // Yaygın sapma: `{ "error": "message" }`.
        return (nil, error as? String)
    }

    static func string(_ value: Any?) -> String? {
        switch value {
        case let string as String: string
        case let number as NSNumber: number.stringValue
        default: nil
        }
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let string as String: Int(string)
        default: nil
        }
    }

    /// ISO 8601, kesirli saniyeli ya da saniyesiz.
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}
