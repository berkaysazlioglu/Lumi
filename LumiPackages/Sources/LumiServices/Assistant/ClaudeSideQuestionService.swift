import Foundation
import LumiKit

/// `/btw`'yi (karar 211) `claude -p --resume <oturum> --fork-session` ile
/// cevaplar: konuşmanın bir kopyası üzerinde tek soru sorulur, kopya diske
/// yazılmaz (`--no-session-persistence`), terminaldeki oturuma dokunulmaz —
/// Claude çalışırken de sorulabilir.
///
/// **Önbellek.** Uzun bir konuşmanın girdisi pahalıdır; soru ancak prompt
/// önbelleği tutarsa ucuzdur (ölçüm: 57 bin tokenin tamamı önbellekten
/// okunuyor). Bu yüzden istek oturumunkiyle aynı başlar: model ve effort
/// oturumunkidir, kullanıcı ayarları yüklüdür ve araçlar KAPATILMAZ —
/// `--tools ""` araç listesini değiştirdiği için aynı soruyu 311 bin tokenlik
/// önbelleksiz bir isteğe çeviriyordu. Araç kullanımını `PreToolUse` hook'u
/// reddeder: listeyi değiştirmez, hiçbir araç çalışmaz.
public actor ClaudeSideQuestionService: ClaudeSideQuestioning {
    public static let binaryName = "claude"
    public static let timeout: TimeInterval = 120
    /// Reddedilen bir araç denemesinden sonra cevap yazacak kadar.
    static let maxTurns = 3

    private let runner: any EnvironmentProcessRunning
    private let locator: any BinaryLocating
    private let baseEnvironment: @Sendable () -> [String: String]
    private var resolvedBinary: String??

    public init(
        runner: any EnvironmentProcessRunning = SystemProcessRunner(),
        locator: any BinaryLocating = SystemBinaryLocator(),
        baseEnvironment: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.runner = runner
        self.locator = locator
        self.baseEnvironment = baseEnvironment
    }

    public func ask(_ request: ClaudeSideQuestionRequest) async throws -> String {
        guard let binary = await binary() else { throw LumiError.cliNotFound(binary: Self.binaryName) }
        let output = await runner.run(
            binary,
            arguments: Self.arguments(for: request),
            currentDirectory: request.workingDirectory,
            standardInput: Data(Self.prompt(for: request).utf8),
            environment: ClaudeConfigDirectoryEnvironment.applying(
                request.configDirectory, to: AgentChildEnvironment.cleaned(baseEnvironment())
            ),
            timeout: Self.timeout
        )
        guard let output else { throw LumiError.sideQuestionFailed(detail: "Claude didn't answer in time") }
        let envelope = Self.envelope(output.stdout)
        guard let envelope, envelope["is_error"] as? Bool != true, output.exitCode == 0 else {
            throw LumiError.sideQuestionFailed(detail: Self.failure(envelope, output: output))
        }
        let answer = (envelope["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw LumiError.sideQuestionFailed(detail: "empty answer") }
        return answer
    }

    // MARK: - İstek

    static func arguments(for request: ClaudeSideQuestionRequest) -> [String] {
        var arguments = [
            "-p",
            "--resume", request.sessionID,
            "--fork-session",
            "--no-session-persistence",
            "--output-format", "json",
            "--max-turns", String(maxTurns),
            "--settings", toolBlockingSettings,
        ]
        if let modelID = request.modelID { arguments += ["--model", modelID] }
        if let effort = request.effort { arguments += ["--effort", effort.rawValue] }
        return arguments
    }

    static let toolBlockingSettings = #"""
    {"hooks":{"PreToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"echo 'Side questions cannot use tools. Answer from the conversation.' >&2; exit 2"}]}]}}
    """#

    static func prompt(for request: ClaudeSideQuestionRequest) -> String {
        var parts = ["""
        The user is asking a side question about this conversation. Answer it directly and briefly, using only \
        what is already in the conversation. You cannot use tools here. This exchange is not added to the \
        conversation, so don't start, continue or promise any work.
        """]
        if !request.previous.isEmpty {
            let thread = request.previous.map { "Question: \($0.question)\nYour answer: \($0.answer)" }.joined(separator: "\n\n")
            parts.append("Earlier side questions:\n\n" + thread)
        }
        parts.append("Side question: " + request.question)
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Cevap

    /// `{"type":"result","is_error":false,"result":"…"}`; ayrıntılı çıktı
    /// açıksa aynı nesne bir olay dizisinin sonundadır.
    static func envelope(_ stdout: String) -> [String: Any]? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(stdout.utf8)) else { return nil }
        if let envelope = object as? [String: Any] { return envelope }
        return (object as? [[String: Any]])?.last { $0["type"] as? String == "result" }
    }

    private static func failure(_ envelope: [String: Any]?, output: ProcessOutput) -> String {
        let candidates = [
            envelope?["result"] as? String, output.stderr, envelope?["subtype"] as? String,
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return candidates.first { !$0.isEmpty }.map { String($0.prefix(500)) } ?? "exit code \(output.exitCode)"
    }

    private func binary() async -> String? {
        if let resolvedBinary { return resolvedBinary }
        let located = await locator.locate(Self.binaryName)
        resolvedBinary = .some(located)
        return located
    }
}
