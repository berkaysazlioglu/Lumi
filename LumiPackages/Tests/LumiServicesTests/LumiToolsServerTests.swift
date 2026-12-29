import Foundation
import LumiKit
import XCTest

@testable import LumiServices

/// Claude terminallerinin Lumi araç sunucusu (karar 155): gerçek loopback dinleyici.
final class LumiToolsServerTests: XCTestCase {
    private struct EchoHandler: MCPToolHandling {
        func call(name: String, arguments: Data) async -> MCPToolResult {
            MCPToolResult(text: "called \(name)")
        }
    }

    private func post(_ endpoint: LumiToolsEndpoint, token: String, _ body: [String: Any]) async throws -> (Int, [String: Any]?) {
        var request = URLRequest(url: URL(string: endpoint.url)!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = data.isEmpty ? nil : try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, json)
    }

    func testListsEveryToolAndRoutesCallsOnlyWithTheToken() async throws {
        let server = LumiToolsServer()
        let endpoint = try await server.start(handler: EchoHandler())
        defer { Task { await server.stop() } }
        XCTAssertEqual(endpoint.environment[LumiToolsEndpoint.urlVariable], endpoint.url)

        let (status, list) = try await post(endpoint, token: endpoint.token, ["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        XCTAssertEqual(status, 200)
        let names = ((list?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        XCTAssertEqual(names, LumiTools.specs.map(\.name))
        XCTAssertEqual(Set(names ?? []).count, names?.count, "araç adları tekil")

        let (_, call) = try await post(endpoint, token: endpoint.token, [
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": ["name": RemoteMCPTools.listHubs, "arguments": [:] as [String: Any]],
        ])
        let content = ((call?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first
        XCTAssertEqual(content?["text"] as? String, "called \(RemoteMCPTools.listHubs)")

        let (forbidden, _) = try await post(endpoint, token: "forged", ["jsonrpc": "2.0", "id": 3, "method": "tools/list"])
        XCTAssertEqual(forbidden, 401)
        let again = try await server.start(handler: EchoHandler())
        XCTAssertEqual(again, endpoint, "idempotent")
    }

    func testEverySchemaIsValidJSON() throws {
        for spec in LumiTools.specs {
            XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(spec.inputSchema.utf8)), spec.name)
        }
    }

    /// Gömülü `lumi` modunun `.mcp.json`'ı Lumi'nin yazdığı değişkenleri açar.
    func testBundledModPointsAtTheInjectedEnvironment() throws {
        let mod = try XCTUnwrap(BundledClaudeMods.all.first { $0.id == LumiTools.serverName })
        let text = try XCTUnwrap(mod.files[".mcp.json"])
        let config = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let server = try XCTUnwrap((config["mcpServers"] as? [String: Any])?[LumiTools.serverName] as? [String: Any])
        XCTAssertTrue((server["url"] as? String)?.contains("${\(LumiToolsEndpoint.urlVariable):-") == true)
        let auth = (server["headers"] as? [String: String])?["Authorization"]
        XCTAssertTrue(auth?.contains("${\(LumiToolsEndpoint.tokenVariable):-") == true)
        XCTAssertNotNil(mod.files[".claude-plugin/plugin.json"])
        // Karar 221: istemci çağrıyı en uzun bekleyişten önce kesmemeli.
        let timeout = try XCTUnwrap(server["timeout"] as? Int)
        XCTAssertGreaterThan(timeout, RemoteMCPTools.maxWaitSeconds * 1_000)
    }
}
