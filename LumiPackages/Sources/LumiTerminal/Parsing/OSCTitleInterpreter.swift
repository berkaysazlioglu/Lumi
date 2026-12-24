/// OSC 0/2 title payload'ının ajandan bağımsız yorumu (Electron paritesi).
/// Semantik implementasyonları bu saf yardımcıyı paylaşır (DRY).
enum OSCTitleInterpreter {
    /// Title taşıyan OSC kodları.
    static let titleCodes: Set<Int> = [0, 2]

    /// ✳ (U+2733) = Claude idle işareti.
    static let idleMarkScalar: Unicode.Scalar = "\u{2733}"

    static func hasIdleMark(_ raw: String) -> Bool {
        raw.unicodeScalars.first == idleMarkScalar
    }

    /// ✳ prefix → false (idle); boş title → nil (karar yok); aksi → true.
    static func isWorking(_ raw: String) -> Bool? {
        if hasIdleMark(raw) { return false }
        return raw.isEmpty ? nil : true
    }

    /// Ajanların başlığın önüne koyduğu yıldız/asterisk işaretleri (✢ ✳ ✶ ✻ ✽ ✦…).
    private static let starMarks: ClosedRange<UInt32> = 0x2722...0x274B

    /// Braille spinner kareleri (⠂ ⠐ ⠋ ⠙…).
    private static let brailleSpinner: ClosedRange<UInt32> = 0x2800...0x28FF

    /// Metinle yazılan işaretler; boşluk şarttır (`*foo` addır). Köşeli olanlar
    /// Codex'in karar beklerken yanıp sönen işaretinin iki hâlidir — sökülmezse
    /// başlık saniyede bir değişirdi.
    private static let textMarks = ["* ", "[ ! ] ", "[ . ] "]

    /// Baştaki durum işaretini ve ardındaki boşluğu söker. İşaret taşımayan
    /// başlık olduğu gibi kalır (karar 213): Codex boştayken, Claude açılışta ve
    /// resume'da adı ikonsuz yazar — ilk karakteri körlemesine atmak adın ilk
    /// harfini yutuyordu.
    static func stripLeadingStatusMark(_ raw: String) -> String {
        let title = raw.drop(while: \.isWhitespace)
        if let mark = textMarks.first(where: title.hasPrefix) {
            return String(title.dropFirst(mark.count).drop(while: \.isWhitespace))
        }
        guard let first = title.unicodeScalars.first, isStatusIcon(first) else { return String(title) }
        return String(title.dropFirst().drop(while: \.isWhitespace))
    }

    /// Emoji sunumlu karakterler (✨ gibi) durum işareti değil adın parçasıdır.
    private static func isStatusIcon(_ scalar: Unicode.Scalar) -> Bool {
        if brailleSpinner.contains(scalar.value) { return true }
        return starMarks.contains(scalar.value) && !scalar.properties.isEmojiPresentation
    }

    static func event(raw: String, hint: AgentHint?) -> OSCTitleEvent {
        let display = stripLeadingStatusMark(raw)
        return OSCTitleEvent(
            rawTitle: raw,
            displayTitle: display.isEmpty ? nil : display,
            isWorking: isWorking(raw),
            providerHint: hint
        )
    }
}
