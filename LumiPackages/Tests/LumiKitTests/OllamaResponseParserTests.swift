import Foundation
import LumiKit
import XCTest

/// Karar 178: Ollama yanıtlarının saf ayrıştırması ve pull ilerlemesi.
final class OllamaResponseParserTests: XCTestCase {
    func testReadsVersion() {
        XCTAssertEqual(OllamaResponseParser.version(Data(#"{"version":"0.40.0"}"#.utf8)), "0.40.0")
        XCTAssertNil(OllamaResponseParser.version(Data("nope".utf8)))
    }

    func testReadsInstalledModelsSortedByName() {
        let json = #"{"models":[{"name":"qwen3.8:27b","size":18000000000},{"name":"qwen3.6:35b","size":23000000000}]}"#
        let models = OllamaResponseParser.installedModels(Data(json.utf8))
        XCTAssertEqual(models?.map(\.name), ["qwen3.6:35b", "qwen3.8:27b"])
        XCTAssertEqual(models?.first?.sizeBytes, 23_000_000_000)
    }

    func testReadsLoadedModels() {
        let json = #"{"models":[{"name":"qwen3.6:35b","size":26000000000,"size_vram":26000000000}]}"#
        XCTAssertEqual(
            OllamaResponseParser.loadedModels(Data(json.utf8)),
            [OllamaLoadedModel(name: "qwen3.6:35b", sizeBytes: 26_000_000_000)]
        )
    }

    /// Katmanlar ayrı ayrı ilerler; toplam ilerleme hepsinin toplamıdır.
    func testPullProgressSumsLayers() {
        var accumulator = OllamaResponseParser.PullAccumulator()
        _ = accumulator.consume(#"{"status":"pulling manifest"}"#)
        XCTAssertNil(accumulator.progress.fraction, "manifest aşamasında toplam bilinmez")

        _ = accumulator.consume(#"{"status":"pulling a","digest":"a","total":100,"completed":50}"#)
        _ = accumulator.consume(#"{"status":"pulling b","digest":"b","total":100,"completed":0}"#)
        let result = accumulator.consume(#"{"status":"pulling a","digest":"a","total":100,"completed":100}"#)

        XCTAssertEqual(result, .progress(OllamaPullProgress(status: "pulling a", completedBytes: 100, totalBytes: 200)))
        XCTAssertEqual(accumulator.progress.fraction, 0.5)
        XCTAssertFalse(accumulator.isSuccess)

        _ = accumulator.consume(#"{"status":"success"}"#)
        XCTAssertTrue(accumulator.isSuccess)
    }

    func testPullErrorLineIsAFailure() {
        var accumulator = OllamaResponseParser.PullAccumulator()
        XCTAssertEqual(accumulator.consume(#"{"error":"pull model manifest: file does not exist"}"#),
                       .failure("pull model manifest: file does not exist"))
        XCTAssertEqual(accumulator.consume("garbage"), .ignored)
    }

    func testLocalOllamaRecordDetection() {
        XCTAssertTrue(CustomModelDefinition.ollama(name: "Q", model: "qwen3.6:35b").isLocalOllama)
        XCTAssertTrue(CustomModelDefinition(name: "Q", baseURL: "http://127.0.0.1:11434", model: "m").isLocalOllama)
        XCTAssertFalse(CustomModelDefinition(name: "Q", baseURL: "http://localhost:8080", model: "m").isLocalOllama)
        XCTAssertFalse(CustomModelPreset.deepSeek.definition.isLocalOllama)
    }

    func testCatalogIsQwenOnlyWithValidTags() {
        XCTAssertFalse(OllamaCatalogEntry.qwen.isEmpty)
        for entry in OllamaCatalogEntry.qwen {
            XCTAssertTrue(entry.tag.hasPrefix("qwen"), entry.tag)
            XCTAssertGreaterThan(entry.downloadBytes, 0)
            XCTAssertNil(CustomModelEnvironment.problem(with: .ollama(name: entry.title, model: entry.tag)))
        }
    }
}
