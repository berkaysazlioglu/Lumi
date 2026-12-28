import Foundation

/// Ham satırlardan çizilen satırlara (karar 214): tur çubuklarını ekler, biten
/// turu cevabına katlar, turun değiştirdiği dosyaların kartını koyar.
///
/// Saf fonksiyondur; açık turlar store'da tutulur. Dönen satırlar düz bir
/// listedir — pencere ve kaydırma sabitleyicisi onları olduğu gibi kullanır.
public enum TerminalChatTurnProjection {
    private static let barPrefix = "turn:"
    private static let filesPrefix = "files:"

    public static func project(
        entries: [TerminalChatEntry],
        turns: [TerminalChatTurn],
        expanded: Set<String>,
        showsFileChanges: Bool,
        isWorking: Bool
    ) -> [TerminalChatEntry] {
        var projector = TerminalChatTurnProjector()
        return projector.project(
            entries: entries, turns: turns, expanded: expanded, showsFileChanges: showsFileChanges, isWorking: isWorking
        )
    }

    /// Yürüyen tur: sonu gelmemiş son tur, ajan çalışırken.
    public static func runningTurnID(turns: [TerminalChatTurn], isWorking: Bool) -> String? {
        guard isWorking, let last = turns.last, last.outcome == .running else { return nil }
        return last.id
    }

    public static func barID(ofTurn turnID: String) -> String { barPrefix + turnID }
    static func filesID(ofTurn turnID: String) -> String { filesPrefix + turnID }
}

/// Projeksiyonun biten turları hatırlayan hâli: transkripte her satır
/// düştüğünde yalnız değişen tur yeniden hesaplanır, kalanı kopyalanır.
public struct TerminalChatTurnProjector: Sendable {
    /// Biten turun katlanma bilgisi; tur ya da satır sayısı değişince düşer.
    private struct Settled: Sendable {
        let revision: Int
        let rowCount: Int
        /// Dilimin başına göre gizlenen satırlar.
        let hidden: Set<Int>
        let hasWork: Bool
        let restingOutcome: TerminalChatTurn.Outcome
        let files: TerminalChatChangedFiles?
    }

    private var settled: [String: Settled] = [:]

    public init() {}

    public mutating func project(
        entries: [TerminalChatEntry],
        turns: [TerminalChatTurn],
        expanded: Set<String>,
        showsFileChanges: Bool,
        isWorking: Bool
    ) -> [TerminalChatEntry] {
        guard !turns.isEmpty else { return entries }
        if settled.count > turns.count { prune(keeping: turns) }
        let running = TerminalChatTurnProjection.runningTurnID(turns: turns, isWorking: isWorking)
        var output: [TerminalChatEntry] = []
        var index = 0
        var position = 0
        while index < entries.count {
            guard let id = entries[index].turnID,
                  let found = turns[position...].firstIndex(where: { $0.id == id }) else {
                output.append(entries[index])
                index += 1
                continue
            }
            position = found
            let rows = entries[index..<Self.end(of: id, startingAt: index, in: entries)]
            if id == running {
                Self.appendRunning(turns[found], rows: rows, to: &output)
            } else {
                appendSettled(
                    turns[found], rows: rows, isExpanded: expanded.contains(id),
                    showsFileChanges: showsFileChanges, to: &output
                )
            }
            index = rows.endIndex
        }
        return output
    }

    /// Turun son satırının ardı; araya giren tursuz satırlar (komut) dahildir.
    private static func end(of id: String, startingAt start: Int, in entries: [TerminalChatEntry]) -> Int {
        var end = start + 1
        for index in (start + 1)..<max(entries.count, start + 1) {
            guard let other = entries[index].turnID else { continue }
            guard other == id else { break }
            end = index + 1
        }
        return end
    }

    private mutating func prune(keeping turns: [TerminalChatTurn]) {
        let known = Set(turns.map(\.id))
        settled = settled.filter { known.contains($0.key) }
    }

