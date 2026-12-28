import Foundation

/// Zaman çizelgesinin artımlı kurucusu (karar 207). Transkript sırayla
/// işlenen bir kayıt dizisidir: yeni kayıtlar eklendikçe önceki kayıtlar
/// yeniden işlenmez. `add` çağrılarının nasıl bölündüğü sonucu değiştirmez;
/// `TerminalChatTimeline.snapshot(from:)` aynı kurucunun tek seferlik hâlidir.
///
/// Satırlar yerinde değişir (karar 214): büyüyen araç satırı her çağrıda
/// kopyalanmaz. Çağrı satırları `+Calls`, turlar `+Turns`, komut ve sıkıştırma
/// `+Commands`, görev listesi `+Plan` uzantısındadır.
public struct TerminalChatTimelineBuilder: Sendable {
    struct CallLocation: Sendable {
        var row: Int
        var step: Int
    }

    /// İşlenen kayıt sayısı.
    public private(set) var recordCount = 0

    var rows: [TerminalChatEntry] = []

    // MARK: Satır bağları

    /// Açık araç / düşünce dizisinin ilk satırı.
    var openRun: Int?
    /// Çağrı kimliği → satırdaki yeri.
    var calls: [String: CallLocation] = [:]
    /// Sonucu gelmemiş çağrılar; tur kesilirse yarıda kalmış sayılırlar.
    var unfinished: Set<String> = []
    /// Aracın fiilen başladığı an (izin beklemesi hariç).
    var callStarts: [String: Date] = [:]
    /// Çağrı kimliği → ajan kartının satırı.
    var agents: [String: Int] = [:]
    /// Görev kimliği (ajan / arka plan shell) → çağrı kimliği.
    var taskOwners: [String: String] = [:]
    /// Ajan ya da arka plan shell'i taşıyan satırlar, sırasıyla.
    var activityRows: [Int] = []
    /// Özeti / sınırı bekleyen son sıkıştırma satırı.
    var openCompaction: Int?
    /// Kullanıcı mesajının devam ettiği kayıt → mesajın satırı.
    var promptAnchors: [String: Int] = [:]
    /// Kullanılmış satır kimlikleri (aynı kayıtta metin + araç + metin).
    var rowIDs: Set<String> = []

    // MARK: Turlar

    var turns: [TurnState] = []
    var pendingTurn: PendingTurn?
    /// Ajanı çalıştırabilecek son slash komutunun satırı; tur ilk işle açılır.
    var openerRow: Int?
    /// Tur yokken gelen görev haberi: ardından başlayan tur ona aittir.
    var triggeredAt: Date?
    var liveThought: TerminalChatReasoning?
    var lastRecordAt: Date?

    // MARK: Görev listesi ve limit

    var plans: [PlanMark] = []
    var planSteps: [String: CallLocation] = [:]
    var pendingEdits: [String: (edit: TerminalChatTaskEdit, call: TerminalChatToolCall)] = [:]
    var usageLimit: UsageLimitMark?

    // MARK: Oturum

    var modelName: String?
    var modelID: String?
    var effort: ClaudeEffortLevel?
    var effortID: String?
    var codexPermission: CodexPermissionMode?
    var skills: [TerminalChatSkill] = []
    var contextTokens: Int?
    var contextWindow: Int?
    var permissionMode: ClaudePermissionMode?
    /// Teslim edilmemiş mesajlar; görev bildirimleri de aynı kuyruktan
    /// geçtiği için sıra bozulmasın diye tutulur, gösterilmez.
    var queue: [(text: String, timestamp: Date?)] = []
    var popped: [String] = []

    public init() {}

    public mutating func add(_ records: [TerminalTranscriptRecord]) {
        for record in records { add(record) }
        recordCount += records.count
    }

    /// Konuşma bu satırdan öncesine geri sarıldı (karar 211). Claude Code bunu
    /// transkripte ancak bir sonraki mesajla yazar; chat o ana dek beklemez.
    public mutating func rewind(toEntryID id: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        truncate(to: index)
    }

    /// O ana kadar eklenen kayıtların satırları. Kurucuyu değiştirmez:
    /// `liveSince` kuralı (bitişi bildirilmemiş eski işler) kopyaya uygulanır.
    public func snapshot(liveSince: Date? = nil) -> TerminalChatSnapshot {
        var finished = self
        if let liveSince { finished.retireOrphans(liveSince: liveSince) }
        return TerminalChatSnapshot(
            entries: finished.rows,
            backgroundTasks: finished.backgroundTasks,
            modelName: modelName,
            effort: effort,
            skills: skills,
            modelID: modelID,
            contextTokens: contextTokens,
            permissionMode: permissionMode,
            queue: queuedPrompts(liveSince: liveSince),
            popped: popped,
            turns: finished.turns.map(\.turn),
            taskList: finished.dockedTaskList,
            liveReasoning: finished.isTurnOpen ? finished.liveThought : nil,
            usageLimit: usageLimit?.limit,
            contextWindow: contextWindow,
            effortID: effortID,
            codexPermission: codexPermission
        )
    }

