import Foundation
import LumiKit
import LumiTestSupport
import Testing
@testable import LumiRemote

/// Telefonun / hub controller'ının açtırdığı terminal "arka planda açıldı" diye
/// bildirilir: Mac'in başındaki kullanıcının seçili terminalinden seçimi almaz.
/// Bildirim spawn ile AYNI turda gelir — `.spawned` olayı store'a sonra işlenir.
@Suite("Remote background spawn")
@MainActor
struct RemoteBackgroundSpawnTests {
    private final class Recorder {
        var noted: [TerminalID] = []
    }

    private func handler(_ term: FakeTerminalService, _ recorder: Recorder) -> RemoteCommandHandler {
        RemoteCommandHandler(
            terminal: term, trust: FakeClaudeWorkspaceTrust(), config: FakeConfigService(),
            onBackgroundSpawn: { recorder.noted.append($0) }
        )
    }

    @Test(arguments: [nil, "chat", "shell"] as [String?])
    func everyStartSessionKindIsNoted(kind: String?) async throws {
        let term = FakeTerminalService()
        let recorder = Recorder()
        var payload: [String: Any] = ["action": "start_session", "repoPath": "/repo", "prompt": "", "commandId": "c1"]
        if let kind { payload["kind"] = kind }

        let result = await handler(term, recorder).handle(payload)

        #expect(result.ok)
        let spawned = try #require(term.spawnedMetas.last)
        #expect(recorder.noted == [spawned.id])
    }

    @Test func aFailedSpawnNotesNothing() async {
        let term = FakeTerminalService()
        term.failSpawns = true
        let recorder = Recorder()

        let result = await handler(term, recorder).handle([
            "action": "start_session", "kind": "chat", "repoPath": "/repo", "prompt": "", "commandId": "c1",
        ])

        #expect(!result.ok)
        #expect(recorder.noted.isEmpty)
    }
}
