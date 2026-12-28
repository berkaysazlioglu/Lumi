import Foundation

/// Claude transkript JSONL kaydını terminal chat kaydına çevirir (karar 192).
///
/// Telefonun `ClaudeTranscriptChatDecoder`'ından ayrıdır; ondan farkları:
/// görsel blokları (kullanıcı eki + araç sonucu) yerleriyle tutulur, araç
/// çağrısı kimliği ve dosya yolu korunur, araç sonucunun METNİ atılır ve
/// Claude'un çalışırken teslim ettiği kuyruk prompt'ları (`attachment` /
/// `queued_command`) kullanıcı mesajı sayılır. Karar 95'in harness filtresi
/// aynen uygulanır. Base64 asla okunmaz — yalnız yeri kaydedilir.
///
/// Karar 196: harness kayıtları da çözülür — slash komutu ve çıktısı, alt
/// ajan çağrısı / sonucu / teslim raporu, arka plan görev bildirimi,
/// sıkıştırma sınırı + özeti, skill listesi (`TerminalTranscriptHarnessDecoding`);
/// araç sonucunun metni kırpılarak taşınır.
///
/// Karar 214: düşünce (`ClaudeThinkingBlock`), tur sonu, kesme notu, API hatası
/// (`ClaudeFailureDecoding`), görev listesi (`ClaudeTaskTools`) ve sonucun
/// yapısal yanı (`ClaudeToolResultDecoding`) da çözülür.
public enum TerminalTranscriptRecordDecoder {
    /// Araç çıktısının chat'te tutulan en fazla uzunluğu.
    static let toolOutputLimit = 4_000
    private static let skillListingType = "skill_listing"
    private static let taskNotificationMode = "task-notification"

    /// Tur kullanıcı (ya da oturumun kapanması) yüzünden yarıda kaldı.
    private static let interruptionNotes = ["[request interrupted", "[this turn ended before it finished"]
    private static let queuedCommandType = "queued_command"
    private static let queuedPromptMode = "prompt"

