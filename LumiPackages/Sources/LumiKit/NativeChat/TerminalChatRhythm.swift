import CoreGraphics

/// İki satır arasındaki boşluk (karar 214): bir blok ile diğeri arasında geniş,
/// ajanın aynı turdaki ardışık adımları arasında dar. Boşluk iki komşuya da
/// bağlı olduğu için yığının sabiti değil satırın değeridir. Ölçeklenmemiş.
public enum TerminalChatRhythm {
    public static let block: CGFloat = 16
    public static let step: CGFloat = 8
    /// Buluşan iki tek satırlık olay (alt ajan satırları).
    public static let event: CGFloat = 6

    public static func gap(above: TerminalChatEntry?, below: TerminalChatEntry) -> CGFloat {
        guard let above else { return 0 }
        // Komutun çıktısı komuta aittir.
        if above.kind == .command, below.kind == .notice || below.kind == .report { return step }
        guard !above.isUserSide, !below.isUserSide else { return block }
        if above.kind == .turnBar { return below.isWork || below.kind == .compaction ? step : block }
        if above.kind == .agent, below.kind == .agent { return event }
        guard above.isAgentStep, below.isAgentStep, above.turnID == below.turnID else { return block }
        // Cevap, kendisini hazırlayan işten bir blok ayrılır.
        return above.isWork && below.kind == .message ? block : step
    }

    /// Listenin sonundaki etkinlik satırının üstü.
    public static func gapAboveActivity(after above: TerminalChatEntry?) -> CGFloat {
        guard let above else { return 0 }
        return above.isUserSide ? block : step
    }
}

private extension TerminalChatEntry {
    var isUserSide: Bool { kind == .command || (kind == .message && author == .user) }

    /// Ajanın görünmeyen emeği: araç, düşünce, alt ajan.
    var isWork: Bool { kind == .tools || kind == .reasoning || kind == .agent }

    /// Anlatım (işin yanında söylenen söz) cevap değildir.
    var isAnswerCandidate: Bool { kind == .message && author == .assistant && !isNarration }

    var isAgentStep: Bool { isWork || (kind == .message && author == .assistant) }
}

/// Satırın, komşularına ve turun durumuna bağlı çizim rolü. Liste çizilen
/// aralık için bir kez hesaplar; satır başka hiçbir satıra bakmaz.
public struct TerminalChatRowRole: Sendable, Equatable {
    public enum Answer: Sendable, Equatable {
        case none
        /// Biten bir turun cevabı: eylemleri üzerine gelince görünür.
        case older
        /// Sohbetin son cevabı: eylemleri hep görünür.
        case newest
    }

    /// Ölçeklenmemiş (`TerminalChatRhythm`).
    public var gapAbove: CGFloat
    /// Yürüyen turun son araç satırı — çağrılar arasındaki boşlukta da canlıdır,
    /// yoksa cümle geçmiş / geniş zaman arasında gidip gelirdi.
    public var isLive: Bool
    /// Satırın turu sürüyor: sonucu gelmemiş çağrı koşuyordur.
    public var isTurnRunning: Bool
    /// Sohbetin son satırı: cevabı gelmemiş soru hâlâ bekliyordur.
    public var isTrailing: Bool
    public var answer: Answer

    public init(
        gapAbove: CGFloat = TerminalChatRhythm.block, isLive: Bool = false, isTurnRunning: Bool = false,
        isTrailing: Bool = false, answer: Answer = .none
    ) {
        self.gapAbove = gapAbove
        self.isLive = isLive
        self.isTurnRunning = isTurnRunning
        self.isTrailing = isTrailing
        self.answer = answer
    }

    /// `entries` ile aynı sırada. Son turun sürüp sürmediğini çubuğu söyler (izin
    /// beklerken ajan çalışmıyordur ama tur sürer); çubuğu dilimde değilse
    /// `isWorking`. `reachesEnd == false`: sohbetin sonu dilimin dışındadır.
    public static func roles(
        for entries: ArraySlice<TerminalChatEntry>, isWorking: Bool, reachesEnd: Bool = true
    ) -> [TerminalChatRowRole] {
        let turns = turnIndices(entries)
        let runningTurn = reachesEnd && isLastTurnRunning(entries, turns: turns, isWorking: isWorking) ? turns.last : nil
        var answers: [Int: Int] = [:]
        var previous: TerminalChatEntry?
        var roles: [TerminalChatRowRole] = []
        roles.reserveCapacity(entries.count)
        for (offset, entry) in entries.enumerated() {
            let isRunning = turns[offset] == runningTurn
            let isTrailing = reachesEnd && offset == entries.count - 1
            roles.append(TerminalChatRowRole(
                gapAbove: TerminalChatRhythm.gap(above: previous, below: entry),
                isLive: isRunning && isTrailing && entry.kind == .tools,
                isTurnRunning: isRunning,
                isTrailing: isTrailing
            ))
            if !isRunning, entry.isAnswerCandidate { answers[turns[offset]] = offset }
            previous = entry
        }
        let newest = reachesEnd ? answers.max { $0.key < $1.key }?.value : nil
        for index in answers.values { roles[index].answer = index == newest ? .newest : .older }
        return roles
    }

    private static func isLastTurnRunning(
        _ entries: ArraySlice<TerminalChatEntry>, turns: [Int], isWorking: Bool
    ) -> Bool {
        guard let bar = entries.lastIndex(where: { $0.kind == .turnBar }), let turn = entries[bar].turn,
              turns[bar - entries.startIndex] == turns.last else { return isWorking }
        return turn.outcome == .running
    }

    /// Satır başına turun sırası. Turu bilinmeyen satırda yeni tur kullanıcının
    /// mesajıyla başlar.
    private static func turnIndices(_ entries: ArraySlice<TerminalChatEntry>) -> [Int] {
        var index = 0
        var previous: TerminalChatEntry?
        return entries.map { entry in
            defer { previous = entry }
            guard let previous else { return index }
            let startsTurn = if let turnID = entry.turnID, let previousID = previous.turnID {
                turnID != previousID
            } else {
                entry.kind == .message && entry.author == .user && !entry.isSteer
            }
            if startsTurn { index += 1 }
            return index
        }
    }
}
