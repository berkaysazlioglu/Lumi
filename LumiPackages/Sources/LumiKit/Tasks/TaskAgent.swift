import Foundation

/// Task'i bir ajana verme (Tasks planı: "Task → ajan").
///
/// Task Lumi'de bir prompt gibidir: `Start` seçilen checkout'ta normal,
/// görünür bir ajan terminali açar. Ajan işi bitirip doğruladığında Lumi'nin
/// MCP aracı `submit_for_review`'u çağırır ve task kendiliğinden In Review'a
/// geçer. Done'a yalnız insan taşır.

/// Ajanın nerede çalışacağı.
public enum TaskCheckoutChoice: Sendable, Hashable {
    /// Projenin mevcut bir checkout'u (kök ya da workspace).
    case existing(path: String)
    /// Task'e özel yeni workspace (git worktree) — paralel task'ler birbirine
    /// dokunmaz.
    case newWorkspace(projectPath: String, branch: String)

    public var label: String {
        switch self {
        case .existing(let path): (path as NSString).lastPathComponent
        case .newWorkspace(_, let branch): branch
        }
    }
}

/// Hangi ajan ve model.
public struct TaskAgentChoice: Sendable, Hashable {
    /// `nil` = Claude'un varsayılan modeli (karar 121'in takma adları dışında).
    public var model: ClaudeModelAlias?

    public init(model: ClaudeModelAlias? = nil) {
        self.model = model
    }

    public var title: String {
        model.map { "Claude \($0.displayName)" } ?? "Claude"
    }
}

/// `Start` isteği.
public struct TaskAgentRequest: Sendable, Hashable {
    public let task: TaskKey
    public let taskTitle: String
    public let checkout: TaskCheckoutChoice
    public let agent: TaskAgentChoice
    public let prompt: String
    /// `get_task` aracının döndüreceği metin (başlık, durum, açıklama).
    public let details: String
    /// Task'in görsellerinin indirildiği klasör — claude'a `--add-dir` ile
    /// verilir ki dosyaları izin sormadan okuyabilsin.
    public let attachmentDirectory: String?
    /// Teslimin taşıyacağı durumun adı (kaynağın ilk `in_review` durumu); kaynakta
    /// yoksa nil — teslim durumu değiştirmez. Store `start`'ta doldurur.
    public var reviewStatus: String?

    public init(
        task: TaskKey, taskTitle: String, checkout: TaskCheckoutChoice, agent: TaskAgentChoice,
        prompt: String, details: String = "", attachmentDirectory: String? = nil,
        reviewStatus: String? = TaskStatusKind.inReview.title
    ) {
        self.task = task
        self.taskTitle = taskTitle
        self.checkout = checkout
        self.agent = agent
        self.prompt = prompt
        self.details = details
        self.attachmentDirectory = attachmentDirectory
        self.reviewStatus = reviewStatus
    }

    /// `submit_for_review`'un ajana cevabı.
    public var submitReply: String {
        guard let reviewStatus else {
            return "Done — your summary is shown to the user. The task source has no review status, so the task's status was not changed. You can stop here."
        }
        return "Done — the task is now \(reviewStatus) and your summary is shown to the user. You can stop here."
    }

    /// Görseller eklenmiş kopya: dosya listesi teslim talimatından önce girer.
    public func attaching(_ files: [URL], in directory: URL) -> TaskAgentRequest {
        guard !files.isEmpty else { return self }
        return TaskAgentRequest(
            task: task, taskTitle: taskTitle, checkout: checkout, agent: agent,
            prompt: TaskAgentPrompt.inserting(attachments: files, into: prompt),
            details: details, attachmentDirectory: directory.path, reviewStatus: reviewStatus
        )
    }
}

/// Bağlı ajanın durumu — kartta ve detayda gösterilir.
public enum TaskAgentState: Sendable, Hashable {
    case starting
    /// Ajan turn'ünde çalışıyor.
    case working
    /// Ajan durdu ve kullanıcıdan bir şey bekliyor (izin, soru).
    case needsInput
    /// Turn bitti ama ajan `submit_for_review` çağırmadı — kullanıcı karar verir.
    case idle
    /// Ajan işi teslim etti; task In Review'a taşındı.
    case submitted(summary: String)
    /// Terminal kapandı.
    case exited

    public var title: String {
        switch self {
        case .starting: "Starting"
        case .working: "Working"
        case .needsInput: "Needs input"
        case .idle: "Waiting"
        case .submitted: "Submitted for review"
        case .exited: "Exited"
        }
    }

    public var isActive: Bool {
        switch self {
        case .starting, .working, .needsInput, .idle: true
        case .submitted, .exited: false
        }
    }
}

