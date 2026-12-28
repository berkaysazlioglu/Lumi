import Foundation

/// Araç satırları, düşünceler, alt ajanlar ve arka plan görevleri.
extension TerminalChatTimelineBuilder {
    // MARK: - Dizinin üyeleri

    mutating func append(_ call: TerminalChatToolCall, record: TerminalTranscriptRecord) {
        commitLiveThought(at: record.timestamp)
        // Aynı kimlik yeniden geldi: canlı satır tamamlandı.
        if let location = calls[call.id] {
            replaceCall(at: location, with: call)
            return
        }
        // Soru kendi satırındadır: önceki dizi biter, sonraki yenisini açar.
        let isQuestion = TerminalChatToolSummary.isQuestion(call)
        if isQuestion { openRun = nil }
        let location = appendStep(.call(call), record: record)
        if isQuestion { openRun = nil }
        calls[call.id] = location
        noteProgress(of: call, at: location)
    }

    /// Biten düşünce diziye katılır; süren düşünce satır değildir (`liveReasoning`).
    mutating func append(_ thought: TerminalChatReasoning, record: TerminalTranscriptRecord) {
        guard !thought.text.isEmpty else { return }
        if thought.startedAt != nil, thought.endedAt == nil {
            if liveThought?.id != thought.id { commitLiveThought(at: record.timestamp) }
            _ = turnForWork(rowID: "thought:" + thought.id, at: record.timestamp)
            liveThought = thought
            return
        }
        if liveThought?.id == thought.id { liveThought = nil }
        commitLiveThought(at: record.timestamp)
        // Transkript yalnız bitişi yazar: düşünme önceki kayıtla başlamıştır.
        let start = thought.startedAt ?? (isTurnOpen || pendingTurn != nil ? lastRecordAt : nil)
        appendThought(TerminalChatReasoning(
            id: thought.id, text: thought.text, startedAt: thought.endedAt == nil ? nil : start, endedAt: thought.endedAt
        ), timestamp: record.timestamp)
    }

    /// Süren düşünce, ardından gelen ilk şeyle bitmiştir.
    mutating func commitLiveThought(at date: Date?) {
        guard let thought = liveThought else { return }
        liveThought = nil
        appendThought(TerminalChatReasoning(
            id: thought.id, text: thought.text, startedAt: thought.startedAt, endedAt: date
        ), timestamp: thought.startedAt)
    }

    private mutating func appendThought(_ thought: TerminalChatReasoning, timestamp: Date?) {
        let step = TerminalChatRunStep.thought(thought)
        if let run = openRun, rows[run].kind == .tools {
            rows[run].steps.append(step)
            touchTurn(ofRow: run)
            return
        }
        let id = uniqueID(step.id)
        let row = appendRow(TerminalChatEntry(
            id: id, author: .assistant, text: "", timestamp: timestamp, kind: .reasoning,
            steps: [step], turnID: turnForWork(rowID: id, at: timestamp)
        ))
        openRun = openRun ?? row
    }

    @discardableResult
    mutating func appendStep(_ step: TerminalChatRunStep, record: TerminalTranscriptRecord) -> CallLocation {
        guard let run = openRun else {
            let id = uniqueID("tools:" + record.id)
            let row = appendRow(TerminalChatEntry(
                id: id, author: .assistant, text: "", timestamp: record.timestamp, kind: .tools,
                steps: [step], turnID: turnForWork(rowID: id, at: record.timestamp)
            ))
            openRun = row
            return CallLocation(row: row, step: 0)
        }
        if rows[run].kind == .reasoning { foldThoughts(into: run) }
        rows[run].steps.append(step)
        touchTurn(ofRow: run)
        return CallLocation(row: run, step: rows[run].steps.count - 1)
    }

