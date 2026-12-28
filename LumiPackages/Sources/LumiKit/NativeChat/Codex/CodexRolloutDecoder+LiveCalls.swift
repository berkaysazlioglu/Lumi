import Foundation

/// Başladı, sonucu yazılmadı: betiğin (`exec`) ya da doğrudan çağrının canlı satırı.
struct CodexLiveCall: Sendable, Equatable {
    let callID: String
    let sketch: CodexScriptSketch
    /// Kod modu betiği; değilse doğrudan araç çağrısıdır.
    let isScript: Bool
    /// Betik `Script running with cell ID N` ile araya döndü.
    var cell: String?
    /// Betik bitti, başlattığı komut arka planda sürüyor.
    var isBackground = false

    /// Gerçek öğe satırın yerine bu kimlikle geçer.
    var rowID: String { "live:" + callID }

    /// Çıktısı beklenmiyor ama komut koşuyor; öğesi ancak bitince yazılır.
    var isDetached: Bool { cell != nil || isBackground }
}

extension CodexRolloutDecoder {
    /// Hiç kapanmayan çağrılar (kesilen turlar) sonsuza dek taşınmaz.
    private static let liveCallLimit = 32
    private static let runningMarker = "Script running with cell ID "
    private static let finishedMarkers = ["Script completed", "Script failed"]
    /// Komutun çıktısı süreç bitmeden döndü: öğesi süreç bitince yazılır.
    private static let sessionMarker = #"\"session_id\":"#
    private static let scriptTool = "exec"

    // MARK: - Başlangıç

    mutating func startCall(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        guard let callID = payload["call_id"] as? String, let name = payload["name"] as? String ?? Self.localShell(payload) else {
            return []
        }
        let sketch: CodexScriptSketch?
        if payload["type"] as? String == "custom_tool_call" {
            let input = payload["input"] as? String ?? ""
            sketch = name == Self.scriptTool
                ? CodexScriptSketch.sketch(script: input)
                : CodexScriptSketch.sketch(function: name, namespace: nil, arguments: ["input": input])
        } else {
            let arguments = Self.arguments(of: payload) ?? [:]
            if name == "wait" {
                waits[callID] = arguments["cell_id"] as? String
                return []
            }
            sketch = CodexScriptSketch.sketch(function: name, namespace: payload["namespace"] as? String, arguments: arguments)
        }
        guard let sketch else { return [] }
        let call = CodexLiveCall(callID: callID, sketch: sketch, isScript: name == Self.scriptTool)
        liveCalls.append(call)
        turnHasContent = true
        return [line.record(.assistant, [.toolUse(row(for: call))])]
    }

    private static func localShell(_ payload: [String: Any]) -> String? {
        payload["type"] as? String == "local_shell_call" ? "local_shell" : nil
    }

    /// Betikten ayrılmış komut arka plan görevidir (Codex TUI'nun
    /// "background terminal" satırı); öğesi gelince yerine o geçer.
    private func detachedRow(for call: CodexLiveCall, status: TerminalChatShellRun.Status) -> TerminalTranscriptRecord.Part {
        var row = row(for: call)
        row.shell = TerminalChatShellRun(taskID: call.rowID, status: status)
        return .toolUse(row)
    }

    /// Kesilen turda ayrılmış komutlar da durur.
    func stoppedRows() -> [TerminalTranscriptRecord.Part] {
        liveCalls.filter { $0.isDetached && $0.sketch.tool == .command }.map { detachedRow(for: $0, status: .stopped) }
    }

    private func row(for call: CodexLiveCall) -> TerminalChatToolCall {
        let literal = call.sketch.literal ?? ""
        switch call.sketch.tool {
        case .command:
            let title = CodexCommandSummary.title(literal)
            return TerminalChatToolCall(
                id: call.rowID, name: Self.commandName, label: call.sketch.isPartial ? title + "…" : title,
                detail: CodexText.detail(literal), category: .command
            )
        case .patch:
            return TerminalChatToolCall(
                id: call.rowID, name: Self.editName, label: (literal as NSString).lastPathComponent,
                filePath: literal.isEmpty ? nil : CodexCommandSummary.absolute(literal, cwd: cwd), category: .fileChange
            )
        case .image:
            return TerminalChatToolCall(id: call.rowID, name: Self.imageName, label: "")
        case .web:
            return TerminalChatToolCall(id: call.rowID, name: Self.searchName, label: literal, category: .webSearch)
        case let .mcp(server, tool):
            return TerminalChatToolCall(id: call.rowID, name: tool, label: "", category: .mcp, server: server)
        case .question:
            return Self.question(id: call.rowID, literal.components(separatedBy: "\n"))
        }
    }

