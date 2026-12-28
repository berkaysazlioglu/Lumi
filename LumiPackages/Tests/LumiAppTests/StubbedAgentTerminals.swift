import AppKit
import LumiKit
import LumiTerminal

/// `ChatAgentStub` `bash -c` altında koşar ve Lumi onu ajan saymaz: gerçek yöneticiyi
/// sarar, listede sağlayıcıyı ve oturum kimliğini ekler. Geri kalan her şey gerçektir.
@MainActor
final class StubbedAgentTerminals: TerminalServicing {
    private let base: TerminalSessionManager
    private let provider: AgentProvider

    init(_ base: TerminalSessionManager, provider: AgentProvider) {
        self.base = base
        self.provider = provider
    }

    var terminals: [TerminalMeta] {
        base.terminals.map {
            var meta = $0
            meta.provider = provider
            if provider == .claude { meta.claudeSessionID = "sid" } else { meta.codexSessionID = "tid" }
            return meta
        }
    }

    func spawn(repoPath: String, task: String?, command: String?) throws -> TerminalMeta { try base.spawn(repoPath: repoPath, task: task, command: command) }
    func spawn(repoPath: String, task: String?, command: String?, environment: [String: String]) throws -> TerminalMeta { try base.spawn(repoPath: repoPath, task: task, command: command, environment: environment) }
    func write(id: TerminalID, text: String) throws { try base.write(id: id, text: text) }
    func kill(id: TerminalID) throws { try base.kill(id: id) }
    func processID(for id: TerminalID) -> Int32? { base.processID(for: id) }
    func isAgentInForeground(_ id: TerminalID, provider: AgentProvider) async -> Bool? { await base.isAgentInForeground(id, provider: provider) }
    func killAll() { base.killAll() }
    func resize(id: TerminalID, cols: Int, rows: Int) { base.resize(id: id, cols: cols, rows: rows) }
    func setFocused(_ id: TerminalID?) { base.setFocused(id) }
    func setWindowFocused(_ focused: Bool) { base.setWindowFocused(focused) }
    func setSurfaceState(_ state: TerminalSurfaceState, for id: TerminalID) { base.setSurfaceState(state, for: id) }
    func setSurfaceState(_ state: TerminalSurfaceState, in repoPath: String?) { base.setSurfaceState(state, in: repoPath) }
    func setAgentHookEndpoint(_ endpoint: AgentHookEndpoint?) { base.setAgentHookEndpoint(endpoint) }
    func setLaunchEnvironment(_ environment: [String: String], for provider: AgentProvider) { base.setLaunchEnvironment(environment, for: provider) }
    func setClaudePluginDirectories(_ paths: [String]) { base.setClaudePluginDirectories(paths) }
    func setClaudeConfigDirectory(_ path: String?) { base.setClaudeConfigDirectory(path) }
    func setClaudeLaunchDefaults(_ defaults: ClaudeLaunchDefaults) { base.setClaudeLaunchDefaults(defaults) }
    func restartClaude(id: TerminalID, claudeConfigDirectory: String?, continuesSession: Bool) async throws { try await base.restartClaude(id: id, claudeConfigDirectory: claudeConfigDirectory, continuesSession: continuesSession) }
    func applyAgentHookEvent(_ event: AgentHookEvent) { base.applyAgentHookEvent(event) }
    func events() -> AsyncStream<TerminalEvent> { base.events() }
    func subscribeOutput(_ id: TerminalID) -> AsyncStream<Data> { base.subscribeOutput(id) }
    func writeInput(_ data: Data, to id: TerminalID) { base.writeInput(data, to: id) }
    func serializeScrollback(_ id: TerminalID) -> (data: Data, cols: Int, rows: Int) { base.serializeScrollback(id) }
    func serializeScreenState(_ id: TerminalID) -> (data: Data, cols: Int, rows: Int) { base.serializeScreenState(id) }
    func subscribeScreenMirror(_ id: TerminalID) -> AsyncStream<TerminalMirrorEvent> { base.subscribeScreenMirror(id) }
    func setRemoteGrid(_ id: TerminalID, grid: TerminalGrid) { base.setRemoteGrid(id, grid: grid) }
    func clearRemoteGrid(_ id: TerminalID) { base.clearRemoteGrid(id) }
    func shutdown() { base.shutdown() }
    func applyFont(_ font: NSFont) { base.applyFont(font) }
    func applyCursor(shape: TerminalCursorShape, blink: Bool) { base.applyCursor(shape: shape, blink: blink) }
    func applyLinkActions(enabled: Bool) { base.applyLinkActions(enabled: enabled) }
    func applyScrollSpeed(_ speed: Double) { base.applyScrollSpeed(speed) }
}
