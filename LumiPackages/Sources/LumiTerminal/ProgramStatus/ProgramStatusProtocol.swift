import Foundation

/// OSC 7501 Program Status Protocol (karar 189; Orca `program-status/protocol.ts`
/// portu). Program kendi durumunu terminal akışına yazar:
/// `ESC ] 7501 ; key=value(:key=value)* ST`. Codex 0.163+ bunu probe
/// beklemeden gönderir (`state=idle|working|done|blocked|error:app=codex`,
/// çıkışta `state=clear`).
///
/// Lumi `?` sorgusunu bilinçli olarak YANITLAMAZ: Claude Code yalnız yanıt
/// gelince 7501'e geçer ve başlık gliflerini bırakır — Lumi'nin hook'suz
/// Claude başlık yolu (karar 45) değişmesin. Codex yanıt beklemez.
enum ProgramStatusState: String, Sendable, CaseIterable {
    case idle, working, done, blocked, error
}

enum ProgramStatusKind: String, Sendable, CaseIterable {
    case permission, question, auth

    /// İzin ve soru turn'e aittir; giriş/adsız blok turn'ü aşar.
    var isTurnScoped: Bool { self == .permission || self == .question }
}

/// Raporun durumu: gerçek bir durum ya da kaydı silen `clear`.
enum ProgramStatusReportState: Equatable, Sendable {
    case state(ProgramStatusState)
    case clear
}

struct ProgramStatusReport: Equatable, Sendable {
    /// `nil` kök kayıttır.
    var id: String?
    var state: ProgramStatusReportState
    var kind: ProgramStatusKind?
    var progress: Int?
    var app: String?
    var title: String?
    var msg: String?
}

enum ProgramStatusMessage: Equatable, Sendable {
    case query
    case report(ProgramStatusReport)
}

enum ProgramStatusProtocol {
    static let oscPrefix: [UInt8] = Array("\u{1B}]7501;".utf8)
    /// Spec bütün diziyi 4096 byte ile sınırlar; `ESC ] 7501 ;` ve `ESC \` 9'unu yer.
    static let maxBodyBytes = 4087

    private static let maxKeyBytes = 16
    private static let maxMsgEncoded = 2732
    private static let maxMsgDecoded = 2048
    private static let maxTitleEncoded = 256
    private static let maxTitleDecoded = 192
    private static let maxIDLength = 128
    private static let maxIDDepth = 8
    private static let maxIDSegmentLength = 32
    private static let maxAppBytes = 32
    private static let maxProgress = 100

    static func isQueryBody(_ body: String) -> Bool {
        body.trimmingCharacters(in: .whitespacesAndNewlines) == "?"
    }

