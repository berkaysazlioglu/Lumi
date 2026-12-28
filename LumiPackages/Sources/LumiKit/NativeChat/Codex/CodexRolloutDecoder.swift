import Foundation

/// Codex rollout'unu (JSONL) terminal chat kayıtlarına çevirir (karar 214).
///
/// Görünen her şeyin tek kaynağı `event_msg/item_completed` öğeleridir; aynı
/// içeriğin `response_item` kopyaları (sarmalayıcı JavaScript, ham mesajlar,
/// base64'lü çıktılar) ayrıştırılmadan geçilir. Onlardan yalnız henüz bitmemiş
/// çağrının canlı satırı türetilir ve gerçek öğe gelince AYNI kimlikle yerine
/// geçer. Eski biçim (`history_mode` ≠ `paginated`) `+Legacy`'dedir.
///
/// Satırlar arası durum bu değerin kendisidir: kaynak onu dosyada kalınan
/// yerle birlikte saklar ve okuma oradan sürer (`CodexRolloutCursor`).
public struct CodexRolloutDecoder: Sendable, Equatable {
    /// Tek satırın kayıtlarına ortak alanlar.
    struct Line {
        let id: String
        let timestamp: Date?
        let location: TranscriptLineLocation
    }

    struct Agent: Sendable, Equatable {
        let threadID: String
        let model: String?
        var isRunning: Bool
    }

    /// Öğelerin göreli yolları için; başlıktaki `cwd` gelince değişir.
    var cwd: String
    var hasHeader = false
    var isPaginated: Bool?
    /// Alt ajanın dosyası üst sohbetin kopyasıyla başlayabilir; kendi geçmişi
    /// bu sıradan itibarendir.
    var firstOwnOrdinal: Int?
    var liveCalls: [CodexLiveCall] = []
    /// Bekleyen `wait` çağrısı → izlediği hücre.
    var waits: [String: String] = [:]
    /// Alt ajan yolu (`/root/shader`) → ajan.
    var agents: [String: Agent] = [:]
    /// Bu sürüm alt ajanın bittiğini ayrı bir öğeyle bildiriyor.
    var reportsAgentCompletion = false
    var contextTokens: Int?
    var previousContextTokens: Int?
    /// Son `token_count` sıkıştırmanınki (girdi harcamadı).
    var isContextFromCompaction = false
    var limits: [CodexRateWindow] = []
    /// Sıradaki kullanıcı mesajının ham kopyası — silinen yapıştırma
    /// dosyalarının pikselleri yalnız ondadır.
    var rawPrompt: TranscriptLineLocation?
    /// Turda mesaj ya da araç görüldü; görülmeden gelen sıkıştırma `/compact`tır.
    var turnHasContent = false
    var lastFailure: String?
    /// Gövdesi istenip de JSON olarak okunamayan satırlar. Çözücü saf kalır;
    /// okuyucu artışı görünce günlüğe yazar (satır sohbette sessizce eksilir).
    public private(set) var unreadableLines = 0

    public init(cwd: String) {
        self.cwd = cwd
    }

    // MARK: - Satır seçimi

    private static let bodyEvents: Set<String> = [
        "item_completed", "task_started", "turn_started", "task_complete", "turn_complete", "turn_aborted",
        "token_count", "thread_settings_applied", "thread_rolled_back", "error",
        "user_message", "agent_message", "context_compacted",
    ]
    private static let toolCalls: Set<String> = ["custom_tool_call", "function_call", "local_shell_call"]
    private static let toolOutputs: Set<String> = ["custom_tool_call_output", "function_call_output"]

    /// Satırın ne kadarının okunacağı; ağır satırlar yalnız başlarıyla geçer.
    public func interest(in head: CodexRolloutLineHead?) -> CodexRolloutInterest {
        // Tanınmayan düzen: tür ancak gövdeden okunur.
        guard let head else { return .body }
        switch (head.type, head.payloadType) {
        case ("session_meta", _), ("turn_context", _):
            return .body
        case ("retained_context", "verified_answer"):
            return .body
        case ("event_msg", let type?):
            return Self.bodyEvents.contains(type) ? .body : .skip
        case ("response_item", let type?):
            if Self.toolCalls.contains(type) || type == "agent_message" { return .body }
            if Self.toolOutputs.contains(type) { return isPaginated == false ? .body : .head }
            if type == "message" { return .head }
            return type == "reasoning" && isPaginated == false ? .body : .skip
        default:
            return .skip
        }
    }

    // MARK: - Çözüm

    public mutating func decode(_ line: CodexRolloutLine) -> [TerminalTranscriptRecord] {
        let head = CodexRolloutLineHead(line.head)
        guard let body = line.body else {
            if let head { return decodeHead(head, line: line) }
            return []
        }
        guard let record = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let type = record["type"] as? String else {
            unreadableLines += 1
            return []
        }
        let payload = record["payload"] as? [String: Any] ?? [:]
        let ordinal = record["ordinal"] as? Int
        if type == "session_meta" {
            readHeader(payload)
            return []
        }
        if isPaginated == nil { isPaginated = ordinal != nil }
        guard isOwn(ordinal) else { return [] }
        let context = Line(
            id: Self.recordID(ordinal: ordinal, index: line.index),
            timestamp: Self.date(record["timestamp"] as? String), location: line.location
        )
        switch type {
        case "turn_context": return settings(payload, effortKey: "effort", line: context)
        case "event_msg": return event(payload, line: context)
        case "response_item": return response(payload, line: context)
        case "retained_context": return answers(payload, line: context)
        default: return []
        }
    }

