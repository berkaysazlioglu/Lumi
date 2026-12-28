import Foundation
import LumiWire

/// Ajanın kullanıcıdan beklediği karar (karar 211, Codex: karar 214): bir
/// aracın izni, plan onayı ya da sorular. İçerik hook gövdesinden gelir; izin
/// ve plan kartının SEÇENEKLERİ ekrandaki menüden okunur (`TerminalScreenMenu`).
public struct TerminalChatDecision: Sendable, Equatable, Identifiable {
    public enum Content: Sendable, Equatable {
        case approval(Approval)
        case questions([ChatPromptQuestion])
    }

    public struct Approval: Sendable, Equatable {
        /// Gösterilen araç adı (MCP öneki kırpılmış).
        public let toolName: String
        /// Komut, yol ya da `anahtar: değer` satırları.
        public let detail: String
        public let diff: TerminalChatDiff?
        /// `ExitPlanMode`'un markdown planı.
        public let plan: String?
        /// Ajanın gerekçesi (Codex: `Create the marker file?`); yoksa boş.
        public let reason: String

        public init(toolName: String, detail: String, diff: TerminalChatDiff? = nil, plan: String? = nil, reason: String = "") {
            self.toolName = toolName
            self.detail = detail
            self.diff = diff
            self.plan = plan
            self.reason = reason
        }

        /// Gerekçe yalnız istekte vardır, aracın sonucunda gelmez.
        func isSameRequest(as other: Approval) -> Bool {
            toolName == other.toolName && detail == other.detail && diff == other.diff && plan == other.plan
        }
    }

    public let id: String
    public let content: Content
    /// `false`: ajan cevabı beklemeden çalışmayı sürdürüyor (Codex'in
    /// engellemeyen soruları); cevap düz mesaj olarak gider.
    public let isBlocking: Bool

    public init(id: String, content: Content, isBlocking: Bool = true) {
        self.id = id
        self.content = content
        self.isBlocking = isBlocking
    }

    private static let planTool = "ExitPlanMode"

    /// Kart açan olaylar: soru aracının `PreToolUse`'u ve diğer araçların
    /// `PermissionRequest`'i (alt ajanınki de aynı TUI'de sorulur). Soru
    /// aracının `PermissionRequest`'i aynı soruyu yineler — aynı kimliği alır.
    public static func from(_ event: AgentHookEvent) -> TerminalChatDecision? {
        let input = event.toolInput.flatMap(object)
        if event.provider == .codex, event.toolName == CodexHookFields.asyncQuestionTool {
            return asyncQuestions(event, input)
        }
        // Codex'in kendi gözden geçiricisi karar veriyorsa insan beklenmez.
        guard !event.isApprovalAutoReviewed else { return nil }
        if event.isUserQuestionTool {
            guard event.kind == .preToolUse || event.kind == .permissionRequest else { return nil }
            let questions = questions(input)
            guard !questions.isEmpty else { return nil }
            return TerminalChatDecision(id: "ask:" + questions.map(\.question).joined(separator: "|"), content: .questions(questions))
        }
        guard event.kind == .permissionRequest, let tool = event.toolName else { return nil }
        return TerminalChatDecision(
            id: "\(tool):\(event.receivedAt.timeIntervalSinceReferenceDate)",
            content: .approval(approval(tool: tool, input: input ?? [:]))
        )
    }

    // MARK: - Ekrandaki karar

    /// TUI'nin prompt'unda yarım metin varken soru ekranının uyarısı: tuşlar
    /// seçime değil prompt'a gider.
    private static let busyPromptHint = "Send or clear your message to answer"
    private static let probeLength = 40

    /// Paralel araç çağrılarında birden çok izin birden istenir ama ekranda
    /// biri durur; kart YALNIZ onu anlatmalıdır — yanlış istek gösterilirse
    /// kullanıcı görmediğini onaylar. Tek bekleyen varsa odur; birden çoksa
    /// ekranla en uzun örtüşen; hiçbiri örtüşmüyorsa ya da başka iki istek
    /// ayırt edilemiyorsa `nil` (kart ekrandaki metni gösterir).
    public static func shown(on lines: [String], among pending: [TerminalChatDecision]) -> TerminalChatDecision? {
        guard pending.count > 1 else { return pending.first }
        let screen = compact(lines.joined())
        let scored = pending.map { decision in
            (decision: decision, score: decision.probes.map { overlap(of: compact($0), with: screen) }.reduce(0, +))
        }
        guard let best = scored.map(\.score).max(), best > 0 else { return nil }
        let candidates = scored.filter { $0.score == best }.map(\.decision)
        return candidates.dropFirst().allSatisfy { $0.isSameRequest(as: candidates[0]) } ? candidates.first : nil
    }

    /// Metin ekranda tam duruyorsa uzunluğu, yalnız başı duruyorsa (kırpılmış)
    /// başınınki: uzun ortak dizinli iki yol böyle ayrılır.
    private static func overlap(of probe: String, with screen: String) -> Int {
        guard !probe.isEmpty else { return 0 }
        if screen.contains(probe) { return probe.count }
        return probe.count > probeLength && screen.contains(probe.prefix(probeLength)) ? probeLength : 0
    }

