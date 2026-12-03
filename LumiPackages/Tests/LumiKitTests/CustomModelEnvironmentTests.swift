import Foundation
@testable import LumiKit
import XCTest

/// Karar 177: model kaydının env dosyası — üretim/ayrıştırma gidiş-dönüşü,
/// karar 54 dosyasının okunması ve kabuk güvenliği.
final class CustomModelEnvironmentTests: XCTestCase {
    func testRoundTripKeepsEveryField() {
        let definition = CustomModelPreset.deepSeek.definition.with { $0.apiKey = "sk-1" }

        let parsed = CustomModelEnvironment.parse(CustomModelEnvironment.fileContents(definition), fallbackName: "x")

        XCTAssertEqual(parsed, definition)
    }

    func testKeylessModelWritesAPlaceholderTokenAndReadsBackEmpty() {
        let definition = CustomModelDefinition(name: "Qwen", baseURL: "http://localhost:11434", model: "qwen3.6:35b")

        let contents = CustomModelEnvironment.fileContents(definition)

        // Token boşsa Claude Code abonelik kimliğini özel sunucuya gönderirdi.
        XCTAssertTrue(contents.contains("export ANTHROPIC_AUTH_TOKEN=\"no-key\""))
        XCTAssertTrue(contents.contains("export ANTHROPIC_API_KEY=\"\""))
        XCTAssertTrue(contents.contains("export CLAUDE_CODE_SUBAGENT_MODEL=\"qwen3.6:35b\""))
        XCTAssertEqual(CustomModelEnvironment.parse(contents, fallbackName: "x"), definition)
    }

    /// Karar 54'ün elle de kurulabilen dosyası: ad yok, `export` olmayan satırlar var.
    func testParsesTheLegacyDeepSeekFile() throws {
        let legacy = """
        # Lumi tarafından yönetilir (Settings ▸ Agent ▸ DeepSeek).
        export ANTHROPIC_BASE_URL="https://api.deepseek.com/anthropic"
        ANTHROPIC_AUTH_TOKEN=sk-legacy
        export ANTHROPIC_MODEL="deepseek-flash[1m]"
        export ANTHROPIC_DEFAULT_HAIKU_MODEL="deepseek-flash"
        export CLAUDE_CODE_EFFORT_LEVEL="max"
        """

        let parsed = try XCTUnwrap(CustomModelEnvironment.parse(legacy, fallbackName: "DeepSeek"))

        XCTAssertEqual(parsed.name, "DeepSeek")
        XCTAssertEqual(parsed.apiKey, "sk-legacy")
        XCTAssertEqual(parsed.model, "deepseek-flash[1m]")
        XCTAssertEqual(parsed.fastModel, "deepseek-flash")
        XCTAssertEqual(parsed.extraVariables, [.init(name: "CLAUDE_CODE_EFFORT_LEVEL", value: "max")])
        XCTAssertTrue(parsed.isDeepSeek)
    }

    func testFileWithoutServerOrModelIsNotAModel() {
        XCTAssertNil(CustomModelEnvironment.parse("export ANTHROPIC_MODEL=\"m\"", fallbackName: "x"))
        XCTAssertNil(CustomModelEnvironment.parse("export ANTHROPIC_BASE_URL=\"http://h\"", fallbackName: "x"))
    }

    func testRejectsValuesThatWouldBreakTheShellFile() {
        let valid = CustomModelDefinition(name: "Qwen (local)", baseURL: "http://localhost:11434", model: "qwen3.6:35b")
        XCTAssertNil(CustomModelEnvironment.problem(with: valid))

        let broken: [CustomModelDefinition] = [
            valid.with { $0.name = "  " },
            valid.with { $0.name = "a\"b" },
            valid.with { $0.baseURL = "localhost:11434" },
            valid.with { $0.baseURL = "ftp://host" },
            valid.with { $0.baseURL = "http://h/$(rm)" },
            valid.with { $0.model = "" },
            valid.with { $0.model = "two words" },
            valid.with { $0.fastModel = "a`b`" },
            valid.with { $0.apiKey = "sk 1" },
            valid.with { $0.apiKey = "sk\\1" },
        ]
        for definition in broken {
            XCTAssertNotNil(CustomModelEnvironment.problem(with: definition), "\(definition)")
        }
    }

    func testSlugAndDeepSeekDetection() {
        XCTAssertEqual(CustomModelEnvironment.slug(for: "Qwen (local)"), "qwen-local")
        XCTAssertEqual(CustomModelEnvironment.slug(for: "Çay"), "ay")
        XCTAssertEqual(CustomModelEnvironment.slug(for: "!!"), "model")
        XCTAssertTrue(CustomModelPreset.deepSeek.definition.isDeepSeek)
        XCTAssertFalse(CustomModelPreset.ollama.definition.isDeepSeek)
        XCTAssertFalse(CustomModelDefinition(name: "x", baseURL: "https://notdeepseek.com", model: "m").isDeepSeek)
    }

    func testLaunchCommandSourcesTheFileThenStartsClaude() {
        let model = CustomModel(
            envFilePath: "/h/.claude/lumi-models/qwen.env",
            definition: CustomModelDefinition(name: "Qwen", baseURL: "http://localhost:11434", model: "q")
        )
        XCTAssertEqual(model.launchCommand, "source \"/h/.claude/lumi-models/qwen.env\" && claude")
        XCTAssertEqual(AgentProvider.detect(launchCommand: model.launchCommand), .claude)
        XCTAssertEqual(model.summary, "localhost:11434 · q")
    }
}

private extension CustomModelDefinition {
    func with(_ change: (inout CustomModelDefinition) -> Void) -> CustomModelDefinition {
        var copy = self
        change(&copy)
        return copy
    }
}
