import Foundation
import LumiWire

/// Claude'un kullanıcıdan beklediği karar (karar 211): bir aracın izni, plan
/// onayı ya da `AskUserQuestion` soruları. İçerik hook gövdesinden gelir;
/// izin ve plan kartının SEÇENEKLERİ ekrandaki menüden okunur
/// (`TerminalScreenMenu`).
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

        public init(toolName: String, detail: String, diff: TerminalChatDiff? = nil, plan: String? = nil) {
            self.toolName = toolName
            self.detail = detail
            self.diff = diff
            self.plan = plan
        }
    }

    public let id: String
    public let content: Content

    public init(id: String, content: Content) {
        self.id = id
        self.content = content
    }

    private static let planTool = "ExitPlanMode"

    /// Kart açan olaylar: soru aracının `PreToolUse`'u ve diğer araçların
    /// `PermissionRequest`'i (alt ajanınki de aynı TUI'de sorulur). Soru
    /// aracının `PermissionRequest`'i aynı soruyu yineler — aynı kimliği alır.
    public static func from(_ event: AgentHookEvent) -> TerminalChatDecision? {
        guard event.provider == .claude else { return nil }
        let input = event.toolInput.flatMap(object)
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
    /// biri durur; kart YALNIZ onu anlatmalıdır. Tek bekleyen varsa odur;
    /// birden çoksa ekranla en çok örtüşen (eşitlikte ilk istenen), hiçbiri
    /// örtüşmüyorsa `nil`.
    public static func shown(on lines: [String], among pending: [TerminalChatDecision]) -> TerminalChatDecision? {
        guard pending.count > 1 else { return pending.first }
        let screen = compact(lines.joined())
        var best: (decision: TerminalChatDecision, score: Int)?
        for decision in pending {
            let score = decision.probes.map { compact($0).prefix(probeLength) }
                .filter { !$0.isEmpty && screen.contains($0) }.count
            if score > (best?.score ?? 0) { best = (decision, score) }
        }
        return best?.decision
    }

    /// Bu karar daha eskisinin yerine geçer mi. Reddedilen plan ya da kapatılan
    /// soru için hook olayı gelmez; aynı anda yalnız biri sorulabildiğinden
    /// yenisi eskisini düşürür.
    public func supersedes(_ other: TerminalChatDecision) -> Bool {
        switch (content, other.content) {
        case (.questions, .questions): true
        case (.approval(let new), .approval(let old)): new == old || (new.plan != nil && old.plan != nil)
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
            return event.isUserQuestionTool
        case .approval(let approval):
            let input = event.toolInput.flatMap(Self.object) ?? [:]
            return Self.approval(tool: tool, input: input) == approval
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
        let filePath = (input["file_path"] ?? input["notebook_path"]) as? String
        return Approval(
            toolName: TerminalChatToolSummary.displayName(tool),
            detail: TerminalChatToolSummary.detail(fields: input, filePath: filePath),
            diff: TerminalChatDiff.proposed(toolName: tool, input: input)
        )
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