    /// `OSC 7501;` ile ST arasındaki gövde. `nil` = yok say (durum yok, bozuk
    /// kimlik, sınır aşımı) — Orca `parseProgramStatusBody` ile birebir.
    static func parseBody(_ body: String) -> ProgramStatusMessage? {
        guard body.utf8.count <= maxBodyBytes else { return nil }
        if isQueryBody(body) { return .query }
        var pairs: [String: String] = [:]
        var texts: [String: String] = [:]
        for pair in body.split(separator: ":", omittingEmptySubsequences: false) {
            guard let equals = pair.firstIndex(of: "=") else { continue }
            let key = pair[..<equals].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = pair[pair.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
            // Sınır ihlali raporu bütünüyle geçersiz kılar (sonra gelen kopya aklayamaz).
            guard isWithinCaps(key: key, value: value) else { return nil }
            // Biçimsiz çiftler atlanır; raporun geri kalanı geçerli kalır.
            guard isKey(key), isValue(value) else { continue }
            if key == "msg" || key == "title" {
                let limit = key == "msg" ? maxMsgDecoded : maxTitleDecoded
                guard let text = decodeText(value, maxDecoded: limit) else { return nil }
                texts[key] = text
                continue
            }
            pairs[key] = value
        }
        return makeReport(pairs: pairs, texts: texts).map(ProgramStatusMessage.report)
    }

    private static func makeReport(pairs: [String: String], texts: [String: String]) -> ProgramStatusReport? {
        guard let rawState = pairs["state"] else { return nil }
        let state: ProgramStatusReportState
        if rawState == "clear" {
            state = .clear
        } else if let parsed = ProgramStatusState(rawValue: rawState) {
            state = .state(parsed)
        } else {
            return nil
        }
        var report = ProgramStatusReport(id: pairs["id"], state: state)
        if state == .state(.blocked), let kind = pairs["kind"].flatMap(ProgramStatusKind.init(rawValue:)) {
            report.kind = kind
        }
        if state == .state(.working) || state == .state(.blocked), let progress = parseProgress(pairs["progress"]) {
            report.progress = progress
        }
        if let app = pairs["app"], !app.isEmpty, app.unicodeScalars.allSatisfy(isAppScalar) {
            report.app = app
        }
        if let msg = texts["msg"], !msg.isEmpty { report.msg = msg }
        if let title = texts["title"], !title.isEmpty { report.title = title }
        return report
    }

    private static func isWithinCaps(key: String, value: String) -> Bool {
        guard key.utf8.count <= maxKeyBytes else { return false }
        switch key {
        case "app": return value.utf8.count <= maxAppBytes
        case "msg": return value.utf8.count <= maxMsgEncoded
        case "title": return value.utf8.count <= maxTitleEncoded
        case "id": return isValidID(value)
        default: return true
        }
    }

    private static func isValidID(_ id: String) -> Bool {
        guard id.count <= maxIDLength else { return false }
        let segments = id.split(separator: "/", omittingEmptySubsequences: false)
        return segments.count <= maxIDDepth && segments.allSatisfy { segment in
            (1 ... maxIDSegmentLength).contains(segment.count) && segment.unicodeScalars.allSatisfy(isAppScalar)
        }
    }

    /// `^0*(\d{1,3})$` ve ≤ 100.
    private static func parseProgress(_ raw: String?) -> Int? {
        guard let raw, !raw.isEmpty, raw.allSatisfy(\.isASCIIDigit) else { return nil }
        let digits = raw.drop { $0 == "0" }
        let significant = digits.isEmpty ? "0" : String(digits)
        guard significant.count <= 3, let value = Int(significant), value <= maxProgress else { return nil }
        return value
    }

    /// Base64 → tek satırlık UTF-8 metin; herhangi bir ihlalde `nil` (rapor düşer).
    private static func decodeText(_ encoded: String, maxDecoded: Int) -> String? {
        guard isBase64(encoded) else { return nil }
        let unpadded = String(encoded.dropLast(trailingPadding(encoded)))
        guard unpadded.count % 4 != 1 else { return nil }
        let padded = unpadded + String(repeating: "=", count: (4 - unpadded.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), data.count <= maxDecoded,
              let text = String(data: data, encoding: .utf8) else { return nil }
        let hasControl = text.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || (0x7F ... 0x9F).contains(scalar.value)
        }
        return hasControl ? nil : text
    }

    // MARK: - Dilbilgisi (Orca regex'lerinin karakter karşılıkları)

    /// `^[a-z]+$`
    private static func isKey(_ key: String) -> Bool {
        !key.isEmpty && key.unicodeScalars.allSatisfy { ("a" ... "z").contains($0) }
    }

    /// `^[A-Za-z0-9_.,+/=-]*$`
    private static func isValue(_ value: String) -> Bool {
        value.unicodeScalars.allSatisfy { isAlphanumeric($0) || "_.,+/=-".unicodeScalars.contains($0) }
    }

    /// `[A-Za-z0-9_.+-]` (uygulama kimliği ve kimlik segmenti).
    private static func isAppScalar(_ scalar: Unicode.Scalar) -> Bool {
        isAlphanumeric(scalar) || "_.+-".unicodeScalars.contains(scalar)
    }

    /// `^[A-Za-z0-9+/]*={0,2}$`
    private static func isBase64(_ value: String) -> Bool {
        let padding = trailingPadding(value)
        guard padding <= 2 else { return false }
        return value.dropLast(padding).unicodeScalars.allSatisfy { isAlphanumeric($0) || $0 == "+" || $0 == "/" }
    }

    private static func trailingPadding(_ value: String) -> Int {
        value.reversed().prefix { $0 == "=" }.count
    }

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar) || ("0" ... "9").contains(scalar)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
