import Foundation

/// `item_completed` öğeleri → satırlar. Her öğe tek bir görünür şeydir;
/// tanınmayan tür sessizce geçilir.
extension CodexRolloutDecoder {
    static let commandName = "Bash"
    static let editName = "Edit"
    static let imageName = "Generate image"
    static let searchName = "WebSearch"
    private static let fetchName = "WebFetch"
    private static let readName = "Read"
    private static let webHitLimit = 5
    private static let promptLabelLimit = 80
    private static let shellSource = "user_shell"
    /// Araçların arasındaki söz; `final_answer` turun cevabıdır.
    private static let narrationPhase = "commentary"

    mutating func item(_ item: [String: Any], event: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        let type = item["type"] as? String
        // Eski biçimde öğelerin görünür karşılığı `event_msg` / `response_item`'dır.
        guard isPaginated != false || type == "Plan" else { return [] }
        switch type {
        case "UserMessage": return userMessage(item, line: line)
        case "AgentMessage":
            return assistantText(
                Self.text(of: item["content"]), isNarration: item["phase"] as? String == Self.narrationPhase, line: line
            )
        case "Plan": return assistantText(item["text"] as? String, line: line)
        case "ExitedReviewMode":
            return assistantText((item["review_output"] as? [String: Any]).flatMap(CodexMessageText.review), line: line)
        case "Reasoning": return reasoning(item, event: event, line: line)
        case "CommandExecution": return command(item, line: line)
        case "FileChange": return fileChange(item, line: line)
        case "McpToolCall": return mcpCall(item, line: line)
        case "DynamicToolCall": return dynamicCall(item, line: line)
        case "ImageView": return imageView(item, line: line)
        case "WebSearch": return webSearch(item, line: line)
        case "ImageGeneration": return imageGeneration(item, line: line)
        case "Extension":
            switch item["kind"] as? String {
            case "web.search": return webSearch(item, line: line)
            case "image_gen.generation": return imageGeneration(item, line: line)
            default: return []   // `clock.sleep`: tesisat
            }
        case "SubAgentActivity": return agentActivity(item, line: line)
        case "ContextCompaction": return compaction(line)
        default: return []
        }
    }

    // MARK: - Mesajlar

    private static let textTypes: Set<String> = ["text", "Text", "input_text", "output_text"]
    private static let imageTypes: Set<String> = ["local_image", "LocalImage", "image", "Image", "input_image"]