    private func isSameRequest(as other: TerminalChatDecision) -> Bool {
        guard case .approval(let approval) = content, case .approval(let second) = other.content else { return content == other.content }
        return approval.isSameRequest(as: second)
    }

    /// Bu karar daha eskisinin yerine geçer mi. Reddedilen plan ya da kapatılan
    /// soru için hook olayı gelmez; aynı anda yalnız biri sorulabildiğinden
    /// yenisi eskisini düşürür.
    public func supersedes(_ other: TerminalChatDecision) -> Bool {
        switch (content, other.content) {
        case (.questions, .questions): true
        case (.approval(let new), .approval(let old)): new.isSameRequest(as: old) || (new.plan != nil && old.plan != nil)
        default: false
        }
    }

    public static func isPromptBusy(on lines: [String]) -> Bool {
        lines.contains { $0.contains(busyPromptHint) }
    }

    /// Bu olay kararı kapatır mı: aynı araç aynı girdiyle koştu.
    public func isResolved(by event: AgentHookEvent) -> Bool {
        guard event.kind == .postToolUse || event.kind == .postToolUseFailure, let tool = event.toolName else { return false }
        switch content {
        case .questions:
            return isBlocking && event.isUserQuestionTool
        case .approval(let approval):
            let input = event.toolInput.flatMap(Self.object) ?? [:]
            return Self.approval(tool: tool, input: input).isSameRequest(as: approval)
        }
    }

    /// Ekranda aranacak metinler. Aynı dosyanın iki düzenlemesi ilk değişen
    /// satırlarıyla ayrılır.
    private var probes: [String] {
        switch content {
        case .questions(let questions):
            return [questions.first?.question ?? ""]
        case .approval(let approval):
            if approval.plan != nil { return ["Ready to code?"] }
            let line = approval.detail.split(whereSeparator: \.isNewline).first.map(String.init) ?? approval.toolName
            guard let diff = approval.diff else { return [line] }
            let changed = diff.hunks.flatMap(\.lines).filter { $0.kind != .context }.map(\.text)
            return [(line as NSString).lastPathComponent] + changed.prefix(2)
        }
    }

    /// Satır sarması boşlukları değiştirir: karşılaştırma boşluksuzdur.
    private static func compact(_ text: String) -> String {
        text.filter { !$0.isWhitespace }
    }

    private static func approval(tool: String, input: [String: Any]) -> Approval {
        if tool == planTool {
            return Approval(toolName: "Plan", detail: "", plan: input["plan"] as? String)
        }
        if tool == CodexPatchRequest.toolName, let patch = (input["command"] as? String).flatMap(CodexPatchRequest.parse) {
            return Approval(toolName: "Edit", detail: patch.paths.joined(separator: "\n"), diff: patch.diff)
        }
        let filePath = (input["file_path"] ?? input["notebook_path"]) as? String
        return Approval(
            toolName: TerminalChatToolSummary.displayName(tool),
            detail: TerminalChatToolSummary.detail(fields: input, filePath: filePath),
            diff: TerminalChatDiff.proposed(toolName: tool, input: input),
            // Codex gerekçeyi izin isteğine ekler; Claude'unki komutun açıklamasıdır.
            reason: input["sandbox_permissions"] == nil ? "" : input["description"] as? String ?? ""
        )
    }

    /// `{"questions":[{"title":"…","options":["Red","Blue"]}]}`; çağrı kabul
    /// edilince (`PostToolUse`) soru açılır.
    private static func asyncQuestions(_ event: AgentHookEvent, _ input: [String: Any]?) -> TerminalChatDecision? {
        guard event.kind == .postToolUse, event.isLead else { return nil }
        let questions = (input?["questions"] as? [[String: Any]] ?? []).enumerated().compactMap { index, raw in
            (raw["title"] as? String).map { title in
                ChatPromptQuestion(
                    id: "q-\(index)", question: title, header: nil, multiSelect: false, allowOther: true,
                    options: (raw["options"] as? [String] ?? []).enumerated().map { ChatPromptOption(id: "opt-\($0)", label: $1, description: nil) }
                )
            }
        }
        guard !questions.isEmpty else { return nil }
        return TerminalChatDecision(id: "async:" + (event.toolUseID ?? questions[0].question), content: .questions(questions), isBlocking: false)
    }

    /// Claude'un soru ekranı her soruda serbest cevap satırı sunar.
    private static func questions(_ input: [String: Any]?) -> [ChatPromptQuestion] {
        (input?["questions"] as? [[String: Any]] ?? []).enumerated().compactMap { index, raw in
            guard let question = raw["question"] as? String else { return nil }
            let options = (raw["options"] as? [[String: Any]] ?? []).enumerated().compactMap { offset, option in
                (option["label"] as? String).map {
                    ChatPromptOption(id: "opt-\(offset)", label: $0, description: option["description"] as? String)
                }
            }
            return ChatPromptQuestion(
                id: "q-\(index)", question: question, header: raw["header"] as? String,
                multiSelect: raw["multiSelect"] as? Bool ?? false, allowOther: true, options: options
            )
        }
    }

    private static func object(_ json: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
    }
}