    /// Düşüncelerin ardından çağrı geldi: hepsi tek araç satırında toplanır.
    /// Düşünce satırları dizinin sonundadır, onlara bağlı kayıt yoktur.
    private mutating func foldThoughts(into run: Int) {
        rows[run].steps = rows[run...].flatMap(\.steps)
        rows[run].kind = .tools
        rows.removeSubrange((run + 1)...)
    }

    // MARK: - Çağrının değişmesi

    private mutating func replaceCall(at location: CallLocation, with call: TerminalChatToolCall) {
        let previous = rows[location.row].steps[location.step].call
        rows[location.row].steps[location.step] = .call(call)
        if previous?.images != call.images { refreshImages(ofRow: location.row) }
        noteProgress(of: call, at: location)
        touchTurn(ofRow: location.row)
    }

    private mutating func noteProgress(of call: TerminalChatToolCall, at location: CallLocation) {
        if call.isFinished || call.shell != nil {
            unfinished.remove(call.id)
        } else {
            unfinished.insert(call.id)
        }
        if !call.images.isEmpty { refreshImages(ofRow: location.row) }
        if let shell = call.shell {
            taskOwners[shell.taskID] = call.id
            noteActivity(row: location.row)
        }
    }

    private mutating func noteActivity(row: Int) {
        guard !activityRows.contains(row) else { return }
        activityRows.append(row)
        activityRows.sort()
    }

    private mutating func refreshImages(ofRow row: Int) {
        rows[row].images = rows[row].steps.flatMap { $0.call?.images ?? [] }
    }

    mutating func attach(_ result: TerminalChatToolResult, record: TerminalTranscriptRecord) {
        let startedAt = callStarts.removeValue(forKey: result.toolUseID)
        if let row = agents[result.toolUseID] {
            attach(result, toAgentAt: row)
            return
        }
        if finishPlan(result, record: record) { return }
        guard let location = calls[result.toolUseID],
              var call = rows[location.row].steps[location.step].call else { return }
        call.isFinished = true
        call.isError = result.isError
        call.isInterrupted = result.isInterrupted
        call.output = result.output
        call.exitCode = result.exitCode
        call.diff = result.diff
        call.changes = result.changes
        call.webHits = result.webHits
        call.images = TerminalChatTimeline.preferOriginalFile(result.images, of: call)
        call.durationMs = result.durationMs ?? Self.elapsedMs(from: startedAt, to: record.timestamp)
        if let taskID = result.backgroundTaskID {
            call.shell = TerminalChatShellRun(taskID: taskID)
            call.durationMs = nil
        }
        replaceCall(at: location, with: call)
    }

    private static func elapsedMs(from start: Date?, to end: Date?) -> Int? {
        guard let start, let end, end >= start else { return nil }
        return Int(end.timeIntervalSince(start) * 1_000)
    }

    /// Çağrı geri çekildi; boşalan satır kalkar.
    mutating func dropCall(_ id: String) {
        guard let location = calls.removeValue(forKey: id) else { return }
        unfinished.remove(id)
        let row = location.row
        rows[row].steps.remove(at: location.step)
        guard !rows[row].steps.isEmpty else {
            activityRows.removeAll { $0 == row }
            removeRow(at: row)
            return
        }
        for (step, member) in rows[row].steps.enumerated().dropFirst(location.step) {
            switch member {
            case .call(let call): calls[call.id]?.step = step
            case .plan(let update): planSteps[update.id]?.step = step
            case .thought: break
            }
        }
        refreshImages(ofRow: row)
        touchTurn(ofRow: row)
        unfoldThoughts(at: row)
    }

    /// Yalnız düşünce kaldıysa satır yeniden düşünce satırlarına ayrılır.
    private mutating func unfoldThoughts(at row: Int) {
        let steps = rows[row].steps
        guard steps.allSatisfy(\.isThought) else { return }
        rows[row].kind = .reasoning
        rows[row].steps = [steps[0]]
        for (offset, step) in steps.enumerated().dropFirst() {
            let index = row + offset
            shiftIndices(from: index, by: 1)
            rows.insert(TerminalChatEntry(
                id: uniqueID(step.id), author: .assistant, text: "", timestamp: rows[row].timestamp,
                kind: .reasoning, steps: [step], turnID: rows[row].turnID
            ), at: index)
        }
    }

