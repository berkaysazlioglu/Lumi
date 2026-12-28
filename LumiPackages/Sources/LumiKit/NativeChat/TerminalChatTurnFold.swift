import Foundation

/// Biten turun cevabına katlanması (karar 214, Orca'nın kuralları). Cevap,
/// turun son düzyazısıdır; ayrıca yönlendirmeden önceki ve sonraki ilk cevap,
/// bir sorudan hemen önceki söz ve arka arkaya verilen cevaplar da kalır.
/// Transkriptte "bu cevaptır" işareti yoktur.
enum TerminalChatTurnFold {
    /// Sonu bildirilmemiş turun sonucu: cevapla bittiyse tamamdır.
    static func restingOutcome(of rows: ArraySlice<TerminalChatEntry>) -> TerminalChatTurn.Outcome {
        for index in rows.indices.reversed() {
            switch role(of: rows[index]) {
            case .reply: return .completed
            case .failure: return .failed
            case .thought, .work, .agent: return .interrupted
            case .prompt, .steer, .explanation: continue
            }
        }
        return .interrupted
    }

    /// Katlanınca gizlenen satırlar (dilimin kendi indeksleri).
    static func hiddenRows(in rows: ArraySlice<TerminalChatEntry>) -> [Int] {
        let answers = answerRows(in: rows)
        return rows.indices.filter { index in
            switch role(of: rows[index]) {
            case .reply, .failure, .thought, .work: !answers.contains(index)
            case .prompt, .steer, .agent, .explanation: false
            }
        }
    }

    /// Ajan bu turda bir şey yaptı mı (komut çıktısı ve sıkıştırma iş değildir).
    static func hasWork(_ rows: ArraySlice<TerminalChatEntry>) -> Bool {
        rows.contains { row in
            switch role(of: row) {
            case .reply, .failure, .thought, .work, .agent: true
            case .prompt, .steer, .explanation: false
            }
        }
    }

    // MARK: - Satırın turdaki yeri

    private enum Role {
        case prompt
        case steer
        case reply
        case failure
        /// Düşünce ya da işin yanında söylenen söz: cevap sayılmaz.
        case thought
        case work
        /// Turdan uzun yaşar (ajan kartı).
        case agent
        /// Turu açıklar: sıkıştırma, komut çıktısı, uyarı.
        case explanation
    }

    private static func role(of row: TerminalChatEntry) -> Role {
        switch row.kind {
        case .message:
            if row.author == .user { return row.isSteer ? .steer : .prompt }
            return row.isNarration ? .thought : .reply
        case .tools: return .work
        case .reasoning: return .thought
        case .agent: return .agent
        case .alert: return row.alert?.tone == .error || row.alert?.usageLimit != nil ? .failure : .explanation
        case .command, .notice, .report, .compaction, .turnBar, .changedFiles, .divider: return .explanation
        }
    }

    private static func isQuestion(_ row: TerminalChatEntry) -> Bool {
        guard row.kind == .tools, row.steps.count == 1, let call = row.steps[0].call else { return false }
        return TerminalChatToolSummary.isQuestion(call)
    }

    // MARK: - Cevaplar

    private struct AnswerSearch {
        var answers: Set<Int> = []
        /// Düşünceyle bölünmüş tek cevabın sonraki parçası → önceki parçası;
        /// parçalar birlikte görünür ya da birlikte katlanır.
        var splitFrom: [Int: Int] = [:]
        var steerReplies: Set<Int> = []
        var latest: Int?
        /// Son çizilen satır (düşünce ve ajan kartı hariç) ve cevap olup olmadığı.
        var previous: (index: Int, isReply: Bool)?
        var lastThought: Int?
        var awaitsSteerReply = false

        mutating func closeAnswer(awaitsSteerReply: Bool) {
            if let latest { answers.insert(latest) }
            latest = nil
            self.awaitsSteerReply = awaitsSteerReply
        }

        mutating func addReply(_ index: Int) {
            latest = index
            if awaitsSteerReply {
                awaitsSteerReply = false
                steerReplies.insert(index)
                answers.insert(index)
            }
            guard let previous, previous.isReply else { return }
            guard (lastThought ?? -1) > previous.index else {
                answers.insert(previous.index)
                return
            }
            splitFrom[index] = previous.index
            if steerReplies.contains(previous.index) {
                steerReplies.insert(index)
                answers.insert(index)
            }
        }
    }

    private static func answerRows(in rows: ArraySlice<TerminalChatEntry>) -> Set<Int> {
        var search = AnswerSearch()
        for index in rows.indices {
            let role = role(of: rows[index])
            switch role {
            case .steer, .prompt: search.closeAnswer(awaitsSteerReply: role == .steer)
            case .thought:
                search.lastThought = index
                continue
            case .agent: continue
            case .work:
                if let latest = search.latest, latest == search.previous?.index, isQuestion(rows[index]) {
                    search.answers.insert(latest)
                }
            case .explanation: break
            case .failure: search.latest = index
            case .reply: search.addReply(index)
            }
            search.previous = (index, role == .reply)
        }
        if let latest = search.latest { search.answers.insert(latest) }
        for index in rows.indices.reversed() where search.answers.contains(index) {
            if let piece = search.splitFrom[index] { search.answers.insert(piece) }
        }
        return search.answers
    }

    // MARK: - Değişen dosyalar

    /// Turun düzenlediği dosyalar, ilk dokunulma sırasıyla; aynı dosyanın
    /// düzenlemeleri birleşir, yeniden adlandırma izlenir.
    static func changedFiles(in rows: ArraySlice<TerminalChatEntry>) -> TerminalChatChangedFiles? {
        var files: [MergedFile] = []
        for index in rows.indices where rows[index].kind == .tools {
            for step in rows[index].steps {
                guard case .call(let call) = step, !call.changes.isEmpty, call.isFinished, !call.isError else { continue }
                for change in call.changes { merge(change, into: &files) }
            }
        }
        // Aynı turda oluşturulup silinen dosyadan geriye bir şey kalmaz.
        let kept = files.filter { !($0.isNew && $0.kind == .deleted) }
        return kept.isEmpty ? nil : TerminalChatChangedFiles(files: kept.map(\.file))
    }

    private struct MergedFile {
        var path: String
        var kind: TerminalChatFileChange.Kind
        /// Dosya bu turda doğdu.
        let isNew: Bool
        var diffs: [TerminalChatDiff]

        var file: TerminalChatChangedFiles.File {
            TerminalChatChangedFiles.File(
                path: path, kind: kind, diffs: diffs,
                additions: diffs.reduce(0) { $0 + $1.additions }, deletions: diffs.reduce(0) { $0 + $1.deletions }
            )
        }
    }

    private static func merge(_ change: TerminalChatFileChange, into files: inout [MergedFile]) {
        let source = change.previousPath ?? change.path
        guard let index = files.lastIndex(where: { $0.path == source }) else {
            files.append(MergedFile(
                path: change.path, kind: change.kind, isNew: change.kind == .added, diffs: change.diff.map { [$0] } ?? []
            ))
            return
        }
        files[index].path = change.path
        files[index].kind = mergedKind(files[index], change.kind)
        if let diff = change.diff { files[index].diffs.append(diff) }
    }

    private static func mergedKind(
        _ file: MergedFile, _ next: TerminalChatFileChange.Kind
    ) -> TerminalChatFileChange.Kind {
        switch next {
        case .deleted: .deleted
        case .added: file.isNew ? .added : .edited
        case .renamed: file.isNew ? .added : .renamed
        case .edited: file.kind == .deleted ? .edited : file.kind
        }
    }
}
