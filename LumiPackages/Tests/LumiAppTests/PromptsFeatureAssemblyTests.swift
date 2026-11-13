import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import LumiUI
import XCTest
@testable import LumiAppCore

/// Karar 152: prompt kütüphanesi assembly'si — hook yayınından yakalama, proje
/// kökleri ve kabuk kaydı.
@MainActor
final class PromptsFeatureAssemblyTests: XCTestCase {
    private var registry: FakeServiceRegistry!
    private var shared: SharedStores!
    private var assembly: PromptsFeatureAssembly!
    private var source: FakePromptSource!

    override func setUp() async throws {
        registry = FakeServiceRegistry()
        source = FakePromptSource()
        registry.promptSource = source
        shared = SharedStores.make(config: registry.config, terminal: registry.terminal, toastAutoDismissAfter: 60)
        assembly = PromptsFeatureAssembly()
    }

    override func tearDown() async throws {
        await assembly.shutdown()
        registry.removeTemporaryDirectories()
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    private func stopEvent(session: String) -> AgentHookEvent {
        AgentHookEvent(provider: .claude, terminalID: TerminalID(), kind: .stop, sessionID: session)
    }

    func testHookEventCapturesTheSessionWhenCaptureIsOn() async throws {
        registry.promptLibrary = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(
            settings: PromptLibrarySettings(captureEnabled: true)
        ))
        try await registry.config.updateConfig {
            $0.sidebarProjectPaths = ["/code/Lumi"]
            $0.workspaces = [
                ProjectWorkspace(projectPath: "/code/Lumi", path: "/ws/Lumi/review", name: "review", branch: "review", scm: .git),
            ]
        }
        source.stubSession("s1", [
            PromptRecord(id: "p1", text: "selam", date: Date(), cwd: "/code/Lumi", project: "Lumi", sessionID: "s1"),
        ])
        assembly.build(services: registry, shared: shared)
        await assembly.start()

        registry.fakeAgentHooks.emit(stopEvent(session: "s1"))

        let captured = await waitUntil { self.assembly.prompts?.records.map(\.id) == ["p1"] }
        XCTAssertTrue(captured, "hook olayı oturum taramasını tetiklemedi")
        XCTAssertEqual(source.lastRoots, [
            PromptProjectRoot(path: "/code/Lumi", name: "Lumi"),
            PromptProjectRoot(path: "/ws/Lumi/review", name: "Lumi"),
        ])
    }

    func testHookEventIsIgnoredWhileCaptureIsOff() async {
        assembly.build(services: registry, shared: shared)
        await assembly.start()

        registry.fakeAgentHooks.emit(stopEvent(session: "s1"))
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertTrue(source.scannedSessions.isEmpty)
    }

    /// Kabuk kaydı `build`'den bağımsızdır: route ve başlık öğesi.
    func testRegistersRouteAndToolbarItem() {
        let registries = ShellComposition.makeRegistries(contributors: [assembly])
        let route = TasksPanelSection.prompts.routeID

        XCTAssertEqual(registries.routes.resolve(route)?.id, route)
        XCTAssertNotNil(registries.toolbar.descriptor(for: ToolbarItemID("route.prompts")))
    }
}
