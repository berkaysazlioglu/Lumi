import Foundation
import LumiKit
@testable import LumiServices
import LumiTestSupport
import XCTest

/// Karar 178: Ollama HTTP servisi — durum, listeler, silme/boşaltma, başlatma.
final class OllamaServiceTests: XCTestCase {
    private func makeService(
        transport: FakeHTTPTransport,
        runner: FakeProcessRunner = FakeProcessRunner(),
        isInstalled: Bool = true
    ) -> OllamaService {
        OllamaService(
            transport: transport,
            runner: runner,
            appPaths: ["/Applications/Ollama.app"],
            fileExists: { _ in isInstalled }
        )
    }

    func testRunningStatusReadsVersion() async {
        let transport = FakeHTTPTransport()
        transport.respond("GET", "/api/version", status: 200, json: ["version": "0.40.0"])
        let status = await makeService(transport: transport).status()
        XCTAssertEqual(status, .running(version: "0.40.0"))
    }

    func testStoppedStatusTellsWhetherTheAppIsInstalled() async {
        let transport = FakeHTTPTransport()
        transport.setNetworkError(URLError(.cannotConnectToHost))
        let installed = await makeService(transport: transport).status()
        let missing = await makeService(transport: transport, isInstalled: false).status()
        XCTAssertEqual(installed, .stopped(isInstalled: true))
        XCTAssertEqual(missing, .stopped(isInstalled: false))
    }

    func testListsAreEmptyWhenTheServerIsDown() async {
        let transport = FakeHTTPTransport()
        transport.setNetworkError(URLError(.cannotConnectToHost))
        let service = makeService(transport: transport)
        let installed = await service.installedModels()
        let loaded = await service.loadedModels()
        XCTAssertTrue(installed.isEmpty)
        XCTAssertTrue(loaded.isEmpty)
    }

    func testUnloadSendsKeepAliveZero() async throws {
        let transport = FakeHTTPTransport()
        transport.respond("POST", "/api/generate", status: 200, json: ["done": true])
        try await makeService(transport: transport).unload("qwen3.6:35b")

        let body = try XCTUnwrap(transport.requests.last?.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "qwen3.6:35b")
        XCTAssertEqual(json["keep_alive"] as? Int, 0)
    }

    func testDeleteSurfacesTheServerError() async {
        let transport = FakeHTTPTransport()
        transport.respond("DELETE", "/api/delete", status: 404, json: ["error": "model not found"])
        do {
            try await makeService(transport: transport).delete("qwen3.6:35b")
            XCTFail("hata bekleniyordu")
        } catch {
            XCTAssertEqual(error as? LumiError, .ollamaFailed(operation: "remove qwen3.6:35b", detail: "model not found"))
        }
    }

    func testStartWithoutTheAppFailsWithoutRunningAnything() async {
        let transport = FakeHTTPTransport()
        transport.setNetworkError(URLError(.cannotConnectToHost))
        let runner = FakeProcessRunner()
        do {
            try await makeService(transport: transport, runner: runner, isInstalled: false).start()
            XCTFail("hata bekleniyordu")
        } catch {
            guard case .ollamaFailed = error as? LumiError else { return XCTFail("\(error)") }
        }
        let count = await runner.invocationCount(executable: "/usr/bin/open")
        XCTAssertEqual(count, 0)
    }

    func testStartOpensTheAppAndWaitsForTheServer() async throws {
        let transport = FakeHTTPTransport()
        transport.respond("GET", "/api/version", status: 503)
        transport.respond("GET", "/api/version", status: 503)
        transport.respond("GET", "/api/version", status: 200, json: ["version": "0.40.0"])
        let runner = FakeProcessRunner()

        try await makeService(transport: transport, runner: runner).start()

        let lines = await runner.commandLines
        XCTAssertEqual(lines, ["/usr/bin/open -a /Applications/Ollama.app"])
    }
}
