@testable import LumiAppCore
import LumiKit
@testable import LumiState
import LumiTestSupport
import XCTest

/// Karar 211: hook olayları terminal özelliğinin chat store'una akar.
@MainActor
final class TerminalChatHooksWiringTests: XCTestCase {
    /// Karar 214: chat açılınca terminalin çizimi durur, kapanınca döner; örtülü
    /// terminale istenen odak composer'a gider.
    func testChatCoversTheTerminalAndTakesItsKeyboard() throws {
        let registry = FakeServiceRegistry()
        let shared = SharedStores.make(
            config: registry.config, terminal: registry.terminal, viewProvider: registry.viewProvider, toastAutoDismissAfter: 60
        )
        let assembly = TerminalFeatureAssembly()
        assembly.build(services: registry, shared: shared)
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), provider: .codex)
        shared.terminals.apply(.spawned(meta))
        let provider = try XCTUnwrap(registry.viewProvider as? FakeTerminalViewProvider)

        assembly.terminalChat.toggle(meta.id)
        let requests = assembly.terminalChat.composer(for: meta.id).focusRequest
        provider.onCoveredFocusRequest?(meta.id)
        XCTAssertEqual(assembly.terminalChat.composer(for: meta.id).focusRequest, requests + 1)
        assembly.terminalChat.toggle(meta.id)

        XCTAssertEqual(provider.coveredCalls.map(\.isCovered), [true, false])
        XCTAssertTrue(provider.coveredCalls.allSatisfy { $0.id == meta.id })
    }

    func testHookEventsReachTheChatStore() async throws {
        let registry = FakeServiceRegistry()
        let shared = SharedStores.make(
            config: registry.config, terminal: registry.terminal, viewProvider: registry.viewProvider, toastAutoDismissAfter: 60
        )
        let assembly = TerminalFeatureAssembly()
        assembly.build(services: registry, shared: shared)
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid", provider: .claude
        )
        shared.terminals.apply(.spawned(meta))
        await assembly.start()

        let server = try XCTUnwrap(registry.agentHooks as? FakeAgentHookServer)
        server.emit(AgentHookEvent(provider: .claude, terminalID: meta.id, kind: .stop, permissionMode: .plan))
        for _ in 0..<100 where assembly.terminalChat.permissionMode(for: meta.id) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(assembly.terminalChat.permissionMode(for: meta.id), .plan)
        await assembly.shutdown()
    }
}
