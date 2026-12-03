import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiAppCore

/// Karar 155: Lumi araç sunucusu açılışta kalkar, adresi + token'ı yalnız Claude
/// terminallerinin ortamına yazılır (`lumi` modunun `.mcp.json`'ı açar) ve
/// sunucunun listelediği her aracın bir yürütücüsü vardır.
@MainActor
final class LumiToolsFeatureAssemblyTests: XCTestCase {
    func testStartPublishesTheToolServerToClaudeTerminalsWithAHandlerForEveryTool() async throws {
        let registry = FakeServiceRegistry()
        defer { registry.removeTemporaryDirectories() }
        let shared = SharedStores.make(config: registry.config, terminal: registry.terminal, toastAutoDismissAfter: 60)
        let repo = RepoFeatureAssembly()
        let terminal = TerminalFeatureAssembly()
        let usage = UsageFeatureAssembly()
        let remote = RemoteFeatureAssembly(usage: usage)
        let customModels = CustomModelsAssembly()
        let tasks = TasksFeatureAssembly(repo: repo, remote: remote)
        let assembly = LumiToolsFeatureAssembly(repo: repo, terminal: terminal, remote: remote, customModels: customModels, usage: usage, tasks: tasks)
        for part in [repo, terminal, usage, remote, customModels, tasks, assembly] as [any FeatureAssembly] {
            part.build(services: registry, shared: shared)
        }
        await assembly.start()

        XCTAssertEqual(registry.fakeTerminal.launchEnvironments[.claude], FakeLumiToolsServer.endpoint.environment)
        XCTAssertNil(registry.fakeTerminal.launchEnvironments[.codex], "yalnız Claude terminalleri")
        let server = try XCTUnwrap(registry.lumiTools as? FakeLumiToolsServer)
        let router = try XCTUnwrap(server.handler as? LumiToolRouter)
        XCTAssertEqual(router.toolNames, Set(LumiTools.specs.map(\.name)))

        // Karar 179: uç dosyası yalnız kullanıcıya okunur, kapanışta silinir.
        let file = registry.paths.mcpEndpointFile
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(body["url"] as? String, FakeLumiToolsServer.endpoint.url)
        XCTAssertEqual(body["token"] as? String, FakeLumiToolsServer.endpoint.token)
        XCTAssertEqual(body["pid"] as? Int, Int(ProcessInfo.processInfo.processIdentifier))

        await assembly.shutdown()
        XCTAssertNil(server.handler)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
