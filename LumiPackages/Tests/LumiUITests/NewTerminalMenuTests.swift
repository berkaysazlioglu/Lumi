import Foundation
import LumiKit
import LumiTestSupport
@testable import LumiUI
import XCTest

/// Karar 54 / 177: split-button dropdown'u aktif olmayan ajanları + model
/// kayıtlarını + Bash'i + "Add Model…"u taşır; aktif sağlayıcı ana butonda
/// olduğu için listede yer almaz.
@MainActor
final class NewTerminalMenuTests: XCTestCase {
    private let repoPath = "/tmp/repo"

    private let modelLabels = ["New Claude Fable", "New Claude Opus", "New Claude Sonnet", "New Claude Haiku"]

    func testListsTheOtherProviderThenBashThenAddModel() async {
        let fixture = await ShellContextFixture.make()

        let labels = NewTerminalMenu.items(shell: fixture.context, scope: .repo(repoPath)).map(\.label)

        XCTAssertEqual(labels, ["New Codex", "New Bash", "Add Model…"])
    }

    /// Karar 177: her model kaydı ajanlardan sonra kendi satırıdır.
    func testModelRecordsAreListedAfterTheProviders() async {
        let fixture = await ShellContextFixture.make()
        await addModel(fixture, name: "Qwen (local)")
        await addModel(fixture, preset: .deepSeek, name: "DeepSeek")

        let labels = NewTerminalMenu.items(shell: fixture.context, scope: .repo(repoPath)).map(\.label)

        XCTAssertEqual(labels, ["New Codex", "New DeepSeek", "New Qwen (local)", "New Bash", "Add Model…"])
    }

    /// Karar 121: model kısayolları ayrı bölümdür (ayırıcıdan sonra çizilir).
    func testModelShortcutsAreASeparateSection() async {
        let fixture = await ShellContextFixture.make()

        let labels = NewTerminalMenu.modelItems(shell: fixture.context, scope: .repo(repoPath)).map(\.label)

        XCTAssertEqual(labels, modelLabels)
    }

    func testActiveProviderIsExcluded() async {
        let fixture = await ShellContextFixture.make()
        fixture.context.settings.setProvider(.codex)

        let labels = NewTerminalMenu.items(shell: fixture.context, scope: .repo(repoPath)).map(\.label)

        XCTAssertEqual(labels, ["New Claude", "New Bash", "Add Model…"])
    }

    /// Karar 121: ayar kapalıyken model kısayolları listelenmez.
    func testModelShortcutsAreHiddenWhenDisabled() async {
        let fixture = await ShellContextFixture.make()
        fixture.context.settings.setClaudeModelShortcutsEnabled(false)

        XCTAssertTrue(NewTerminalMenu.modelItems(shell: fixture.context, scope: .repo(repoPath)).isEmpty)
    }

    func testModelItemSpawnsClaudeWithTheAlias() async {
        let fixture = await ShellContextFixture.make()

        let item = try? XCTUnwrap(
            NewTerminalMenu.modelItems(shell: fixture.context, scope: .repo(repoPath))
                .first { $0.label == "New Claude Fable" }
        )
        item?.action()

        let spawned = fixture.terminalService.spawnCalls
        XCTAssertEqual(spawned.count, 1)
        XCTAssertEqual(spawned.first?.task, "Fable")
        XCTAssertEqual(spawned.first?.command, "claude --model fable")
    }

    func testModelItemSourcesItsEnvFile() async {
        let fixture = await ShellContextFixture.make()
        await addModel(fixture, name: "Qwen (local)")

        let item = try? XCTUnwrap(
            NewTerminalMenu.items(shell: fixture.context, scope: .repo(repoPath))
                .first { $0.label == "New Qwen (local)" }
        )
        item?.action()
        await waitForSpawn(fixture)

        let spawned = fixture.terminalService.spawnCalls
        XCTAssertEqual(spawned.count, 1)
        XCTAssertEqual(spawned.first?.task, "Qwen (local)")
        XCTAssertEqual(
            spawned.first?.command,
            "source \"\(FakeCustomModelService.directory)/qwen-local.env\" && claude"
        )
    }

    /// Karar 178: yerel Ollama kaydı açılmadan önce kapalı sunucu başlatılır.
    func testLocalOllamaModelStartsTheServerBeforeSpawning() async {
        let fixture = await ShellContextFixture.make()
        await addModel(fixture, name: "Qwen (local)")

        NewTerminalMenu.items(shell: fixture.context, scope: .repo(repoPath))
            .first { $0.label == "New Qwen (local)" }?.action()
        await waitForSpawn(fixture)

        let startCount = await fixture.ollama.startCount
        XCTAssertEqual(startCount, 1)
        XCTAssertEqual(fixture.terminalService.spawnCalls.count, 1)
    }

    /// Uzak sunucu kaydı Ollama'ya hiç dokunmaz.
    func testRemoteModelDoesNotTouchOllama() async {
        let fixture = await ShellContextFixture.make()
        await addModel(fixture, preset: .deepSeek, name: "DeepSeek")

        NewTerminalMenu.items(shell: fixture.context, scope: .repo(repoPath))
            .first { $0.label == "New DeepSeek" }?.action()
        await waitForSpawn(fixture)

        let statusCount = await fixture.ollama.statusCount
        XCTAssertEqual(statusCount, 0)
    }

    private func waitForSpawn(_ fixture: ShellContextFixture) async {
        for _ in 0 ..< 200 where fixture.terminalService.spawnCalls.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func addModel(
        _ fixture: ShellContextFixture, preset: CustomModelPreset = .ollama, name: String
    ) async {
        let store = fixture.context.customModels
        store.beginAdding(preset)
        store.editor?.draft.name = name
        if store.editor?.draft.model.isEmpty == true { store.editor?.draft.model = "qwen3.6:35b" }
        await store.saveEditor()
        XCTAssertNil(store.editor, "kayıt kaydedilmeli")
    }

    func testBashItemSpawnsAPlainShell() async {
        let fixture = await ShellContextFixture.make()

        let item = try? XCTUnwrap(
            NewTerminalMenu.items(shell: fixture.context, scope: .repo(repoPath))
                .first { $0.label == "New Bash" }
        )
        item?.action()

        let spawned = fixture.terminalService.spawnCalls
        XCTAssertEqual(spawned.count, 1)
        XCTAssertEqual(spawned.first?.task, "Bash")
        XCTAssertNil(spawned.first?.command)
    }
}
