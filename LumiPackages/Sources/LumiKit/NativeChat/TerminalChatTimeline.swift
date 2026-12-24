import Foundation

/// Transkript kayıtlarından chat satırlarına saf dönüşüm (karar 192, 196).
///
/// - Kullanıcı metni/görseli → sağdaki balon (yer tutucular kırpılır).
/// - Asistan metni → soldaki markdown.
/// - Ardışık araç çağrıları (araya asistan metni ya da kullanıcı mesajı
///   girmedikçe; araç sonucu taşıyan user kayıtları grubu bölmez) → TEK araç
///   satırı. Sonuçlar `tool_use_id` ile çağrıya bağlanır: hata bayrağı, çıktı
///   ve görseller çağrıya iner. `Read`'in okuduğu görselin özgün dosyası
///   (`file_path`) görselin ilk adayıdır.
/// - Alt ajan çağrısı → kendi kartı; sonucu, görev bildirimi ve teslim raporu
///   karta işlenir. Arka planda başlatılan `Bash` çağrısı da bildirimiyle
///   güncellenir.
/// - Slash komutu → komut satırı, yerel çıktısı → not satırı (`/context`'te
///   tablolu döküm kartı), sıkıştırma sınırı + özeti → tek ayraç satırı. Claude
///   Code `/compact` zarfını sınırdan SONRA yazar; chat'te komut ayracın önüne
///   alınır (önce komut, sonra sonucu).
public enum TerminalChatTimeline {
    private static let blockSeparator = "\n\n"
    static let shellPrefix = "! "

    public static func entries(from records: [TerminalTranscriptRecord]) -> [TerminalChatEntry] {
        snapshot(from: records).entries
    }

    /// - Parameter liveSince: Claude sürecinin en erken başlamış olabileceği an
    ///   (terminalin doğuşu). Bundan ÖNCE başlatılıp bitişi hiç bildirilmemiş
    ///   arka plan görevi artık koşmuyordur (uygulama yeniden açıldı, oturum
    ///   resume edildi) — `stopped` sayılır.
    public static func snapshot(
        from records: [TerminalTranscriptRecord],
        liveSince: Date? = nil
    ) -> TerminalChatSnapshot {
        var builder = TerminalChatTimelineBuilder()
        builder.add(records)
        return builder.snapshot(liveSince: liveSince)
    }

    /// Satırlar inşa edilirken değişebilir (araç grubu büyür, sonuç gelir);
    /// bu yüzden ara modelde tutulur.
    fileprivate enum Draft: Sendable {
        case message(TerminalChatEntry)
        case tools(id: String, timestamp: Date?, calls: [TerminalChatToolCall])
        case agent(id: String, timestamp: Date?, run: TerminalChatAgentRun)
        case compaction(id: String, timestamp: Date?, compaction: TerminalChatCompaction)

        var entry: TerminalChatEntry {
            switch self {
            case .message(let entry):
                return entry
            case let .tools(id, timestamp, calls):
                return TerminalChatEntry(
                    id: id, author: .assistant, text: "", timestamp: timestamp, kind: .tools,
                    images: calls.flatMap(\.images), tools: calls
                )
            case let .agent(id, timestamp, run):
                return TerminalChatEntry(
                    id: id, author: .assistant, text: run.report ?? "", timestamp: timestamp,
                    kind: .agent, agent: run
                )
            case let .compaction(id, timestamp, compaction):
                return TerminalChatEntry(
                    id: id, author: .assistant, text: compaction.summary ?? "", timestamp: timestamp,
                    kind: .compaction, compaction: compaction
                )
            }
        }

        var timestamp: Date? {
            switch self {
            case .message(let entry): entry.timestamp
            case let .tools(_, timestamp, _), let .agent(_, timestamp, _), let .compaction(_, timestamp, _): timestamp
            }
        }
    }