    private static func question(id: String, _ questions: [String]) -> TerminalChatToolCall {
        TerminalChatToolSummary.call(
            id: id, name: CodexScriptSketch.questionTool, input: ["questions": questions.map { ["question": $0] }]
        )
    }

    /// Sorulan satır cevabıyla kapanır; betiğin içinden sorulanın canlı satırı yoktur.
    mutating func answered(_ callID: String, replies: [CodexMessageText.Answer]) -> TerminalTranscriptRecord.Part {
        let id = claimRow(itemID: callID) { _ in false }
        let questions = replies.compactMap(\.question)
        var call = Self.question(id: id, questions)
        // Tek sorunun cevabı yalındır; birden çoğunda hangi soru olduğu yazılır.
        call.output = replies.count == 1
            ? replies[0].text
            : replies.map { [$0.question, $0.text].compactMap(\.self).joined(separator: "\n") }.joined(separator: "\n\n")
        call.isFinished = true
        return .toolUse(call)
    }

    // MARK: - Öğe geldi

    /// Biten öğenin satır kimliği: bir canlı satıra aitse onunki. Codex öğeyi
    /// betiğine bağlamaz; eşleşme kimlikten, yoksa komutun metnindendir.
    mutating func claimRow(itemID: String, matching matches: (CodexScriptSketch) -> Bool) -> String {
        turnHasContent = true
        let index = liveCalls.firstIndex { $0.callID == itemID } ?? liveCalls.lastIndex { matches($0.sketch) }
        guard let index else { return itemID }
        return liveCalls.remove(at: index).rowID
    }

    static func matches(_ sketch: CodexScriptSketch, command: String) -> Bool {
        guard sketch.tool == .command else { return false }
        guard let literal = sketch.literal else { return true }
        return sketch.isPartial ? command.hasPrefix(literal) : command == literal
    }

    // MARK: - Çıktı geldi

    mutating func finishCall(_ callID: String, head: CodexRolloutLineHead, line: Line) -> [TerminalTranscriptRecord] {
        let cell = waits.removeValue(forKey: callID)
        guard let index = liveCalls.firstIndex(where: { call in
            cell.map { call.cell == $0 } ?? (call.callID == callID)
        }) else { return [] }
        let status = head.outputFirstLine ?? ""
        if status.hasPrefix(Self.runningMarker) {
            guard cell == nil else { return [] }
            liveCalls[index].cell = String(status.dropFirst(Self.runningMarker.count))
            return detached(at: index, line: line)
        }
        // Betik sürerken `notify` metinleri de aynı çağrının çıktısı olarak gelir.
        guard !liveCalls[index].isScript || Self.finishedMarkers.contains(where: status.hasPrefix) else { return [] }
        if head.contains(Self.sessionMarker), liveCalls[index].sketch.tool == .command {
            liveCalls[index].isBackground = true
            return detached(at: index, line: line)
        }
        let call = liveCalls.remove(at: index)
        // Cevapsız geçilen soru sorulmuş olarak kalır.
        if call.sketch.tool == .question {
            var row = row(for: call)
            row.isFinished = true
            row.output = "Not answered"
            return [line.record(.assistant, [.toolUse(row)])]
        }
        return [line.record(.assistant, [.toolDropped(id: call.rowID)])]
    }

    private func detached(at index: Int, line: Line) -> [TerminalTranscriptRecord] {
        let call = liveCalls[index]
        guard call.sketch.tool == .command else { return [] }
        return [line.record(.assistant, [detachedRow(for: call, status: .running)])]
    }

    /// Düşen satırların parçaları.
    mutating func dropLiveCalls(where shouldDrop: (CodexLiveCall) -> Bool) -> [TerminalTranscriptRecord.Part] {
        let dropped = liveCalls.filter(shouldDrop)
        liveCalls.removeAll(where: shouldDrop)
        return dropped.map { .toolDropped(id: $0.rowID) }
    }

    mutating func trimLiveCalls() {
        waits = [:]
        if liveCalls.count > Self.liveCallLimit { liveCalls.removeFirst(liveCalls.count - Self.liveCallLimit) }
    }
}
