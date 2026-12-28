import Foundation
import LumiKit

/// Hub'daki terminaller, yerel terminal servisi yüzüyle (karar 215): chat store'u
/// ajanın hangi Mac'te koştuğunu bilmez. Yalnız chat'in kullandığı yarısı canlıdır;
/// yaşam döngüsü (açma, boyut, odak) hub'ın işidir ve Remote route'undan yönetilir.
@MainActor
final class RemoteHubTerminalService: TerminalSessionControlling {
    private let broadcaster = EventBroadcaster<TerminalEvent>()
    private let writeText: (TerminalID, String) throws -> Void
    private let queryForeground: (TerminalID, AgentProvider) async -> Bool?
    private let killTerminal: (TerminalID) -> Void
    var terminals: [TerminalMeta] = []

    init(
        write: @escaping (TerminalID, String) throws -> Void,
        isAgentInForeground: @escaping (TerminalID, AgentProvider) async -> Bool?,
        kill: @escaping (TerminalID) -> Void
    ) {
        writeText = write
        queryForeground = isAgentInForeground
        killTerminal = kill
    }

    func write(id: TerminalID, text: String) throws { try writeText(id, text) }
    func isAgentInForeground(_ id: TerminalID, provider: AgentProvider) async -> Bool? { await queryForeground(id, provider) }
    func kill(id: TerminalID) throws { killTerminal(id) }
    func events() -> AsyncStream<TerminalEvent> { broadcaster.stream() }

    func spawn(repoPath: String, task: String?, command: String?) throws -> TerminalMeta {
        throw RemoteControllerError.failed("unsupported")
    }
    func spawn(repoPath: String, task: String?, command: String?, environment: [String: String]) throws -> TerminalMeta {
        throw RemoteControllerError.failed("unsupported")
    }
    func restartClaude(id: TerminalID, claudeConfigDirectory: String?, continuesSession: Bool) async throws {
        throw RemoteControllerError.failed("unsupported")
    }
    func processID(for id: TerminalID) -> Int32? { nil }
    func killAll() {}
    func resize(id: TerminalID, cols: Int, rows: Int) {}
    func setFocused(_ id: TerminalID?) {}
    func setWindowFocused(_ focused: Bool) {}
    func setSurfaceState(_ state: TerminalSurfaceState, for id: TerminalID) {}
    func setSurfaceState(_ state: TerminalSurfaceState, in repoPath: String?) {}
    func setAgentHookEndpoint(_ endpoint: AgentHookEndpoint?) {}
    func setLaunchEnvironment(_ environment: [String: String], for provider: AgentProvider) {}
    func setClaudePluginDirectories(_ paths: [String]) {}
    func setClaudeConfigDirectory(_ path: String?) {}
    func setClaudeLaunchDefaults(_ defaults: ClaudeLaunchDefaults) {}
    func applyAgentHookEvent(_ event: AgentHookEvent) {}
    func subscribeOutput(_ id: TerminalID) -> AsyncStream<Data> { AsyncStream { $0.finish() } }
    func writeInput(_ data: Data, to id: TerminalID) {}
    func serializeScrollback(_ id: TerminalID) -> (data: Data, cols: Int, rows: Int) { (Data(), 0, 0) }
    func shutdown() {}
}