    fileprivate struct Builder: Sendable {
        var entries: [Draft] = []
        var modelName: String?
        var effort: ClaudeEffortLevel?
        var skills: [TerminalChatSkill] = []
        /// Açık araç grubunun `entries` indeksi.
        var openGroup: Int?
        /// `tool_use.id` → (grup indeksi, çağrı indeksi).
        var callIndex: [String: (group: Int, call: Int)] = [:]
        /// `tool_use.id` → ajan kartının `entries` indeksi.
        var agentIndex: [String: Int] = [:]
        /// Görev kimliği (ajan / arka plan shell) → `tool_use.id`.
        var taskOwners: [String: String] = [:]
        /// Özeti / sınırı bekleyen son sıkıştırma satırı.
        var openCompaction: Int?
        /// Kullanılmış mesaj kimlikleri (aynı kayıtta metin + araç + metin).
        var messageIDs: Set<String> = []
        var modelID: String?
        var contextTokens: Int?
        var permissionMode: ClaudePermissionMode?
        /// Teslim edilmemiş mesajlar; görev bildirimleri de aynı kuyruktan
        /// geçtiği için sıra bozulmasın diye tutulur, gösterilmez.
        var queue: [(text: String, timestamp: Date?)] = []
        var popped: [String] = []
        /// Kullanıcı mesajının devam ettiği kayıt → mesajın `entries` indeksi.
        var promptAnchors: [String: Int] = [:]

        // MARK: Kayıtlar

        mutating func addAssistant(_ record: TerminalTranscriptRecord) {
            if let name = record.model.flatMap(ClaudeModelName.displayName) {
                modelName = name
                modelID = record.model
            }
            if let level = record.effort { effort = level }
            if let tokens = record.contextTokens { contextTokens = tokens }
            var texts: [String] = []
            for part in record.parts {
                switch part {
                case .text(let text):
                    texts.append(text)
                case .toolUse(let call):
                    flushAssistantText(&texts, record: record)
                    append(call, record: record)
                case .agentUse(let run):
                    flushAssistantText(&texts, record: record)
                    append(run, record: record)
                default:
                    continue
                }
            }
            flushAssistantText(&texts, record: record)
        }

        mutating func addUser(_ record: TerminalTranscriptRecord) {
            if let parent = record.parentID {
                // Karar 211: aynı kayıttan ikinci kez devam edildi — konuşma o
                // mesajdan öncesine geri sarılmış, sonrası terk edilmiştir.
                if let abandoned = promptAnchors[parent] { truncate(to: abandoned) }
                promptAnchors[parent] = entries.count
            }
            var texts: [String] = []
            var images: [TerminalChatImage] = []
            for part in record.parts {
                switch part {
                case .text(let text): texts.append(text)
                case .image(let image): images.append(image)
                case .toolResult(let result): attach(result)
                case .taskUpdate(let update): apply(update)
                case let .command(name, args): appendCommand(name: name, args: args, record: record)
                case .shellCommand(let command): appendShellCommand(command, record: record)
                case let .commandOutput(text, isError): appendNotice(text, isError: isError, record: record)
                case .commandReport(let report): append(report, record: record)
                case .compactSummary(let summary): attachSummary(summary, record: record)
                default: continue
                }
            }
            guard !texts.isEmpty || !images.isEmpty else { return }
            openGroup = nil
            let original = texts.joined(separator: TerminalChatTimeline.blockSeparator)
            let display = TerminalChatImagePlaceholders.display(
                text: original, imageNumbers: Set(images.compactMap(\.pasteNumber))
            )
            entries.append(.message(TerminalChatEntry(
                id: uniqueID(record.id), author: .user, text: display.text, timestamp: record.timestamp,
                copyText: original, images: images, inlineImageNumbers: display.inlineNumbers
            )))
        }

        mutating func addSystem(_ record: TerminalTranscriptRecord) {
            for part in record.parts {
                switch part {
                case .compaction(let compaction): appendCompaction(compaction, record: record)
                case let .skills(listed, isInitial): mergeSkills(listed, isInitial: isInitial)
                case .queue(let operation): apply(operation, timestamp: record.timestamp)
                case .permissionMode(let mode): permissionMode = mode
                default: continue
                }
            }
        }

        // MARK: Kuyruk ve geri sarma

        private mutating func apply(_ operation: TerminalChatQueueOperation, timestamp: Date?) {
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
        /// olanları teslim edecek süreç artık yoktur.
        func queuedPrompts(liveSince: Date?) -> [String] {
            queue.filter { item in
                if item.text.hasPrefix("<") { return false }
                guard let liveSince, let queued = item.timestamp else { return true }
                return queued >= liveSince
            }.map(\.text)
        }

        /// `index` ve sonrası düşer; o satırlara bağlı kayıtlar da bırakılır.
        mutating func truncate(to index: Int) {
            guard index < entries.count else { return }
            entries.removeSubrange(index...)
            callIndex = callIndex.filter { $0.value.group < index }
            agentIndex = agentIndex.filter { $0.value < index }
            promptAnchors = promptAnchors.filter { $0.value < index }
            if let group = openGroup, group >= index { openGroup = nil }
            if let compaction = openCompaction, compaction >= index { openCompaction = nil }
        }

        // MARK: Mesaj ve araç satırları

        private mutating func uniqueID(_ base: String) -> String {
            let id = messageIDs.contains(base) ? "\(base)#\(entries.count)" : base
            messageIDs.insert(id)
            return id
        }

        private mutating func flushAssistantText(_ texts: inout [String], record: TerminalTranscriptRecord) {
            guard !texts.isEmpty else { return }
            openGroup = nil
            entries.append(.message(TerminalChatEntry(
                id: uniqueID(record.id), author: .assistant,
                text: texts.joined(separator: TerminalChatTimeline.blockSeparator), timestamp: record.timestamp
            )))
            texts = []
        }

        private mutating func append(_ call: TerminalChatToolCall, record: TerminalTranscriptRecord) {
            if let group = openGroup, case .tools(let id, let timestamp, var calls) = entries[group] {
                callIndex[call.id] = (group, calls.count)
                calls.append(call)
                entries[group] = .tools(id: id, timestamp: timestamp, calls: calls)
                return
            }
            openGroup = entries.count
            callIndex[call.id] = (entries.count, 0)
            entries.append(.tools(id: uniqueID("tools:" + record.id), timestamp: record.timestamp, calls: [call]))
        }

        private mutating func append(_ run: TerminalChatAgentRun, record: TerminalTranscriptRecord) {
            openGroup = nil
            agentIndex[run.toolUseID] = entries.count
            entries.append(.agent(id: "agent:" + run.toolUseID, timestamp: record.timestamp, run: run))
        }

        private mutating func attach(_ result: TerminalChatToolResult) {
            if let index = agentIndex[result.toolUseID] {
                attach(result, toAgentAt: index)
                return
            }
            guard let location = callIndex[result.toolUseID],
                  case .tools(let id, let timestamp, var calls) = entries[location.group] else { return }
            var call = calls[location.call]
            call.isError = result.isError
            call.output = result.output
            call.diff = result.diff
            call.images = TerminalChatTimeline.preferOriginalFile(result.images, of: call)
            if let taskID = result.backgroundTaskID {
                call.shell = TerminalChatShellRun(taskID: taskID)
                taskOwners[taskID] = call.id
            }
            calls[location.call] = call
            entries[location.group] = .tools(id: id, timestamp: timestamp, calls: calls)
        }

        private mutating func attach(_ result: TerminalChatToolResult, toAgentAt index: Int) {
            guard case .agent(let id, let timestamp, var run) = entries[index] else { return }
            let outcome = result.agent
            if let agentID = outcome?.agentID {
                run.agentID = agentID
                taskOwners[agentID] = run.toolUseID
            }
            if outcome?.isLaunch == true {
                run.status = .background
            } else {
                run.status = result.isError ? .failed : .completed
                run.report = outcome?.report ?? (result.isError ? result.output : run.report)
                run.toolUses = outcome?.toolUses ?? run.toolUses
                run.tokens = outcome?.tokens ?? run.tokens
                run.durationMs = outcome?.durationMs ?? run.durationMs
            }
            entries[index] = .agent(id: id, timestamp: timestamp, run: run)
        }

        // MARK: Arka plan görevleri

        private mutating func apply(_ update: TerminalChatTaskUpdate) {
            guard let owner = update.toolUseID.flatMap({ known($0) }) ?? taskOwners[update.taskID] else { return }
            if let index = agentIndex[owner], case .agent(let id, let timestamp, var run) = entries[index] {
                run.agentID = run.agentID ?? update.taskID
                taskOwners[update.taskID] = owner
                switch update.outcome {
                case .completed: run.status = .completed
                case .failed: run.status = .failed
                case .stopped: run.status = .stopped
                case nil: break
                }
                run.report = update.report ?? run.report
                run.toolUses = update.toolUses ?? run.toolUses
                run.tokens = update.tokens ?? run.tokens
                run.durationMs = update.durationMs ?? run.durationMs
                entries[index] = .agent(id: id, timestamp: timestamp, run: run)
                return
            }
            guard let outcome = update.outcome, let location = callIndex[owner],
                  case .tools(let id, let timestamp, var calls) = entries[location.group],
                  var shell = calls[location.call].shell else { return }
            switch outcome {
            case .completed: shell.status = .completed
            case .failed: shell.status = .failed
            case .stopped: shell.status = .stopped
            }
            shell.summary = update.summary ?? shell.summary
            calls[location.call].shell = shell
            entries[location.group] = .tools(id: id, timestamp: timestamp, calls: calls)
        }

        private func known(_ toolUseID: String) -> String? {
            agentIndex[toolUseID] != nil || callIndex[toolUseID] != nil ? toolUseID : nil
        }

        /// `liveSince`'ten önce başlatılıp hâlâ "koşuyor" görünen görevler ölüdür.
        mutating func retireOrphans(liveSince: Date?) {
            guard let liveSince else { return }
            for index in entries.indices {
                guard let started = entries[index].timestamp, started < liveSince else { continue }
                switch entries[index] {
                case .agent(let id, let timestamp, var run) where run.isRunning:
                    run.status = .stopped
                    entries[index] = .agent(id: id, timestamp: timestamp, run: run)
                case .tools(let id, let timestamp, var calls):
                    var changed = false
                    for callIndex in calls.indices where calls[callIndex].shell?.status == .running {
                        calls[callIndex].shell?.status = .stopped
                        changed = true
                    }
                    if changed { entries[index] = .tools(id: id, timestamp: timestamp, calls: calls) }
                default:
                    continue
                }
            }
        }

        var backgroundTasks: [TerminalChatBackgroundTask] {
            entries.flatMap { draft -> [TerminalChatBackgroundTask] in
                switch draft {
                case let .agent(id, _, run) where run.status == .background:
                    return [TerminalChatBackgroundTask(id: run.toolUseID, kind: .agent, title: run.description, entryID: id)]
                case let .tools(id, _, calls):
                    return calls.filter { $0.shell?.status == .running }.map {
                        TerminalChatBackgroundTask(id: $0.id, kind: .shell, title: $0.label, entryID: id)
                    }
                default:
                    return []
                }
            }
        }

        // MARK: Komutlar ve sıkıştırma

        private mutating func appendCommand(name: String, args: String, record: TerminalTranscriptRecord) {
            openGroup = nil
            let typed = HarnessInjectedTurn.CommandEnvelope(name: name, args: args).typedText
            let entry = Draft.message(TerminalChatEntry(
                id: uniqueID(record.id), author: .user, text: typed, timestamp: record.timestamp, kind: .command
            ))
            // `/compact` zarfı kendi sınırından sonra yazılır: sonucunun önüne geçer.
            // Sınır son satır olduğundan başka hiçbir indeks kaymaz.
            if name == TerminalChatSlashCommands.compactName, let last = entries.indices.last,
               case .compaction = entries[last] {
                entries.insert(entry, at: last)
                if openCompaction == last { openCompaction = last + 1 }
                return
            }
            entries.append(entry)
        }

        /// Bash modu: `! git status`.
        private mutating func appendShellCommand(_ command: String, record: TerminalTranscriptRecord) {
            openGroup = nil
            entries.append(.message(TerminalChatEntry(
                id: uniqueID(record.id), author: .user, text: TerminalChatTimeline.shellPrefix + command,
                timestamp: record.timestamp, kind: .command
            )))
        }

        private mutating func appendNotice(_ text: String, isError: Bool, record: TerminalTranscriptRecord) {
            openGroup = nil
            if let name = ClaudeModelName.announcedName(in: text) { modelName = name }
            if let level = ClaudeEffortLevel.announced(in: text) { effort = level }
            entries.append(.message(TerminalChatEntry(
                id: uniqueID(record.id), author: .assistant, text: text, timestamp: record.timestamp,
                kind: .notice, isError: isError
            )))
        }

        /// Komutun dökümü, hemen önündeki terminal çıktısının yerini alır.
        private mutating func append(_ report: TerminalChatReport, record: TerminalTranscriptRecord) {
            openGroup = nil
            var report = report
            var id = record.id
            if case .message(let notice)? = entries.last, notice.kind == .notice, !notice.isError {
                report = report.addingSuggestions(fromTerminalOutput: notice.text)
                id = notice.id
                entries.removeLast()
            } else {
                id = uniqueID(id)
            }
            entries.append(.message(TerminalChatEntry(
                id: id, author: .assistant,
                text: [report.overview, report.details].filter { !$0.isEmpty }.joined(separator: TerminalChatTimeline.blockSeparator),
                timestamp: record.timestamp, kind: .report, report: report
            )))
        }

        /// Sınır kaydı; özet ondan önce geldiyse aynı satırı tamamlar.
        private mutating func appendCompaction(_ compaction: TerminalChatCompaction, record: TerminalTranscriptRecord) {
            openGroup = nil
            if let tokens = compaction.postTokens { contextTokens = tokens }
            if let index = openCompaction, case .compaction(let id, let timestamp, var existing) = entries[index],
               existing.trigger == nil {
                existing.trigger = compaction.trigger
                existing.preTokens = compaction.preTokens
                existing.postTokens = compaction.postTokens
                entries[index] = .compaction(id: id, timestamp: timestamp, compaction: existing)
                openCompaction = nil
                return
            }
            openCompaction = entries.count
            entries.append(.compaction(id: uniqueID("compact:" + record.id), timestamp: record.timestamp, compaction: compaction))
        }

        private mutating func attachSummary(_ summary: String, record: TerminalTranscriptRecord) {
            openGroup = nil
            if let index = openCompaction, case .compaction(let id, let timestamp, var existing) = entries[index],
               existing.summary == nil {
                existing.summary = summary
                entries[index] = .compaction(id: id, timestamp: timestamp, compaction: existing)
                openCompaction = nil
                return
            }
            openCompaction = entries.count
            entries.append(.compaction(
                id: uniqueID("compact:" + record.id), timestamp: record.timestamp,
                compaction: TerminalChatCompaction(summary: summary)
            ))
        }

        private mutating func mergeSkills(_ listed: [TerminalChatSkill], isInitial: Bool) {
            guard !isInitial else {
                skills = listed
                return
            }
            let known = Set(skills.map(\.name))
            skills.append(contentsOf: listed.filter { !known.contains($0.name) })
        }
    }

    /// `Read` bir görsel dosyasını okuduysa ilk görselin özgün dosyası odur.
    static func preferOriginalFile(_ images: [TerminalChatImage], of call: TerminalChatToolCall) -> [TerminalChatImage] {
        guard let path = call.filePath, TerminalChatToolSummary.isImagePath(path), let first = images.first else {
            return images
        }
        return [first.with(candidatePaths: [path] + first.candidatePaths)] + images.dropFirst()
    }
}

/// Zaman çizelgesinin artımlı kurucusu (karar 207). Transkript sırayla
/// işlenen bir kayıt dizisidir: yeni kayıtlar eklendikçe önceki kayıtlar
/// yeniden işlenmez — eskiden her eklenen satırda bütün sohbet baştan
/// kuruluyordu. `add` çağrılarının nasıl bölündüğü sonucu değiştirmez;
/// `TerminalChatTimeline.snapshot(from:)` aynı kurucunun tek seferlik hâlidir.
public struct TerminalChatTimelineBuilder: Sendable {
    private var builder = TerminalChatTimeline.Builder()
    /// İşlenen kayıt sayısı.
    public private(set) var recordCount = 0

