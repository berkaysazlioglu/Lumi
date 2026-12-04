import Foundation
import LumiKit
@testable import LumiServices
import LumiTestSupport
import XCTest

/// Karar 178: Ollama HTTP servisi — durum, listeler, silme/boşaltma, başlatma.
/// Karar 184: durum bulunan kurulumu taşır, CLI kurulumu `ollama serve` ile açılır.
final class OllamaServiceTests: XCTestCase {
    private static let serveLog = "/tmp/lumi-tests/logs/ollama-serve.log"

    private func makeService(
        transport: FakeHTTPTransport,
        runner: FakeProcessRunner = FakeProcessRunner(),
        isInstalled: Bool = true,
        cliPath: String? = nil
    ) -> OllamaService {
        let locator = OllamaInstallationLocator(
            appPaths: ["/Applications/Ollama.app"],
            registeredApps: { [] },
            binaryLocator: FakeBinaryLocator(paths: cliPath.map { ["ollama": $0] } ?? [:]),
            fileExists: { _ in isInstalled },
            resolveSymlinks: { $0 }
        )
        return OllamaService(
            transport: transport,
            runner: runner,
            locator: locator,
            installer: OllamaAppInstaller(
                transport: transport, runner: runner,
                stagingRoot: URL(fileURLWithPath: "/tmp/lumi-tests/ollama-install")
            ),
            serveLogPath: Self.serveLog
        )
    }

    func testRunningStatusReadsVersion() async {
        let transport = FakeHTTPTransport()
        transport.respond("GET", "/api/version", status: 200, json: ["version": "0.40.0"])
        let status = await makeService(transport: transport).status()
        XCTAssertEqual(status, .running(version: "0.40.0"))
    }

    func testStoppedStatusCarriesTheInstallLumiFound() async {
        let transport = FakeHTTPTransport()
        transport.setNetworkError(URLError(.cannotConnectToHost))
        let app = await makeService(transport: transport).status()
        let cli = await makeService(transport: transport, isInstalled: false, cliPath: "/opt/homebrew/bin/ollama").status()
        let missing = await makeService(transport: transport, isInstalled: false).status()
        XCTAssertEqual(app, .stopped(installation: .app("/Applications/Ollama.app")))
        XCTAssertEqual(cli, .stopped(installation: .cli("/opt/homebrew/bin/ollama")))
        XCTAssertEqual(missing, .stopped(installation: nil))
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
        let (open, shell) = (await runner.invocationCount(executable: "/usr/bin/open"),
                             await runner.invocationCount(executable: "/bin/sh"))
        XCTAssertEqual(open + shell, 0)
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

    func testCLIOnlyInstallRunsServeInTheBackgroundAndWaits() async throws {
        let transport = FakeHTTPTransport()
        transport.respond("GET", "/api/version", status: 503)
        transport.respond("GET", "/api/version", status: 503)
        transport.respond("GET", "/api/version", status: 200, json: ["version": "0.40.0"])
        let runner = FakeProcessRunner()

        try await makeService(transport: transport, runner: runner, isInstalled: false, cliPath: "/opt/homebrew/bin/ollama").start()

        let calls = await runner.invocations
        let call = try XCTUnwrap(calls.first)
        XCTAssertEqual(call.executable, "/bin/sh")
        XCTAssertEqual(Array(call.arguments.dropFirst(2)), ["/opt/homebrew/bin/ollama", Self.serveLog],
                       "yollar betiğe argüman olarak geçer, metne gömülmez")
        XCTAssertTrue(call.arguments[1].contains(#"nohup "$0" serve"#), call.arguments[1])
        XCTAssertEqual(calls.count, 1)
    }
}