    /// Turu bekleten soruya (`request_user_input`) verilen cevap: Codex onu
    /// ayrı bir kayıt olarak yazar, kullanıcı mesajı öğesi yoktur.
    private mutating func answers(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        guard payload["type"] as? String == "verified_answer", let callID = payload["call_id"] as? String else { return [] }
        let replies = (payload["questions"] as? [[String: Any]] ?? []).compactMap(CodexMessageText.Answer.init)
        guard !replies.isEmpty else { return [] }
        return [line.record(.assistant, [answered(callID, replies: replies)])]
    }

    /// Gövdesi okunmayan satır: çıktı → canlı satırın sonu; ham kullanıcı
    /// mesajı → görsellerin yedeği.
    private mutating func decodeHead(_ head: CodexRolloutLineHead, line: CodexRolloutLine) -> [TerminalTranscriptRecord] {
        guard isOwn(head.ordinal), let type = head.payloadType else { return [] }
        if type == "message" {
            if head.value(for: "role") == "user" { rawPrompt = line.location }
            return []
        }
        guard let callID = head.value(for: "call_id") else { return [] }
        let context = Line(
            id: Self.recordID(ordinal: head.ordinal, index: line.index),
            timestamp: Self.date(head.timestamp), location: line.location
        )
        return finishCall(callID, head: head, line: context)
    }

    private func isOwn(_ ordinal: Int?) -> Bool {
        guard let firstOwnOrdinal, let ordinal else { return true }
        return ordinal >= firstOwnOrdinal
    }

    /// Dosyanın ilk başlığı geçerlidir: çatallanan alt ajanda ardından üst
    /// sohbetin başlığı da gelir.
    private mutating func readHeader(_ payload: [String: Any]) {
        guard !hasHeader else { return }
        hasHeader = true
        isPaginated = payload["history_mode"] as? String == "paginated"
        firstOwnOrdinal = payload["subagent_history_start_ordinal"] as? Int
        if let directory = payload["cwd"] as? String, !directory.isEmpty { cwd = directory }
    }

    private mutating func event(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        switch payload["type"] as? String {
        case "item_completed":
            guard let item = payload["item"] as? [String: Any] else { return [] }
            return self.item(item, event: payload, line: line)
        case "thread_settings_applied":
            let applied = payload["thread_settings"] as? [String: Any] ?? [:]
            return settings(applied, effortKey: "reasoning_effort", line: line)
        case "user_message", "agent_message", "context_compacted":
            return isPaginated == false ? legacyEvent(payload, line: line) : []
        default:
            return lifecycle(payload, line: line)
        }
    }

    private mutating func response(_ payload: [String: Any], line: Line) -> [TerminalTranscriptRecord] {
        guard let type = payload["type"] as? String else { return [] }
        if type == "agent_message" { return agentReport(payload, line: line) }
        if Self.toolCalls.contains(type), let plan = taskList(payload) {
            return [line.record(.assistant, [plan])]
        }
        if isPaginated == false { return legacyResponse(payload, line: line) }
        return Self.toolCalls.contains(type) ? startCall(payload, line: line) : []
    }

    // MARK: - Yardımcılar

    /// `ordinal` dosyada boşluksuzdur; eski biçimde satır sırası kullanılır.
    static func recordID(ordinal: Int?, index: Int) -> String {
        ordinal.map { "codex-\($0)" } ?? "codex-line-\(index)"
    }

    private static let fractionalStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plainStyle = Date.ISO8601FormatStyle()

    static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return (try? fractionalStyle.parse(raw)) ?? (try? plainStyle.parse(raw))
    }

    static func date(milliseconds: Any?) -> Date? {
        (milliseconds as? Double).map { Date(timeIntervalSince1970: $0 / 1_000) }
    }
}

extension CodexRolloutDecoder.Line {
    /// Önbellek dosyasının da adıdır: geri sarılan sohbette sıra numaraları
    /// yeniden kullanılır, satırın yeri ayırt eder.
    func imageID(_ ordinal: Int) -> String {
        "\(id)@\(location.offset)#\(ordinal)"
    }

    func record(
        _ role: TerminalTranscriptRecord.Role, _ parts: [TerminalTranscriptRecord.Part],
        model: String? = nil, effortID: String? = nil, contextTokens: Int? = nil,
        codexPermission: CodexPermissionMode? = nil, idSuffix: String = ""
    ) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(
            id: id + idSuffix, role: role, timestamp: timestamp, parts: parts,
            model: model, contextTokens: contextTokens, effortID: effortID, codexPermission: codexPermission
        )
    }
}

/// Rollout'ta kalınan yerin Codex'e özgü kısmı: hangi dosya ve çözücünün o
/// andaki durumu.
public struct CodexRolloutCursor: Sendable, Equatable {
    public let path: String
    /// Dosya aynı yola yeniden yazıldıysa değişir.
    public let fileNumber: UInt64
    public let decoder: CodexRolloutDecoder

    public init(path: String, fileNumber: UInt64, decoder: CodexRolloutDecoder) {
        self.path = path
        self.fileNumber = fileNumber
        self.decoder = decoder
    }
}
