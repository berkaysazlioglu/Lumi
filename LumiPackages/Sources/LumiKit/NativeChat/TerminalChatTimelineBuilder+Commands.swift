import Foundation

/// Slash komutları ve çıktıları, sıkıştırma, mesaj kuyruğu, skill listesi.
extension TerminalChatTimelineBuilder {
    private static let clearCommand = "clear"
    /// Yerleşik olduğu hâlde ajanı çalıştıran komut.
    private static let agenticBuiltIn = "init"

    /// Komut kendi başına tur açmaz (`/model` bir iş değildir); ardından ajan
    /// çalışırsa tur komutla başlamış sayılır.
    mutating func appendCommand(name: String, args: String, record: TerminalTranscriptRecord) {
        openRun = nil
        let typed = HarnessInjectedTurn.CommandEnvelope(name: name, args: args).typedText
        if name == Self.clearCommand {
            appendRow(TerminalChatEntry(
                id: uniqueID(record.id), author: .assistant, text: typed, timestamp: record.timestamp,
                kind: .divider, divider: .contextCleared
            ))
            return
        }
        let entry = TerminalChatEntry(
            id: uniqueID(record.id), author: .user, text: typed, timestamp: record.timestamp, kind: .command,
            turnID: openTurnID
        )
        // `/compact` zarfı kendi sınırından sonra yazılır: sonucunun önüne geçer.
        if name == TerminalChatSlashCommands.compactName, let last = rows.indices.last, rows[last].kind == .compaction {
            shiftIndices(from: last, by: 1)
            rows.insert(entry, at: last)
            return
        }
        let row = appendRow(entry)
        let runsAgent = !HarnessInjectedTurn.isBuiltInCommand(name) || name == Self.agenticBuiltIn
        if !isTurnOpen { openerRow = runsAgent ? row : nil }
    }

    private var openTurnID: String? { isTurnOpen ? turns.last?.turn.id : nil }

    /// Bash modu: `! git status`.
    mutating func appendShellCommand(_ command: String, record: TerminalTranscriptRecord) {
        openRun = nil
        appendRow(TerminalChatEntry(
            id: uniqueID(record.id), author: .user, text: TerminalChatTimeline.shellPrefix + command,
            timestamp: record.timestamp, kind: .command, turnID: openTurnID
        ))
    }

    /// Yerel komutun çıktısı; modeli değiştirdiyse eskisi → yenisi ayracı olur.
    mutating func appendNotice(_ text: String, isError: Bool, record: TerminalTranscriptRecord) {
        openRun = nil
        let previousModel = modelName
        let announced = ClaudeModelName.announcedName(in: text)
        modelName = announced ?? modelName
        effort = ClaudeEffortLevel.announced(in: text) ?? effort
        let isSwitch = !isError && previousModel != nil && announced != nil && announced != previousModel
        let divider = isSwitch ? TerminalChatDivider.modelSwitch(from: previousModel ?? "", to: announced ?? "") : nil
        appendRow(TerminalChatEntry(
            id: uniqueID(record.id), author: .assistant, text: text, timestamp: record.timestamp,
            kind: divider == nil ? .notice : .divider, divider: divider, turnID: openTurnID, isError: isError
        ))
    }

    /// Komutun dökümü, hemen önündeki terminal çıktısının yerini alır.
    mutating func append(_ report: TerminalChatReport, record: TerminalTranscriptRecord) {
        openRun = nil
        var report = report
        let id: String
        if let notice = rows.last, notice.kind == .notice, !notice.isError {
            report = report.addingSuggestions(fromTerminalOutput: notice.text)
            id = notice.id
            rows.removeLast()
        } else {
            id = uniqueID(record.id)
        }
        appendRow(TerminalChatEntry(
            id: id, author: .assistant,
            text: [report.overview, report.details].filter { !$0.isEmpty }.joined(separator: TerminalChatTimeline.blockSeparator),
            timestamp: record.timestamp, kind: .report, report: report, turnID: openTurnID
        ))
    }

    // MARK: - Sıkıştırma

    /// Sınır kaydı; özet ondan önce geldiyse aynı satırı tamamlar.
    mutating func appendCompaction(_ compaction: TerminalChatCompaction, record: TerminalTranscriptRecord) {
        commitLiveThought(at: record.timestamp)
        openRun = nil
        contextTokens = compaction.postTokens ?? contextTokens
        if let row = openCompaction, var existing = rows[row].compaction, existing.trigger == nil {
            existing.trigger = compaction.trigger
            existing.preTokens = compaction.preTokens
            existing.postTokens = compaction.postTokens
            rows[row].compaction = existing
            openCompaction = nil
            return
        }
        openCompaction = appendCompactionRow(compaction, record: record)
    }

    mutating func attachSummary(_ summary: String, record: TerminalTranscriptRecord) {
        openRun = nil
        if let row = openCompaction, rows[row].compaction?.summary == nil {
            rows[row].compaction?.summary = summary
            rows[row].text = summary
            rows[row].copyText = summary
            openCompaction = nil
            return
        }
        openCompaction = appendCompactionRow(TerminalChatCompaction(summary: summary), record: record)
    }

    private mutating func appendCompactionRow(
        _ compaction: TerminalChatCompaction, record: TerminalTranscriptRecord
    ) -> Int {
        appendRow(TerminalChatEntry(
            id: uniqueID("compact:" + record.id), author: .assistant, text: compaction.summary ?? "",
            timestamp: record.timestamp, kind: .compaction, compaction: compaction, turnID: openTurnID
        ))
    }

    // MARK: - Oturum

    mutating func mergeSkills(_ listed: [TerminalChatSkill], isInitial: Bool) {
        guard !isInitial else {
            skills = listed
            return
        }
        let known = Set(skills.map(\.name))
        skills.append(contentsOf: listed.filter { !known.contains($0.name) })
    }

    mutating func apply(_ operation: TerminalChatQueueOperation, timestamp: Date?) {
        switch operation {
        case .enqueue(let text):
            queue.append((text, timestamp))
        case .dequeue:
            if !queue.isEmpty { queue.removeFirst() }
        case .remove(let text), .pop(let text):
            if let index = queue.firstIndex(where: { $0.text == text }) { queue.remove(at: index) }
            if case .pop = operation { popped.append(text) }
        }
    }

    /// Kuyruktaki KULLANICI mesajları; terminalden önce kuyruğa girmiş
    /// olanları teslim edecek süreç artık yoktur. İçeriksiz kayıt (`/compact`
    /// gibi bir komut ya da metni kuyruk kaydına yazılmayan görselli mesaj)
    /// bildirimler gibi sıradaki yerini tutar ama gösterilecek metni yoktur.
    func queuedPrompts(liveSince: Date?) -> [String] {
        queue.filter { item in
            if item.text.isEmpty || item.text.hasPrefix("<") { return false }
            guard let liveSince, let queued = item.timestamp else { return true }
            return queued >= liveSince
        }.map(\.text)
    }
}