/// Task ↔ ajan bağlantısı.
public struct TaskAgentLink: Sendable, Hashable {
    public let task: TaskKey
    public let agent: TaskAgentChoice
    public let checkout: TaskCheckoutChoice
    public var state: TaskAgentState
    public let startedAt: Date
    /// Gerçek terminal (Faz 3); önizleme koşucusunda nil.
    public var terminalID: TerminalID?
    /// Ajanın claude oturumu — Lumi yeniden açılınca resume edilen terminali
    /// bulmanın anahtarı (terminal kimliği her açılışta değişir).
    public var sessionID: String?
    /// Lumi yeniden açıldıktan sonra yeniden bağlanan ajan: MCP aracı artık
    /// yok, teslim elle (`Move to In Review`).
    public var isReattached: Bool

    public init(
        task: TaskKey,
        agent: TaskAgentChoice,
        checkout: TaskCheckoutChoice,
        state: TaskAgentState = .starting,
        startedAt: Date,
        terminalID: TerminalID? = nil,
        sessionID: String? = nil,
        isReattached: Bool = false
    ) {
        self.task = task
        self.agent = agent
        self.checkout = checkout
        self.state = state
        self.startedAt = startedAt
        self.terminalID = terminalID
        self.sessionID = sessionID
        self.isReattached = isReattached
    }
}

/// Koşucunun bildirdiği olaylar.
public enum TaskAgentEvent: Sendable, Hashable {
    /// Terminal açıldı (önizlemede nil) ve — biliniyorsa — claude oturumu.
    case started(TerminalID?, sessionID: String? = nil)
    /// Yeni workspace'in yolu (kartta "in …" etiketi).
    case checkout(String)
    case state(TaskAgentState)
    /// Başlatılamadı (workspace, MCP, terminal) — kullanıcıya gösterilir.
    case failed(String)
}

/// Ajanı başlatan dikiş. Faz 3'te gerçek terminal + MCP ile yazılır; o zamana
/// kadar önizleme koşucusu durumu taklit eder.
@MainActor
public protocol TaskAgentRunning: AnyObject {
    /// Gerçek terminal açıyor mu — önizleme koşucusu `false` döner, UI bunu
    /// "Preview" rozetiyle söyler.
    var isPreview: Bool { get }
    func start(_ request: TaskAgentRequest) -> AsyncStream<TaskAgentEvent>
    /// Lumi yeniden açıldıktan sonra resume edilmiş ajan terminalini yalnız
    /// izler (MCP aracı yok). Terminal bulunamazsa akış hemen biter.
    func reattach(sessionID: String, task: TaskKey) -> AsyncStream<TaskAgentEvent>
}

/// Ajana verilen prompt'un şablonu.
public enum TaskAgentPrompt {
    /// MCP aracının adı — prompt ve sunucu aynı kaynaktan okur.
    public static let submitTool = "submit_for_review"

    /// Ajan prompt'u: task + teslim talimatı, kaynağın şablonuyla sarılmış.
    /// Son ek teslim talimatından ÖNCE gelir — talimat her zaman son sözdür.
    /// - Parameter reviewStatus: kaynağın ilk `in_review` durumunun adı; kaynakta
    ///   yoksa nil (teslim durumu değiştirmez, yalnız özet gösterilir).
    public static func make(
        task: TaskItem,
        includeBody: Bool,
        template: TaskPromptTemplate = TaskPromptTemplate(),
        reviewStatus: String? = TaskStatusKind.inReview.title
    ) -> String {
        let effect = reviewStatus.map { "That moves the task to \($0)." } ?? "Lumi shows your summary to the user."
        let submit = "When the work is complete and verified (builds, tests), call the `\(submitTool)` tool from the lumi MCP server with a short summary of what you changed. \(effect) Never mark it done yourself."
        return [template.wrap(core(task: task, includeBody: includeBody)), submit].joined(separator: "\n\n")
    }

    /// `Copy as Prompt`: teslim talimatı yok (Lumi dışında yapıştırılır).
    public static func copyText(task: TaskItem, includeBody: Bool, template: TaskPromptTemplate = TaskPromptTemplate()) -> String {
        template.wrap(core(task: task, includeBody: includeBody))
    }