    // MARK: - Alt ajan

    mutating func append(_ run: TerminalChatAgentRun, record: TerminalTranscriptRecord) {
        commitLiveThought(at: record.timestamp)
        if let row = agents[run.toolUseID], let previous = rows[row].agent {
            var run = run
            run.agentID = run.agentID ?? previous.agentID
            run.report = run.report ?? previous.report
            setAgent(run, atRow: row)
            return
        }
        openRun = nil
        let id = "agent:" + run.toolUseID
        let row = appendRow(TerminalChatEntry(
            id: id, author: .assistant, text: run.report ?? "", timestamp: record.timestamp,
            kind: .agent, agent: run, turnID: turnForWork(rowID: id, at: record.timestamp)
        ))
        agents[run.toolUseID] = row
        if let agentID = run.agentID { taskOwners[agentID] = run.toolUseID }
        noteActivity(row: row)
    }

    private mutating func setAgent(_ run: TerminalChatAgentRun, atRow row: Int) {
        rows[row].agent = run
        rows[row].text = run.report ?? ""
        rows[row].copyText = rows[row].text
        if let agentID = run.agentID { taskOwners[agentID] = run.toolUseID }
        touchTurn(ofRow: row)
    }

    private mutating func attach(_ result: TerminalChatToolResult, toAgentAt row: Int) {
        guard var run = rows[row].agent else { return }
        let outcome = result.agent
        run.agentID = outcome?.agentID ?? run.agentID
        if outcome?.isLaunch == true {
            run.status = .background
        } else if result.isInterrupted {
            run.status = .stopped
        } else {
            run.status = result.isError ? .failed : .completed
            run.report = outcome?.report ?? (result.isError ? result.output : run.report)
            run.toolUses = outcome?.toolUses ?? run.toolUses
            run.tokens = outcome?.tokens ?? run.tokens
            run.durationMs = outcome?.durationMs ?? run.durationMs
        }
        setAgent(run, atRow: row)
    }

    // MARK: - Arka plan görevleri

    mutating func apply(_ update: TerminalChatTaskUpdate) {
        guard let owner = update.toolUseID.flatMap({ known($0) }) ?? taskOwners[update.taskID] else { return }
        if let row = agents[owner], var run = rows[row].agent {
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
            setAgent(run, atRow: row)
            return
        }
        guard let outcome = update.outcome, let location = calls[owner],
              var call = rows[location.row].steps[location.step].call, var shell = call.shell else { return }
        switch outcome {
        case .completed: shell.status = .completed
        case .failed: shell.status = .failed
        case .stopped: shell.status = .stopped
        }
        shell.summary = update.summary ?? shell.summary
        call.shell = shell
        rows[location.row].steps[location.step] = .call(call)
        touchTurn(ofRow: location.row)
    }

    private func known(_ toolUseID: String) -> String? {
        agents[toolUseID] != nil || calls[toolUseID] != nil ? toolUseID : nil
    }

    var backgroundTasks: [TerminalChatBackgroundTask] {
        activityRows.flatMap { index -> [TerminalChatBackgroundTask] in
            let row = rows[index]
            if let run = row.agent {
                guard run.status == .background else { return [] }
                return [TerminalChatBackgroundTask(id: run.toolUseID, kind: .agent, title: run.description, entryID: row.id)]
            }
            return row.tools.filter { $0.shell?.status == .running }.map {
                TerminalChatBackgroundTask(id: $0.id, kind: .shell, title: $0.label, entryID: row.id)
            }
        }
    }
}

private extension TerminalChatRunStep {
    var isThought: Bool {
        if case .thought = self { return true }
        return false
    }
}
