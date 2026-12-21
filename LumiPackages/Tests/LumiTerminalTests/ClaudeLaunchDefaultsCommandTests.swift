import XCTest
import LumiKit
@testable import LumiTerminal

/// Karar 208: varsayılan model / effort yalnız YENİ oturum açan düz `claude`
/// komutuna eklenir; komutun kendi bayrağı kazanır.
final class ClaudeLaunchDefaultsCommandTests: XCTestCase {
    private let fixedID = "11111111-2222-3333-4444-555555555555"
    private let opusHigh = ClaudeLaunchDefaults(model: .opus, effort: .high)

    private func prepare(_ command: String?, _ defaults: ClaudeLaunchDefaults) -> (command: String?, sessionID: String?) {
        ClaudeSessionCommand.prepare(command: command, defaults: defaults, generateID: { self.fixedID })
    }

    // MARK: - Eklenen bayraklar

    func testPlainClaudeGetsModelAndEffortBeforeSessionID() {
        let result = prepare(AgentProvider.claude.launchCommand, opusHigh)

        XCTAssertEqual(result.command, "claude --model opus --effort high --session-id \(fixedID)")
        XCTAssertEqual(result.sessionID, fixedID)
    }

    /// New Claude ▸ Fable: kısayolun modeli kazanır, effort yine eklenir.
    func testModelShortcutKeepsItsModelButGetsDefaultEffort() {
        let result = prepare(ClaudeModelAlias.fable.launchCommand, opusHigh)

        XCTAssertEqual(result.command, "claude --model fable --effort high --session-id \(fixedID)")
    }

    func testOnlyTheChosenAxisIsAdded() {
        XCTAssertEqual(
            prepare("claude", ClaudeLaunchDefaults(model: .sonnet)).command,
            "claude --model sonnet --session-id \(fixedID)"
        )
        XCTAssertEqual(
            prepare("claude", ClaudeLaunchDefaults(effort: .max)).command,
            "claude --effort max --session-id \(fixedID)"
        )
    }

    /// Lumi araçlarının / telefonun ilk prompt'lu launch'ı da yeni oturumdur.
    func testCommandWithInitialPromptGetsDefaults() {
        let result = prepare("claude 'fix the build'", opusHigh)

        XCTAssertEqual(result.command, "claude 'fix the build' --model opus --effort high --session-id \(fixedID)")
    }

    func testEqualsFormOfAnExistingFlagIsRespected() {
        let result = prepare("claude --model=haiku --effort=low", opusHigh)

        XCTAssertEqual(result.command, "claude --model=haiku --effort=low --session-id \(fixedID)")
    }

    // MARK: - Dokunulmayan komutlar

    /// Seçim yoksa bugünkü davranış: yalnız oturum kimliği eklenir.
    func testNoDefaultsKeepsTodaysCommand() {
        XCTAssertEqual(prepare("claude", .none).command, "claude --session-id \(fixedID)")
    }

    /// Resume oturumun kendi bayraklarıyla açılır (karar 141) — varsayılan eklenmez.
    func testResumeAndContinueAreNotTouched() {
        let resume = ClaudeSessionCommand.resumeCommand(sessionID: fixedID)
        XCTAssertEqual(prepare(resume, opusHigh).command, resume)
        XCTAssertEqual(prepare("claude --resume \(fixedID)", opusHigh).command, "claude --resume \(fixedID)")
        XCTAssertEqual(prepare("claude -c", opusHigh).command, "claude -c")
        XCTAssertEqual(
            prepare("claude --session-id \(fixedID)", opusHigh).command,
            "claude --session-id \(fixedID)"
        )
    }

    /// Başka sunucuya giden model kaydı (DeepSeek, Ollama — karar 177) ve
    /// başka ajanlar etkilenmez.
    func testWrappedAndNonClaudeLaunchesAreNotTouched() {
        let wrapped = CustomModelEnvironment.launchCommand(envFilePath: "/Users/dev/.claude/deepseek.env")
        XCTAssertEqual(prepare(wrapped, opusHigh).command, wrapped)
        XCTAssertEqual(prepare("codex", opusHigh).command, "codex")
        XCTAssertNil(prepare(nil, opusHigh).command)
    }
}
