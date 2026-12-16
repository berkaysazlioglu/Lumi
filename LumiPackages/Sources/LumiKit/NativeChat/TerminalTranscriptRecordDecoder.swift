import Foundation

/// Claude transkript JSONL kaydını terminal chat kaydına çevirir (karar 192).
///
/// Telefonun `ClaudeTranscriptChatDecoder`'ından ayrıdır; ondan farkları:
/// görsel blokları (kullanıcı eki + araç sonucu) yerleriyle tutulur, araç
/// çağrısı kimliği ve dosya yolu korunur, araç sonucunun METNİ atılır ve
/// Claude'un çalışırken teslim ettiği kuyruk prompt'ları (`attachment` /
/// `queued_command`) kullanıcı mesajı sayılır. Karar 95'in harness filtresi
/// aynen uygulanır. Base64 asla okunmaz — yalnız yeri kaydedilir.
public enum TerminalTranscriptRecordDecoder {
    private static let queuedCommandType = "queued_command"
    private static let queuedPromptMode = "prompt"

    public static func decode(
        _ record: [String: Any],
        index: Int,
        line: TranscriptLineLocation,
        fallbackCwd: String
    ) -> TerminalTranscriptRecord? {
        guard record["isMeta"] as? Bool != true else { return nil }
        let id = (record["uuid"] as? String) ?? "idx-\(index)"
        let context = Context(
            recordID: id,
            line: line,
            imageDirectory: ClaudePastedImages.directory(
                cwd: record["cwd"] as? String ?? fallbackCwd,
                sessionID: record["sessionId"] as? String ?? line.sessionID
            ),
            pasteNumbers: record["imagePasteIds"] as? [Int] ?? []
        )
        let role: TerminalTranscriptRecord.Role
        let parts: [TerminalTranscriptRecord.Part]
        switch record["type"] as? String {
        case "user":
            role = .user
            let content = (record["message"] as? [String: Any])?["content"]
            parts = userParts(content, basePath: [.key("message"), .key("content")], context: context)
        case "assistant":
            role = .assistant
            let content = (record["message"] as? [String: Any])?["content"]
            parts = assistantParts(content)
        case "attachment":
            guard let attachment = record["attachment"] as? [String: Any],
                  attachment["type"] as? String == queuedCommandType,
                  (attachment["commandMode"] as? String ?? queuedPromptMode) == queuedPromptMode
            else { return nil }
            role = .user
            parts = userParts(attachment["prompt"], basePath: [.key("attachment"), .key("prompt")], context: context)
        default:
            return nil
        }
        guard !parts.isEmpty else { return nil }
        return TerminalTranscriptRecord(
            id: id, role: role, timestamp: timestamp(record["timestamp"] as? String), parts: parts
        )
    }

    private struct Context {
        let recordID: String
        let line: TranscriptLineLocation
        let imageDirectory: String
        let pasteNumbers: [Int]
    }

    // MARK: - Kullanıcı

    private static func userParts(
        _ content: Any?,
        basePath: [TranscriptJSONPathStep],
        context: Context
    ) -> [TerminalTranscriptRecord.Part] {
        if let string = content as? String {
            return visibleText(string).map { [.text($0)] } ?? []
        }
        guard let blocks = content as? [[String: Any]] else { return [] }
        var texts: [String] = []
        var others: [TerminalTranscriptRecord.Part] = []
        var imageOrdinal = 0
        for (index, block) in blocks.enumerated() {
            let path = basePath + [.index(index)]
            switch block["type"] as? String {
            case "text":
                if let text = trimmedText(block["text"]) { texts.append(text) }
            case "image":
                let number = context.pasteNumbers.indices.contains(imageOrdinal) ? context.pasteNumbers[imageOrdinal] : nil
                imageOrdinal += 1
                others.append(.image(image(block, path: path, pasteNumber: number, context: context)))
            case "tool_result":
                others.append(toolResult(block, path: path, context: context))
            default:
                continue
            }
        }
        // Karar 95: düz metin turu bütün olarak sınıflandırılır; araç sonucu ya da
        // görselle karışık turda her metin ayrı süzülür (kesme notu balon olmasın).
        guard others.isEmpty else {
            return texts.compactMap { HarnessInjectedTurn.displayText(forUserText: $0) }.map { .text($0) } + others
        }
        guard !texts.isEmpty, let visible = visibleText(texts.joined(separator: "\n")) else { return [] }
        return [.text(visible)]
    }

    private static func visibleText(_ raw: String) -> String? {
        guard let text = trimmedText(raw) else { return nil }
        return HarnessInjectedTurn.displayText(forUserText: text)
    }

    private static func toolResult(
        _ block: [String: Any],
        path: [TranscriptJSONPathStep],
        context: Context
    ) -> TerminalTranscriptRecord.Part {
        let inner = block["content"] as? [[String: Any]] ?? []
        let images = inner.enumerated().compactMap { offset, item -> TerminalChatImage? in
            guard item["type"] as? String == "image" else { return nil }
            return image(item, path: path + [.key("content"), .index(offset)], pasteNumber: nil, context: context)
        }
        return .toolResult(
            toolUseID: block["tool_use_id"] as? String ?? "",
            isError: block["is_error"] as? Bool ?? false,
            images: images
        )
    }

    private static func image(
        _ block: [String: Any],
        path: [TranscriptJSONPathStep],
        pasteNumber: Int?,
        context: Context
    ) -> TerminalChatImage {
        let source = block["source"] as? [String: Any]
        return TerminalChatImage(
            id: context.recordID + "#" + path.compactMap(\.indexValue).map(String.init).joined(separator: "."),
            pasteNumber: pasteNumber,
            mediaType: source?["media_type"] as? String,
            candidatePaths: pasteNumber.map { ClaudePastedImages.candidatePaths(number: $0, in: context.imageDirectory) } ?? [],
            location: TranscriptImageLocation(line: context.line, path: path)
        )
    }

    // MARK: - Asistan

    private static func assistantParts(_ content: Any?) -> [TerminalTranscriptRecord.Part] {
        if let string = content as? String {
            return trimmedText(string).map { [.text($0)] } ?? []
        }
        guard let blocks = content as? [[String: Any]] else { return [] }
        return blocks.compactMap { block in
            switch block["type"] as? String {
            case "text":
                return trimmedText(block["text"]).map { .text($0) }
            case "tool_use":
                let name = block["name"] as? String ?? "tool"
                return .toolUse(TerminalChatToolSummary.call(id: block["id"] as? String ?? "", name: name, input: block["input"]))
            default:
                return nil   // thinking + tanınmayan → gösterilmez
            }
        }
    }

    // MARK: - Yardımcılar

    private static func trimmedText(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func timestamp(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let styles = [Date.ISO8601FormatStyle(includingFractionalSeconds: true), Date.ISO8601FormatStyle()]
        for style in styles {
            if let date = try? style.parse(raw) { return date }
        }
        return nil
    }
}

private extension TranscriptJSONPathStep {
    var indexValue: Int? {
        if case .index(let value) = self { return value }
        return nil
    }
}