    public static func decode(
        _ record: [String: Any],
        index: Int,
        line: TranscriptLineLocation,
        fallbackCwd: String,
        includesSidechain: Bool = false
    ) -> TerminalTranscriptRecord? {
        // Eski sürümlerin ana transkripte yazdığı alt ajan mesajları konuşma
        // değildir; alt ajanın kendi dosyasında ise her kayıt böyledir.
        guard includesSidechain || record["isSidechain"] as? Bool != true else { return nil }
        let id = (record["uuid"] as? String) ?? "idx-\(index)"
        let stamp = timestamp(record["timestamp"] as? String)
        // Alt ajanın teslim raporu `isMeta` bir user kaydıdır — filtreden önce.
        // Tur sürerken teslim edileni bir `attachment` taşır.
        let attachment = record["attachment"] as? [String: Any]
        if let handback = TerminalTranscriptHarnessDecoding.handback(record)
            ?? attachment.flatMap(TerminalTranscriptHarnessDecoding.handback) {
            return TerminalTranscriptRecord(id: id, role: .user, timestamp: stamp, parts: [.taskUpdate(handback)])
        }
        if let bookkeeping = bookkeepingPart(record) {
            return TerminalTranscriptRecord(id: id, role: .system, timestamp: stamp, parts: [bookkeeping])
        }
        guard record["isMeta"] as? Bool != true else {
            return TerminalTranscriptHarnessDecoding.commandReport(record).map {
                TerminalTranscriptRecord(id: id, role: .user, timestamp: stamp, parts: [.commandReport($0)])
            }
        }
        let context = Context(
            recordID: id,
            line: line,
            imageDirectory: ClaudePastedImages.directory(
                cwd: record["cwd"] as? String ?? fallbackCwd,
                sessionID: record["sessionId"] as? String ?? line.sessionID
            ),
            // Tur ortasında teslim edilen mesajda numaralar ekin içindedir.
            pasteNumbers: (record["imagePasteIds"] ?? attachment?["imagePasteIds"]) as? [Int] ?? []
        )
        let role: TerminalTranscriptRecord.Role
        let parts: [TerminalTranscriptRecord.Part]
        var model: String?
        var effort: ClaudeEffortLevel?
        var contextTokens: Int?
        var parentID: String?
        var isSteer = false
        switch record["type"] as? String {
        case "user":
            role = .user
            parts = userRecordParts(record, context: context)
            // Araç sonuçları ve kesme notu aynı kayıttan dallanabilir; yalnız mesajlar sayılır.
            if !parts.contains(where: { $0.isToolResult || $0.isTurnEvent }) { parentID = record["parentUuid"] as? String }
        case "assistant":
            role = .assistant
            let message = record["message"] as? [String: Any]
            model = message?["model"] as? String
            let text = plainText(message?["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if ClaudeFailureDecoding.isFailure(record) {
                parts = ClaudeFailureDecoding.parts(record, text: text, at: stamp)
            } else if ClaudeFailureDecoding.isSyntheticFiller(model: model, text: text) {
                parts = []
            } else {
                parts = assistantParts(message?["content"], recordID: id, endedAt: stamp)
            }
            effort = (record["effort"] as? String).flatMap(ClaudeEffortLevel.init(rawValue:))
            contextTokens = (message?["usage"] as? [String: Any]).flatMap(usedTokens)
        case "attachment":
            // `isMeta`: harness'in araya soktuğu tur — kullanıcı yazmadı.
            guard let attachment, attachment["isMeta"] as? Bool != true else { return nil }
            role = attachment["type"] as? String == skillListingType ? .system : .user
            parts = attachmentParts(attachment, context: context)
            isSteer = parts.contains(where: \.isPromptContent)
        case "system":
            switch record["subtype"] as? String {
            case "compact_boundary":
                role = .system
                parts = [.compaction(TerminalTranscriptHarnessDecoding.compaction(record))]
            case "local_command":
                // Karar 212: Claude Code yerel komutların çoğunu (`/context`,
                // `/rename`, `/usage`…) user kaydı yerine böyle yazar.
                guard let part = (record["content"] as? String)
                    .flatMap(TerminalTranscriptHarnessDecoding.part(forUserText:)) else { return nil }
                role = .user
                parts = [part]
                // Komut da geri sarılmış konuşmayı sürdürebilir; çıktısı
                // komutun kendisinden devam eder.
                if case .command = part { parentID = record["parentUuid"] as? String }
            case "turn_duration":
                role = .system
                parts = [.turn(.ended(outcome: .completed, durationMs: record["durationMs"] as? Int))]
            case "informational":
                guard let stopped = ClaudeFailureDecoding.safetyNoticeParts(record) else { return nil }
                role = .system
                parts = stopped
            default:
                return nil
            }
        default:
            return nil
        }
        guard !parts.isEmpty || contextTokens != nil else { return nil }
        return TerminalTranscriptRecord(
            id: id, role: role, timestamp: stamp, parts: parts, model: model, effort: effort,
            contextTokens: contextTokens, parentID: parentID, isSteer: isSteer
        )
    }

    /// Mesaj olmayan kayıtlar (karar 211): kuyruk işlemleri, izin modu ve
    /// aracın fiilen başladığı an.
    private static func bookkeepingPart(_ record: [String: Any]) -> TerminalTranscriptRecord.Part? {
        switch record["type"] as? String {
        case "permission-mode":
            return (record["permissionMode"] as? String).flatMap(ClaudePermissionMode.init(rawValue:)).map { .permissionMode($0) }
        case "call-started":
            return (record["toolUseId"] as? String).map { .toolStarted(id: $0) }
        case "queue-operation":
            // Kuyruk mesajı kullanıcı kaydındaki zarfla yazar; ekleme ve çıkarma
            // aynı metinle eşleşsin diye ikisi de zarfsız okunur.
            let content = HarnessInjectedTurn.unwrappingPastedContent(record["content"] as? String ?? "")
            switch record["operation"] as? String {
            case "enqueue": return .queue(.enqueue(content))
            case "dequeue": return .queue(.dequeue)
            case "remove": return .queue(.remove(content))
            case "popAll": return .queue(.pop(content))
            default: return nil
            }
        default:
            return nil
        }
    }

    private static let usageKeys = [
        "input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens",
    ]

    /// Son isteğin girdisi + cevabı = context'in dolu kısmı. Sentetik kayıtlar
    /// (hata mesajı) sıfır taşır ve sayılmaz.
    private static func usedTokens(_ usage: [String: Any]) -> Int? {
        let total = usageKeys.reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
        return total > 0 ? total : nil
    }

    private struct Context {
        let recordID: String
        let line: TranscriptLineLocation
        let imageDirectory: String
        let pasteNumbers: [Int]
        /// Kayıttaki TEK araç sonucunun yapısal hâli (`toolUseResult`).
        var structuredResult: [String: Any]?
    }

    private static func userRecordParts(_ record: [String: Any], context: Context) -> [TerminalTranscriptRecord.Part] {
        let content = (record["message"] as? [String: Any])?["content"]
        if record["isCompactSummary"] as? Bool == true {
            let summary = TerminalTranscriptHarnessDecoding.compactSummary(plainText(content))
            return summary.isEmpty ? [] : [.compactSummary(summary)]
        }
        // `/compact`'ın stdout'u özeti yineler; sınır satırı zaten onu taşır.
        guard record["repeatsCompactSummary"] as? Bool != true else { return [] }
        var context = context
        context.structuredResult = record["toolUseResult"] as? [String: Any]
        return userParts(content, basePath: [.key("message"), .key("content")], context: context)
    }

    private static func attachmentParts(_ attachment: [String: Any], context: Context) -> [TerminalTranscriptRecord.Part] {
        switch attachment["type"] as? String {
        case skillListingType:
            let skills = TerminalTranscriptHarnessDecoding.skills(attachment)
            return skills.isEmpty ? [] : [.skills(skills, isInitial: attachment["isInitial"] as? Bool ?? true)]
        case queuedCommandType:
            switch attachment["commandMode"] as? String ?? queuedPromptMode {
            case queuedPromptMode:
                return userParts(attachment["prompt"], basePath: [.key("attachment"), .key("prompt")], context: context)
            case taskNotificationMode:
                return TerminalTranscriptHarnessDecoding.taskNotification(
                    plainText(attachment["prompt"]), usage: attachment["usage"] as? [String: Any]
                ).map { [.taskUpdate($0)] } ?? []
            default:
                return []
            }
        default:
            return []
        }
    }

    private static func plainText(_ content: Any?) -> String {
        if let string = content as? String { return string }
        let blocks = content as? [[String: Any]] ?? []
        return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            .joined(separator: "\n")
    }

    // MARK: - Kullanıcı

    private static func userParts(
        _ content: Any?,
        basePath: [TranscriptJSONPathStep],
        context: Context
    ) -> [TerminalTranscriptRecord.Part] {
        if let string = content as? String {
            return textParts(string)
        }
        guard let blocks = content as? [[String: Any]] else { return [] }
        var texts: [String] = []
        var others: [TerminalTranscriptRecord.Part] = []
        var imageOrdinal = 0
        var context = context
        if blocks.filter({ $0["type"] as? String == "tool_result" }).count != 1 { context.structuredResult = nil }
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
                others.append(contentsOf: toolResult(block, path: path, context: context))
            default:
                continue
            }
        }
        // Karar 95: düz metin turu bütün olarak sınıflandırılır; araç sonucu ya da
        // görselle karışık turda her metin ayrı süzülür (kesme notu balon olmasın).
        guard others.isEmpty else {
            // Kesme notu sonuçtan sonra işlenir: önce çağrı cevabını alır, sonra tur kapanır.
            let parts = texts.flatMap(textParts)
            return parts.filter { !$0.isTurnEvent } + others + parts.filter(\.isTurnEvent)
        }
        return texts.isEmpty ? [] : textParts(texts.joined(separator: "\n"))
    }

    /// Kullanıcı metni: slash komutu / komut çıktısı / görev bildirimi kendi
    /// kısmına çevrilir; geri kalanı karar 95 filtresinden geçer.
    private static func textParts(_ raw: String) -> [TerminalTranscriptRecord.Part] {
        guard let text = trimmedText(raw) else { return [] }
        let head = text.prefix(64).lowercased()
        if interruptionNotes.contains(where: head.hasPrefix) {
            return [.turn(.ended(outcome: .interrupted, durationMs: nil))]
        }
        if let special = TerminalTranscriptHarnessDecoding.part(forUserText: text) { return [special] }
        // Yapıştırma zarfı sökülünce geriye yalnız boşluk kalabilir.
        return HarnessInjectedTurn.displayText(forUserText: text).flatMap(trimmedText).map { [.text($0)] } ?? []
    }

    /// Araç sonucu (+ `TaskStop` ise durdurulan görevin haberi).
    private static func toolResult(
        _ block: [String: Any],
        path: [TranscriptJSONPathStep],
        context: Context
    ) -> [TerminalTranscriptRecord.Part] {
        let inner = block["content"] as? [[String: Any]] ?? []
        let images = inner.enumerated().compactMap { offset, item -> TerminalChatImage? in
            guard item["type"] as? String == "image" else { return nil }
            return image(item, path: path + [.key("content"), .index(offset)], pasteNumber: nil, context: context)
        }
        let structured = context.structuredResult
        let isError = block["is_error"] as? Bool ?? false
        let raw = TerminalChatText.strippingANSI(plainText(block["content"]))
        let text = ClaudeToolResultDecoding.text(raw, isError: isError, structured: structured)
        let output = structured.flatMap(ClaudeToolResultDecoding.answers) ?? text.output
        let diff = structured.flatMap(TerminalChatDiff.result)
        let result = TerminalChatToolResult(
            toolUseID: block["tool_use_id"] as? String ?? "",
            isError: isError && !text.isInterrupted,
            images: images,
            output: TerminalChatText.clipped(output, limit: toolOutputLimit),
            backgroundTaskID: structured?["backgroundTaskId"] as? String,
            agent: structured.flatMap(TerminalTranscriptHarnessDecoding.agentOutcome),
            diff: diff,
            changes: structured.map { ClaudeToolResultDecoding.changes($0, diff: diff) } ?? [],
            webHits: structured.map(ClaudeToolResultDecoding.webHits) ?? [],
            isInterrupted: text.isInterrupted,
            exitCode: text.exitCode,
            durationMs: structured.flatMap(ClaudeToolResultDecoding.durationMs),
            createdTaskID: ClaudeTaskTools.createdTaskID(structured: structured, output: raw)
        )
        let stopped = structured.flatMap(TerminalTranscriptHarnessDecoding.stoppedTask)
        return [.toolResult(result)] + (stopped.map { [.taskUpdate($0)] } ?? [])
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

    // MARK: - Yardımcılar

    static func trimmedText(_ value: Any?) -> String? {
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

private extension TerminalTranscriptRecord.Part {
    var isToolResult: Bool {
        if case .toolResult = self { return true }
        return false
    }

    var isTurnEvent: Bool {
        if case .turn = self { return true }
        return false
    }

    /// Kullanıcının yazdığı mesajın parçası (bildirim ya da komut değil).
    var isPromptContent: Bool {
        switch self {
        case .text, .image: true
        default: false
        }
    }
}

private extension TranscriptJSONPathStep {
    var indexValue: Int? {
        if case .index(let value) = self { return value }
        return nil
    }
}
