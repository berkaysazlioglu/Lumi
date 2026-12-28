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
/// belirirse son tuştan sonra bir süre uyur — yarım cümledeki bir rakam izin
/// vermesin. Karta tık, Tab ya da ok tuşu "buradayım" demektir ve uyandırır.
public struct TerminalChatPromptKeyGuard: Sendable, Equatable {
    public static let quietPeriod: TimeInterval = 3

    private var engagedAt: Date?

    public init() {}

    public mutating func engage(now: Date = Date()) {
        engagedAt = now
    }

    /// Basılı tutulan tuşun tekrarı hiçbir zaman basmaz.
    public func allows(isRepeat: Bool, lastTypedAt: Date?, now: Date = Date()) -> Bool {
        guard !isRepeat else { return false }
        guard let lastTypedAt else { return true }
        if let engagedAt, engagedAt > lastTypedAt { return true }
        return now.timeIntervalSince(lastTypedAt) >= Self.quietPeriod
    }
}