    // MARK: - Yürüyen tur

    private static func appendRunning(
        _ turn: TerminalChatTurn, rows: ArraySlice<TerminalChatEntry>, to output: inout [TerminalChatEntry]
    ) {
        let work = firstWorkRow(in: rows)
        output.append(contentsOf: rows[..<work])
        output.append(bar(TerminalChatTurn(id: turn.id, startedAt: turn.startedAt)))
        output.append(contentsOf: rows[work...])
    }

    /// Çubuk mesajın (mesajların) hemen altındadır; mesajsız turda en üstte.
    private static func firstWorkRow(in rows: ArraySlice<TerminalChatEntry>) -> Int {
        rows.firstIndex { $0.author != .user } ?? rows.endIndex
    }

    private static func bar(_ turn: TerminalChatTurn) -> TerminalChatEntry {
        TerminalChatEntry(
            id: TerminalChatTurnProjection.barID(ofTurn: turn.id), author: .assistant, text: "",
            timestamp: turn.startedAt, kind: .turnBar, turn: turn, turnID: turn.id
        )
    }

    // MARK: - Biten tur

    private mutating func appendSettled(
        _ turn: TerminalChatTurn, rows: ArraySlice<TerminalChatEntry>, isExpanded: Bool,
        showsFileChanges: Bool, to output: inout [TerminalChatEntry]
    ) {
        let facts = facts(of: turn, rows: rows)
        // Sonu bildirilmemiş tur, son satırı cevap olana dek açık kalır: ajan
        // izin bekliyor ya da son satırları transkripte henüz düşmemiş olabilir.
        let isClosed = turn.outcome != .running || facts.restingOutcome != .interrupted
        let bar = settledBar(turn, facts: facts, lastRowAt: rows.last?.timestamp, isClosed: isClosed, isExpanded: isExpanded)
        let showsBar = facts.hasWork || (bar.outcome != .completed && bar.elapsedMs != nil)
        let work = Self.firstWorkRow(in: rows)
        output.append(contentsOf: rows[..<work])
        if showsBar { output.append(Self.bar(bar)) }
        if bar.hiddenCount == 0 || isExpanded {
            output.append(contentsOf: rows[work...])
        } else {
            for index in work..<rows.endIndex where !facts.hidden.contains(index - rows.startIndex) {
                output.append(rows[index])
            }
        }
        guard showsFileChanges, isClosed, let files = facts.files else { return }
        output.append(TerminalChatEntry(
            id: TerminalChatTurnProjection.filesID(ofTurn: turn.id), author: .assistant, text: "",
            timestamp: bar.endedAt, kind: .changedFiles, changedFiles: files, turnID: turn.id
        ))
    }

    private func settledBar(
        _ turn: TerminalChatTurn, facts: Settled, lastRowAt: Date?, isClosed: Bool, isExpanded: Bool
    ) -> TerminalChatTurn {
        var bar = turn
        bar.revision = 0
        if turn.outcome == .running {
            bar.outcome = isClosed ? facts.restingOutcome : .completed
            bar.endedAt = lastRowAt
        }
        bar.hiddenCount = isClosed ? facts.hidden.count : 0
        bar.isExpanded = isExpanded && bar.hiddenCount > 0
        return bar
    }

    private mutating func facts(of turn: TerminalChatTurn, rows: ArraySlice<TerminalChatEntry>) -> Settled {
        if let known = settled[turn.id], known.revision == turn.revision, known.rowCount == rows.count { return known }
        let facts = Settled(
            revision: turn.revision,
            rowCount: rows.count,
            hidden: Set(TerminalChatTurnFold.hiddenRows(in: rows).map { $0 - rows.startIndex }),
            hasWork: TerminalChatTurnFold.hasWork(rows),
            restingOutcome: TerminalChatTurnFold.restingOutcome(of: rows),
            files: TerminalChatTurnFold.changedFiles(in: rows)
        )
        settled[turn.id] = facts
        return facts
    }
}