    static func text(of content: Any?) -> String? {
        let parts = (content as? [[String: Any]] ?? []).compactMap { part -> String? in
            guard textTypes.contains(part["type"] as? String ?? "") else { return nil }
            return part["text"] as? String
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    func assistantText(_ text: String?, isNarration: Bool = false, line: Line) -> [TerminalTranscriptRecord] {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return [] }
        return [line.record(.assistant, [isNarration ? .narration(text) : .text(text)])]
    }

    private mutating func userMessage(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        turnHasContent = true
        let content = item["content"] as? [[String: Any]] ?? []
        let texts = content.compactMap { part -> String? in
            guard Self.textTypes.contains(part["type"] as? String ?? ""), let text = part["text"] as? String else { return nil }
            return CodexMessageText.display(userText: text)
        }
        let raw = rawPrompt
        rawPrompt = nil
        let images = content.enumerated()
            .filter { Self.imageTypes.contains($0.element["type"] as? String ?? "") }
            .enumerated()
            .map { ordinal, part in
                userImage(part.element, ordinal: ordinal, contentIndex: part.offset, raw: raw, line: line)
            }
        let parts = texts.map { TerminalTranscriptRecord.Part.text($0) } + images.map { .image($0) }
        return parts.isEmpty ? [] : [line.record(.user, parts)]
    }

    private func userImage(
        _ part: [String: Any], ordinal: Int, contentIndex: Int, raw: TranscriptLineLocation?, line: Line
    ) -> TerminalChatImage {
        if let path = part["path"] as? String { return Self.pastedImage(path, ordinal: ordinal, raw: raw, line: line) }
        return TerminalChatImage(
            id: line.imageID(ordinal), pasteNumber: ordinal + 1,
            location: TranscriptImageLocation(line: line.location, path: [
                .key("payload"), .key("item"), .key("content"), .index(contentIndex),
            ])
        )
    }

    /// Codex eklere geliş sırasıyla `[Image #N]` der. Yapıştırma dosyası geçici
    /// dizindedir; silindiyse pikseller mesajın ham kopyasındaki data URL'dedir.
    static func pastedImage(
        _ path: String, ordinal: Int, raw: TranscriptLineLocation?, line: Line
    ) -> TerminalChatImage {
        TerminalChatImage(
            id: line.imageID(ordinal), pasteNumber: ordinal + 1, candidatePaths: [path],
            location: raw.map {
                TranscriptImageLocation(line: $0, path: [.key("payload"), .key("content"), .image(ordinal)])
            }
        )
    }

    private func reasoning(_ item: [String: Any], event: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        let summary = (item["summary_text"] as? [String] ?? []).filter { !$0.isEmpty }
        guard !summary.isEmpty else { return [] }
        return [line.record(.assistant, [.reasoning(TerminalChatReasoning(
            id: line.id, text: summary.joined(separator: "\n\n"),
            startedAt: Self.date(milliseconds: event["started_at_ms"]), endedAt: Self.date(milliseconds: event["completed_at_ms"])
        ))])]
    }

    // MARK: - Komutlar ve dosyalar

    private mutating func command(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        let script = CodexCommandSummary.script(item["command"] as? [String] ?? [])
        let output = CodexText.output(item["aggregated_output"] as? String)
        let isFailed = Self.isFailed(item)
        // Kullanıcının `!komut`u: ajanın aracı değil, kullanıcının satırı.
        if item["source"] as? String == Self.shellSource {
            turnHasContent = true
            let result = output.isEmpty ? [] : [TerminalTranscriptRecord.Part.commandOutput(text: output, isError: isFailed)]
            return [line.record(.user, [.shellCommand(script)] + result)]
        }
        let id = claimRow(itemID: Self.id(of: item, line: line)) { Self.matches($0, command: script) }
        let directory = (item["cwd"] as? String).flatMap(Self.path(fileURL:)) ?? cwd
        let target = CodexCommandSummary.target(
            script: script, parsed: item["parsed_cmd"] as? [[String: Any]] ?? [], cwd: directory
        )
        return [line.record(.assistant, [.toolUse(TerminalChatToolCall(
            id: id, name: Self.name(of: target.category),
            label: target.label, filePath: target.filePath,
            detail: CodexText.detail(script),
            isError: isFailed, output: item["status"] as? String == Self.declinedStatus ? "Declined" : output,
            category: target.category,
            isFinished: item["status"] as? String != "in_progress",
            exitCode: item["exit_code"] as? Int, durationMs: Self.milliseconds(item["duration"])
        ))])]
    }

    private static func name(of category: TerminalChatToolCategory) -> String {
        switch category {
        case .read: readName
        case .search: "Search"
        case .listFiles: "List"
        default: commandName
        }
    }

    private mutating func fileChange(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        let changes = CodexPatch.changes(item["changes"] as? [String: Any] ?? [:])
        let id = claimRow(itemID: Self.id(of: item, line: line)) { $0.tool == .patch }
        let isFailed = Self.isFailed(item)
        let output = CodexText.output(item[isFailed ? "stderr" : "stdout"] as? String)
        return [line.record(.assistant, [.toolUse(edit(id: id, changes: changes, isFailed: isFailed, output: output))])]
    }

    /// Uygulanmamış yama dosyaya dokunmadı: farkı gösterilmez.
    func edit(id: String, changes: [TerminalChatFileChange], isFailed: Bool, output: String?) -> TerminalChatToolCall {
        let single = changes.count == 1 ? changes[0] : nil
        let names = changes.map { ($0.path as NSString).lastPathComponent }
        return TerminalChatToolCall(
            id: id, name: Self.editName, label: names.count > 1 ? "\(names.count) files" : names.first ?? "",
            filePath: single?.path, detail: changes.map(\.path).joined(separator: "\n"),
            isError: isFailed, output: isFailed ? output : "", diff: isFailed ? nil : single?.diff,
            category: .fileChange, isFinished: true, changes: isFailed ? [] : changes
        )
    }

    private mutating func imageView(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        guard let path = item["path"] as? String else { return [] }
        turnHasContent = true
        return [line.record(.assistant, [.toolUse(TerminalChatToolCall(
            id: Self.id(of: item, line: line), name: Self.readName, label: (path as NSString).lastPathComponent,
            filePath: path, detail: path, images: [TerminalChatImage(id: line.imageID(0), candidatePaths: [path])],
            category: .read, isFinished: true
        ))])]
    }

    // MARK: - Entegrasyonlar

    private mutating func mcpCall(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        let server = item["server"] as? String ?? ""
        let tool = item["tool"] as? String ?? ""
        let failure = (item["error"] as? [String: Any])?["message"] as? String
        let result = item["result"] as? [String: Any]
        let id = claimRow(itemID: Self.id(of: item, line: line)) { $0.tool == .mcp(server: server, tool: tool) }
        var call = TerminalChatToolSummary.call(id: id, name: "mcp__\(server)__\(tool)", input: item["arguments"])
        if call.category == .other { call.category = .mcp }
        call.server = server.isEmpty ? nil : server
        call.isError = failure != nil || Self.isFailed(item) || result?["isError"] as? Bool == true
        call.output = CodexText.output(failure ?? Self.text(of: result?["content"]))
        call.durationMs = Self.milliseconds(item["duration"])
        call.isFinished = true
        return [line.record(.assistant, [.toolUse(call)])]
    }

    private mutating func dynamicCall(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        let id = claimRow(itemID: Self.id(of: item, line: line)) { _ in false }
        var call = TerminalChatToolSummary.call(id: id, name: item["tool"] as? String ?? "Tool", input: item["arguments"])
        call.server = item["namespace"] as? String
        call.isError = item["success"] as? Bool == false || Self.isFailed(item)
        call.output = CodexText.output(Self.text(of: item["content_items"]))
        call.isFinished = true
        return [line.record(.assistant, [.toolUse(call)])]
    }

    private mutating func webSearch(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        let action = item["action"] as? [String: Any] ?? [:]
        let url = action["url"] as? String
        let queries = action["queries"] as? [String] ?? []
        let query = queries.isEmpty ? item["query"] as? String ?? action["query"] as? String : queries.joined(separator: "\n")
        let hits = (item["results"] as? [[String: Any]] ?? []).compactMap { result -> TerminalChatWebHit? in
            guard let link = result["url"] as? String, link.hasPrefix("http") else { return nil }
            return TerminalChatWebHit(title: result["title"] as? String ?? link, url: link)
        }
        let id = claimRow(itemID: Self.id(of: item, line: line)) { $0.tool == .web }
        let detail = url ?? query ?? ""
        return [line.record(.assistant, [.toolUse(TerminalChatToolCall(
            id: id, name: url == nil ? Self.searchName : Self.fetchName,
            label: detail.replacingOccurrences(of: "\n", with: ", "), detail: detail,
            category: url == nil ? .webSearch : .webFetch, isFinished: true, webHits: Array(hits.prefix(Self.webHitLimit))
        ))])]
    }

    private mutating func imageGeneration(_ item: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        let id = claimRow(itemID: Self.id(of: item, line: line)) { $0.tool == .image }
        let prompt = (item["revisedPrompt"] ?? item["revised_prompt"]) as? String ?? ""
        let isFailed = Self.isFailed(item)
        let path = (item["savedPath"] ?? item["saved_path"]) as? String
        let image = TerminalChatImage(
            id: line.imageID(0), candidatePaths: path.map { [$0] } ?? [],
            location: TranscriptImageLocation(line: line.location, path: [.key("payload"), .key("item"), .key("result")])
        )
        let label = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return [line.record(.assistant, [.toolUse(TerminalChatToolCall(
            id: id, name: Self.imageName,
            label: label.count > Self.promptLabelLimit ? label.prefix(Self.promptLabelLimit) + "…" : label,
            detail: CodexText.detail(prompt), isError: isFailed,
            images: isFailed ? [] : [image], output: isFailed ? "Image generation failed" : "", isFinished: true
        ))])]
    }

    // MARK: - Alanlar

    static func id(of item: [String: Any], line: Line) -> String {
        item["id"] as? String ?? line.id
    }

    private static let declinedStatus = "declined"
    private static let failedStatuses: Set<String> = ["failed", declinedStatus]

    static func isFailed(_ item: [String: Any]) -> Bool {
        failedStatuses.contains(item["status"] as? String ?? "")
    }

    /// `{"secs":0,"nanos":51200000}`
    static func milliseconds(_ duration: Any?) -> Int? {
        guard let fields = duration as? [String: Any], let seconds = fields["secs"] as? Int else { return nil }
        return seconds * 1_000 + (fields["nanos"] as? Int ?? 0) / 1_000_000
    }

    /// `cwd` bir `file://` adresidir.
    static func path(fileURL raw: String) -> String? {
        raw.hasPrefix("file://") ? URL(string: raw)?.path : raw
    }
}