    public init() {}

    public mutating func add(_ records: [TerminalTranscriptRecord]) {
        for record in records {
            switch record.role {
            case .assistant: builder.addAssistant(record)
            case .user: builder.addUser(record)
            case .system: builder.addSystem(record)
            }
        }
        recordCount += records.count
    }

    /// Konuşma bu satırdan öncesine geri sarıldı (karar 211). Claude Code bunu
    /// transkripte ancak bir sonraki mesajla yazar; chat o ana dek beklemez.
    public mutating func rewind(toEntryID id: String) {
        guard let index = builder.entries.firstIndex(where: { $0.entry.id == id }) else { return }
        builder.truncate(to: index)
    }

    /// O ana kadar eklenen kayıtların satırları. Kurucuyu değiştirmez:
    /// `liveSince` kuralı (bitişi bildirilmemiş eski görevler) kopyaya uygulanır.
    public func snapshot(liveSince: Date? = nil) -> TerminalChatSnapshot {
        var finished = builder
        finished.retireOrphans(liveSince: liveSince)
        return TerminalChatSnapshot(
            entries: finished.entries.map(\.entry),
            backgroundTasks: finished.backgroundTasks,
            modelName: finished.modelName,
            effort: finished.effort,
            skills: finished.skills,
            modelID: finished.modelID,
            contextTokens: finished.contextTokens,
            permissionMode: finished.permissionMode,
            queue: finished.queuedPrompts(liveSince: liveSince),
            popped: finished.popped
        )
    }
}