    private static func core(task: TaskItem, includeBody: Bool) -> String {
        var lines = ["Work on task \(task.id): \(task.title)"]
        if includeBody, let body = task.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            lines += ["", body]
        }
        return lines.joined(separator: "\n")
    }

    /// Görsel listesini prompt'a yerleştirir: teslim talimatı varsa ondan önce
    /// (talimat son söz kalsın), yoksa sona.
    public static func inserting(attachments files: [URL], into prompt: String) -> String {
        guard !files.isEmpty else { return prompt }
        let section = (["Images attached to this task — open them with the Read tool:"]
            + files.map { "- \($0.path)" }).joined(separator: "\n")
        guard let range = prompt.range(of: "When the work is complete and verified") else {
            return prompt + "\n\n" + section
        }
        let head = prompt[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return [head, section, String(prompt[range.lowerBound...])].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// `get_task`'in metni.
    /// - Parameter statusName: durumun kaynaktaki adı (katalog dışıysa ham değer).
    public static func details(for task: TaskItem, statusName: String, includeBody: Bool) -> String {
        var lines = ["\(task.id): \(task.title)", "Status: \(statusName)"]
        if let project = task.project { lines.append("Project: \(project.displayName)") }
        if includeBody, let body = task.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            lines += ["", body]
        }
        return lines.joined(separator: "\n")
    }

    /// Yeni workspace için dal adı önerisi: `task/<id>-<başlıktan slug>`.
    public static func branchName(for task: TaskItem) -> String {
        let slug = task.title.lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { result, character in
                if character == "-", result.last == "-" { return }
                result.append(character)
            }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let id = task.id.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let trimmedSlug = String(slug.prefix(32)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "task/" + String(id) + (trimmedSlug.isEmpty ? "" : "-" + trimmedSlug)
    }
}

/// Task'in projesini Lumi projesiyle eşleştirme (Faz 3'te git origin'i de
/// katılır). Şimdilik ad: proje anahtarı ya da adı, klasör adıyla büyük-küçük
/// harf duyarsız eşleşir; tek aday varsa.
public enum TaskProjectMatcher {
    /// Önce git remote (`project.repo` ↔ Lumi projesinin origin'i), sonra ad.
    public static func match(
        _ project: TaskProjectRef?, in projectPaths: [String], origins: [String: String] = [:]
    ) -> String? {
        guard let project else { return nil }
        if let repo = project.repo.flatMap(normalizedRemote) {
            let byOrigin = projectPaths.filter { origins[$0].flatMap(normalizedRemote) == repo }
            if byOrigin.count == 1 { return byOrigin[0] }
        }
        let wanted = Set([project.key, project.name].compactMap { $0?.lowercased() })
        let candidates = projectPaths.filter { wanted.contains(($0 as NSString).lastPathComponent.lowercased()) }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// `git@github.com:acme/api.git`, `https://github.com/acme/api`,
    /// `ssh://git@github.com/acme/api.git` → `github.com/acme/api`.
    public static func normalizedRemote(_ remote: String) -> String? {
        var text = remote.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        if let schemeRange = text.range(of: "://") { text = String(text[schemeRange.upperBound...]) }
        if let at = text.firstIndex(of: "@"), text[..<at].contains(where: { $0 == ":" || $0 == "/" }) == false {
            text = String(text[text.index(after: at)...])
        }
        // `host:owner/repo` (scp biçimi) → `host/owner/repo`; `host:2222/…` portu atılır.
        if let colon = text.firstIndex(of: ":"), text.firstIndex(of: "/").map({ colon < $0 }) ?? true {
            let host = text[..<colon]
            let rest = text[text.index(after: colon)...]
            let port = rest.prefix(while: \.isNumber)
            if !port.isEmpty, rest.dropFirst(port.count).first == "/" {
                text = String(host + rest.dropFirst(port.count))
            } else {
                text = String(host) + "/" + String(rest)
            }
        }
        if text.hasSuffix(".git") { text.removeLast(4) }
        while text.hasSuffix("/") { text.removeLast() }
        return text.isEmpty ? nil : text
    }
}

/// Görsel indirme/önbellek dikişi. Görünümler servisi görmez; store bunun
/// üstünden yerel dosya ister.
public protocol TaskImageLoading: Sendable {
    /// Görselin yerel kopyası — önbellekte varsa ağa çıkmaz. `authorization`
    /// yalnız kaynağın kendi sunucusundaki adreslere gönderilir (Faz 2).
    func localFile(for url: URL, authorization: String?) async throws -> URL
    /// Ajan için görselleri task'e özel klasöre okunur adlarla koyar (eskileri
    /// silinir) ve klasörü + dosyaları döner. İnemeyen görsel atlanır.
    func attachments(
        for task: TaskKey, images: [TaskImage], authorization: @escaping @Sendable (URL) -> String?
    ) async -> (directory: URL, files: [URL])
    /// Silinen/kaldırılan task'lerin ek klasörleri ve artık kimsenin
    /// kullanmadığı önbellek dosyaları.
    func removeAttachments(for tasks: [TaskKey]) async
    func removeAttachments(source: TaskSourceID) async
    func evict(_ urls: [URL]) async
}

/// Ajan bağlantısının `ui-state.json` kaydı (karar 137, additive `taskLinks`):
/// Lumi yeniden açılınca resume edilen terminal oturum kimliğiyle bulunur.
public struct TaskAgentLinkRecord: Sendable, Hashable {
    public let source: TaskSourceID
    public let taskID: String
    public let sessionID: String
    public let checkoutPath: String
    public let model: ClaudeModelAlias?
    public let startedAt: Date
    /// Teslim edildiyse ajanın özeti.
    public let summary: String?

    public init(
        source: TaskSourceID, taskID: String, sessionID: String, checkoutPath: String,
        model: ClaudeModelAlias?, startedAt: Date, summary: String?
    ) {
        self.source = source
        self.taskID = taskID
        self.sessionID = sessionID
        self.checkoutPath = checkoutPath
        self.model = model
        self.startedAt = startedAt
        self.summary = summary
    }

    public var key: TaskKey { TaskKey(source: source, id: taskID) }
}