    // MARK: - Kayıtlar

    private mutating func add(_ record: TerminalTranscriptRecord) {
        var hasActivity = false
        noteSession(record)
        switch record.role {
        case .assistant:
            hasActivity = addAssistant(record)
        case .user:
            addUser(record)
            hasActivity = true
        case .system:
            for part in record.parts { applySystem(part, record: record) }
        }
        guard hasActivity, let timestamp = record.timestamp else { return }
        lastRecordAt = timestamp
        if isTurnOpen { turns[turns.count - 1].lastActivityAt = timestamp }
    }

    private mutating func noteSession(_ record: TerminalTranscriptRecord) {
        if let name = record.model.flatMap(ClaudeModelName.displayName) {
            modelName = name
            modelID = record.model
        }
        effort = record.effort ?? effort
        effortID = record.effortID ?? effortID
        codexPermission = record.codexPermission ?? codexPermission
        contextTokens = record.contextTokens ?? contextTokens
    }

    /// `false`: kayıt yalnız defter bilgisi taşıyordu (model, token).
    private mutating func addAssistant(_ record: TerminalTranscriptRecord) -> Bool {
        var texts: [String] = []
        var hasActivity = false
        for part in record.parts {
            if case .contextWindow(let tokens) = part {
                contextWindow = tokens
                continue
            }
            hasActivity = true
            if case .text(let text) = part {
                texts.append(text)
                continue
            }
            flushAssistantText(&texts, record: record)
            switch part {
            case .narration(let text): appendProse(text, record: record, isNarration: true)
            case .toolUse(let call): append(call, record: record)
            case .agentUse(let run): append(run, record: record)
            case .reasoning(let thought): append(thought, record: record)
            case let .taskList(list, callID): append(list, callID: callID, record: record)
            case let .taskEdit(edit, call): pendingEdits[call.id] = (edit, call)
            default: applySystem(part, record: record)
            }
        }
        flushAssistantText(&texts, record: record)
        return hasActivity
    }

    private mutating func addUser(_ record: TerminalTranscriptRecord) {
        if let parent = record.parentID {
            // Karar 211: aynı kayıttan ikinci kez devam edildi — konuşma o
            // mesajdan öncesine geri sarılmış, sonrası terk edilmiştir.
            if let abandoned = promptAnchors[parent] { truncate(to: abandoned) }
            promptAnchors[parent] = rows.count
        }
        var texts: [String] = []
        var images: [TerminalChatImage] = []
        for part in record.parts {
            switch part {
            case .text(let text): texts.append(text)
            case .image(let image): images.append(image)
            case .toolResult(let result): attach(result, record: record)
            case .taskUpdate(let update):
                apply(update)
                noteTrigger(at: record.timestamp)
            case let .command(name, args): appendCommand(name: name, args: args, record: record)
            case .shellCommand(let command): appendShellCommand(command, record: record)
            case let .commandOutput(text, isError): appendNotice(text, isError: isError, record: record)
            case .commandReport(let report): append(report, record: record)
            case .compactSummary(let summary): attachSummary(summary, record: record)
            default: applySystem(part, record: record)
            }
        }
        guard !texts.isEmpty || !images.isEmpty else { return }
        appendPrompt(texts: texts, images: images, record: record)
    }

    private mutating func applySystem(_ part: TerminalTranscriptRecord.Part, record: TerminalTranscriptRecord) {
        switch part {
        case .compaction(let compaction): appendCompaction(compaction, record: record)
        case let .skills(listed, isInitial): mergeSkills(listed, isInitial: isInitial)
        case .queue(let operation): apply(operation, timestamp: record.timestamp)
        case .permissionMode(let mode): permissionMode = mode
        case .turn(.started): beginTurn(at: record.timestamp)
        case let .turn(.ended(outcome, durationMs)): endTurn(outcome, durationMs: durationMs, at: record.timestamp)
        case .alert(let alert): append(alert, record: record)
        case .rollback(let count): rollBack(turns: count)
        case .contextWindow(let tokens): contextWindow = tokens
        case .toolStarted(let id): callStarts[id] = record.timestamp
        case .toolDropped(let id): dropCall(id)
        default: break
        }
    }

    // MARK: - Mesajlar

