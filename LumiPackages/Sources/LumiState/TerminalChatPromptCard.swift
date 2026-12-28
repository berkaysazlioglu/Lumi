import Foundation
import LumiKit
import LumiWire

/// İzin / soru kartının görünüm durumu (karar 214): katlanma, soru adımı ve
/// seçenek seçilince kenara konan serbest metin. Store'da yaşar — chat kapanıp
/// açılınca ya da kart katlanınca yarım cevap kaybolmaz.
public struct TerminalChatPromptCard: Sendable, Equatable {
    /// Hangi kart için; değişince durum sıfırlanır.
    let key: String?
    public var isCollapsed = false
    /// Gösterilen sorunun sırası.
    public var step = 0
    /// Klavyenin üstünde durduğu şık.
    public var focusedOption: Int?
    /// Soru → seçenek seçilince gönderilmeyen, alanda soluk duran metin.
    public var parkedTexts: [Int: String] = [:]

    init(key: String? = nil) {
        self.key = key
    }
}

public extension TerminalChatComposer {
    /// Ekrandaki karar: hook'un bildirdiği ya da yalnız TUI menüsü.
    private var promptKey: String? {
        decision?.id ?? decisionMenu.map { "menu:\($0.title)\n\($0.context)" }
    }

    /// O anki kartın durumu.
    var prompt: TerminalChatPromptCard {
        get { promptCard.key == promptKey ? promptCard : TerminalChatPromptCard(key: promptKey) }
        set { promptCard = newValue }
    }

    // MARK: - Soru cevapları

    /// Tek seçimde şık ile serbest metin birbirini dışlar: şık seçilince metin
    /// park edilir, seçili şıkka yeniden basmak seçimi kaldırır.
    func pickOption(_ option: Int, question: Int, multiSelect: Bool) {
        if !multiSelect, questionDraft.isSelected(question: question, option: option) {
            questionDraft.selections[question] = nil
            return
        }
        questionDraft = questionDraft.toggling(question: question, option: option, multiSelect: multiSelect)
        guard !multiSelect, let text = questionDraft.texts[question], !text.isEmpty else { return }
        prompt.parkedTexts[question] = text
        questionDraft = questionDraft.withText("", question: question)
    }

    /// Alanda görünen metin: gönderilecek olan, yoksa park edilmiş olan.
    func answerText(question: Int) -> String {
        if let text = questionDraft.texts[question], !text.isEmpty { return text }
        return prompt.parkedTexts[question] ?? ""
    }

    func typeAnswer(_ text: String, question: Int, multiSelect: Bool) {
        guard text != answerText(question: question) else { return }
        prompt.parkedTexts[question] = nil
        questionDraft = questionDraft.withText(text, question: question)
        if !multiSelect, !text.isEmpty { questionDraft.selections[question] = nil }
    }

    func isAnswered(question: Int) -> Bool {
        !(questionDraft.selections[question] ?? []).isEmpty
            || !(questionDraft.texts[question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Kartın rakam tuşları ne zaman basar (karar 214, Orca §5.5): kart yazarken
/// belirirse son YAZI tuşundan sonra bir süre uyur — yarım cümledeki bir rakam
/// izin vermesin.
///
/// - Yazı tuşu yalnız mesaj kutusuna yazılan değildir: kart belirince kutu
///   ekrandan kalkar ve klavye karta geçer. Karta düşüp atılan her harf uykuyu
///   yeniler (`noteStray`); yoksa üç saniyeden uzun süren bir cümlenin içindeki
///   `1` izni onaylardı.
/// - Reddedilen rakam / ↩ uykuyu YENİLEMEZ: yenileseydi klavyeden onaylamak
///   isteyen kullanıcı her basışta süreyi baştan başlatır, üç saniye hiç
///   basmadan beklemedikçe onaylayamazdı. Bekleyen kullanıcı en geç son yazı
///   tuşundan üç saniye sonra onaylar.
/// - Karta tık "buradayım" demektir ve hemen uyandırır (`engage`).
/// - Ok tuşu / Tab ancak uyku bitmişken uyandırır (`navigate`): imleci
///   gezdirmek için basılan ok da yazının parçasıdır. Gezinme tuşu uykuyu
///   uzatmaz — okla şık seçip ↩'e basmak çalışmaya devam eder.
public struct TerminalChatPromptKeyGuard: Sendable, Equatable {
    public static let quietPeriod: TimeInterval = 3

    private var engagedAt: Date?
    /// Karta düşen son yazı tuşu.
    private var strayAt: Date?

    public init() {}

    /// Karta tık.
    public mutating func engage(now: Date = Date()) {
        engagedAt = now
    }

    /// Karta düşüp atılan yazı tuşu (harf, noktalama, silme).
    public mutating func noteStray(now: Date = Date()) {
        strayAt = now
    }

    /// Ok tuşu / Tab: uyku bitmişse okur karta dönmüştür.
    public mutating func navigate(lastTypedAt: Date?, now: Date = Date()) {
        guard isAwake(lastTypedAt: lastTypedAt, now: now) else { return }
        engagedAt = now
    }

    /// Rakam / ↩ basar mı. Basılı tutulan tuşun tekrarı hiçbir zaman basmaz.
    public func allows(isRepeat: Bool, lastTypedAt: Date?, now: Date = Date()) -> Bool {
        !isRepeat && isAwake(lastTypedAt: lastTypedAt, now: now)
    }

    private func isAwake(lastTypedAt: Date?, now: Date) -> Bool {
        guard let typedAt = [lastTypedAt, strayAt].compactMap({ $0 }).max() else { return true }
        if let engagedAt, engagedAt > typedAt { return true }
        return now.timeIntervalSince(typedAt) >= Self.quietPeriod
    }
}
