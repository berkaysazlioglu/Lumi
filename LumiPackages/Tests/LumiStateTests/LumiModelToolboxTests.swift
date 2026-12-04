import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 182: model kaydı araçları Settings ▸ Agent ▸ Models'ın kurallarıyla
/// yazar (biçim + ad çakışması), anahtarı hiçbir yanıtta döndürmez.
@MainActor
final class LumiModelToolboxTests: XCTestCase {
    private var records: FakeCustomModelService!
    private var models: CustomModelStore!
    private var toolbox: LumiModelToolbox!

    override func setUp() async throws {
        records = FakeCustomModelService()
        models = CustomModelStore(service: records, ollama: FakeOllamaService(), toasts: ToastStore(autoDismissAfter: 60))
        toolbox = LumiModelToolbox(models: models)
    }

    private func run(_ tool: String, _ args: [String: Any] = [:]) async -> MCPToolResult {
        await toolbox.call(name: tool, arguments: try! JSONSerialization.data(withJSONObject: args))
    }

    private func rows(_ result: MCPToolResult) throws -> [[String: Any]] {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any], result.text)
        return try XCTUnwrap(object["models"] as? [[String: Any]])
    }

    func testDeepSeekKeyIsWrittenButNeverListed() async throws {
        let added = await run(LumiModelTools.addModel, ["preset": "deepseek", "api_key": "sk-secret"])
        XCTAssertFalse(added.isError, added.text)
        XCTAssertFalse(added.text.contains("sk-secret"))

        let listed = await run(LumiModelTools.listModels)
        XCTAssertFalse(listed.text.contains("sk-secret"), "anahtar tek yönlüdür")
        let row = try XCTUnwrap(rows(listed).first)
        XCTAssertEqual(row["name"] as? String, "DeepSeek")
        XCTAssertEqual(row["hasKey"] as? Bool, true)
        let stored = await records.models
        XCTAssertEqual(stored.first?.definition.apiKey, "sk-secret")
        XCTAssertEqual(stored.first?.definition.extraVariables, CustomModelPreset.deepSeek.definition.extraVariables,
                       "şablonun efor/compact değerleri taşınır")
    }

    func testDeepSeekPresetNeedsAKey() async {
        let result = await run(LumiModelTools.addModel, ["preset": "deepseek"])
        XCTAssertTrue(result.isError)
        XCTAssertTrue(models.models.isEmpty)
    }

    func testOllamaPresetIsNamedAfterTheCatalogAndPointsAtTheLocalServer() async throws {
        let result = await run(LumiModelTools.addModel, ["preset": "ollama", "model": "qwen3.6:35b"])
        XCTAssertFalse(result.isError, result.text)

        let record = try XCTUnwrap(models.model(named: "Qwen 3.6 35B"))
        XCTAssertEqual(record.definition.baseURL, "http://localhost:11434")
        XCTAssertTrue(record.definition.isLocalOllama)
        XCTAssertTrue(result.text.contains("ollama_start"), "yerel kayıtta sunucunun gerektiği söylenir")
    }

    func testInvalidOrClashingRecordsAreRefusedWithoutWriting() async {
        let missingServer = await run(LumiModelTools.addModel, ["name": "Mine", "model": "m"])
        XCTAssertTrue(missingServer.isError)
        XCTAssertTrue(missingServer.text.contains("Server URL"), missingServer.text)

        let first = await run(LumiModelTools.addModel, ["name": "Mine", "base_url": "https://example.com", "model": "m"])
        XCTAssertFalse(first.isError, first.text)
        let clash = await run(LumiModelTools.addModel, ["name": "mine", "base_url": "https://other.com", "model": "n"])
        XCTAssertTrue(clash.isError)
        XCTAssertTrue(clash.text.contains("already uses this name"), clash.text)

        let unknownPreset = await run(LumiModelTools.addModel, ["preset": "openai", "model": "x"])
        XCTAssertTrue(unknownPreset.isError)
        XCTAssertEqual(models.models.map(\.name), ["Mine"])
    }

    func testRemoveIsCaseInsensitiveAndNamesTheKnownRecordsOnAMiss() async {
        _ = await run(LumiModelTools.addModel, ["name": "Qwen Local", "base_url": "http://localhost:11434", "model": "qwen3.8:27b"])

        let miss = await run(LumiModelTools.removeModel, ["name": "nope"])
        XCTAssertTrue(miss.isError)
        XCTAssertTrue(miss.text.contains("Qwen Local"), miss.text)

        let removed = await run(LumiModelTools.removeModel, ["name": "qwen local"])
        XCTAssertFalse(removed.isError, removed.text)
        XCTAssertTrue(removed.text.contains("ollama_delete"), "Ollama modeli diskte kalır")
        XCTAssertTrue(models.models.isEmpty)
    }

    func testEmptyListOffersAWayToAdd() async {
        let result = await run(LumiModelTools.listModels)
        XCTAssertFalse(result.isError)
        XCTAssertTrue(result.text.contains("add_model"))
    }
}