    private mutating func flushAssistantText(_ texts: inout [String], record: TerminalTranscriptRecord) {
        guard !texts.isEmpty else { return }
        appendProse(texts.joined(separator: TerminalChatTimeline.blockSeparator), record: record, isNarration: false)
        texts = []
    }

    private mutating func appendProse(_ text: String, record: TerminalTranscriptRecord, isNarration: Bool) {
        commitLiveThought(at: record.timestamp)
        openRun = nil
        let id = uniqueID(record.id)
        appendRow(TerminalChatEntry(
            id: id, author: .assistant, text: text, timestamp: record.timestamp,
            turnID: turnForWork(rowID: id, at: record.timestamp), isNarration: isNarration
        ))
    }

    private mutating func appendPrompt(texts: [String], images: [TerminalChatImage], record: TerminalTranscriptRecord) {
        let original = texts.joined(separator: TerminalChatTimeline.blockSeparator)
        let display = TerminalChatImagePlaceholders.display(
            text: original, imageNumbers: Set(images.compactMap(\.pasteNumber))
        )
        commitLiveThought(at: record.timestamp)
        openRun = nil
        let id = uniqueID(record.id)
        // Ajanın kendi bildirdiği tur sürerken gelen mesaj da yönlendirmedir.
        let isSteer = isTurnOpen && (record.isSteer || turns[turns.count - 1].isExplicit)
        if !isSteer { openPromptTurn(id: id, at: record.timestamp) }
        appendRow(TerminalChatEntry(
            id: id, author: .user, text: display.text, timestamp: record.timestamp,
            copyText: original, images: images, inlineImageNumbers: display.inlineNumbers,
            turnID: turns.last?.turn.id, isSteer: isSteer
        ))
    }

    mutating func uniqueID(_ base: String) -> String {
        var id = base
        var suffix = rows.count
        while !rowIDs.insert(id).inserted {
            id = "\(base)#\(suffix)"
            suffix += 1
        }
        return id
    }

    // MARK: - Satır dizisi

    @discardableResult
    mutating func appendRow(_ entry: TerminalChatEntry) -> Int {
        rows.append(entry)
        touchTurn(ofRow: rows.count - 1)
        return rows.count - 1
    }

    /// Boşalan satır listeden kalkar; ondan sonraki bütün bağlar kayar.
    mutating func removeRow(at index: Int) {
        touchTurn(ofRow: index)
        rows.remove(at: index)
        if openRun == index { openRun = nil }
        shiftIndices(from: index + 1, by: -1)
    }

    /// `index` ve sonrasını gösteren bağlar `delta` kadar kayar.
    mutating func shiftIndices(from index: Int, by delta: Int) {
        guard index + min(delta, 0) < rows.count else { return }
        func shifted(_ row: Int) -> Int { row >= index ? row + delta : row }
        for (id, location) in calls where location.row >= index { calls[id]?.row += delta }
        for (id, location) in planSteps where location.row >= index { planSteps[id]?.row += delta }
        agents = agents.mapValues(shifted)
        promptAnchors = promptAnchors.mapValues(shifted)
        activityRows = activityRows.map(shifted)
        openRun = openRun.map(shifted)
        openCompaction = openCompaction.map(shifted)
        openerRow = openerRow.map(shifted)
        for turn in turns.indices { turns[turn].start = shifted(turns[turn].start) }
        for plan in plans.indices { plans[plan].row = shifted(plans[plan].row) }
        if let limit = usageLimit { usageLimit?.row = shifted(limit.row) }
    }

    /// `index` ve sonrası düşer; o satırlara bağlı kayıtlar da bırakılır.
    mutating func truncate(to index: Int) {
        guard index < rows.count else { return }
        rows.removeSubrange(index...)
        calls = calls.filter { $0.value.row < index }
        planSteps = planSteps.filter { $0.value.row < index }
        unfinished = unfinished.filter { calls[$0] != nil }
        agents = agents.filter { $0.value < index }
        promptAnchors = promptAnchors.filter { $0.value < index }
        activityRows.removeAll { $0 >= index }
        plans.removeAll { $0.row >= index }
        pendingEdits = [:]
        liveThought = nil
        pendingTurn = nil
        openRun = openRun.flatMap { $0 < index ? $0 : nil }
        openCompaction = openCompaction.flatMap { $0 < index ? $0 : nil }
        openerRow = openerRow.flatMap { $0 < index ? $0 : nil }
        if let limit = usageLimit, limit.row >= index { usageLimit = nil }
        turns.removeAll { $0.start >= index }
        if !turns.isEmpty { turns[turns.count - 1].turn.revision += 1 }
    }
}
