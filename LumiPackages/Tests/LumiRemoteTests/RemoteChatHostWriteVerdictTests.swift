import Foundation
import LumiKit
import LumiTestSupport
import Testing
@testable import LumiRemote

/// Hub, `write` isteğinin HER birine `command_result` ile hüküm döner (karar 215,
/// tel sürümü 1): yazdıysa `ok`, ekranı controller'ın gördüğünden farklıysa
/// `screen_changed` ve tek bayt yazmaz. Controller'ın yazım hükmünü beklemesi bu
/// sözleşmeye dayanır; tel değişmedi, burada kilitlenir.
@Suite("RemoteChatHost write verdict")
@MainActor
struct RemoteChatHostWriteVerdictTests {
    private final class Frames {
        var sent: [RemoteChatFrame] = []
    }

    private let terminal = FakeTerminalService()
    private let screens = FakeTerminalScreens()

    private func write(
        _ text: String, expecting: TerminalScreenGuard, session: String, host: RemoteChatHost
    ) async throws -> RemoteChatFrame? {
        let frames = Frames()
        let body = String(decoding: try JSONEncoder().encode(RemoteChatRequest.write(text: text, expecting: expecting)), as: UTF8.self)
        await host.handle(["commandId": "c1", "sessionId": session, "body": body], from: "controller-1") { frames.sent.append($0) }
        return frames.sent.last
    }

    private func makeHost() throws -> (RemoteChatHost, TerminalID) {
        let id = try terminal.spawn(repoPath: "/repo", task: nil, command: "claude").id
        screens.styled[id] = ClaudeScreens.prompt("")
        let host = RemoteChatHost(terminal: terminal, services: .init(
            screens: screens, transcripts: FakeTerminalChatSource(events: []), images: FakeTerminalChatImages()))
        return (host, id)
    }

    @Test func aWriteAimedAtTheScreenTheHubSeesIsWrittenAndAcknowledged() async throws {
        let (host, id) = try makeHost()

        let frame = try await write("x", expecting: .prompt, session: id.description, host: host)

        #expect(frame?.commandID == "c1")
        #expect(frame?.error == nil)
        #expect(frame?.payload["ok"] as? Bool == true)
        #expect(terminal.writtenTexts.map(\.text) == ["x"])
    }

    @Test(arguments: [TerminalScreenGuard.unknown, .blocked, .menu("Do you want to proceed?")])
    func aWriteAimedAtAnotherScreenIsRefusedWithoutAByte(expecting: TerminalScreenGuard) async throws {
        let (host, id) = try makeHost()

        let frame = try await write("\r", expecting: expecting, session: id.description, host: host)

        #expect(frame?.error == RemoteChatError.screenChanged)
        #expect(frame?.payload["ok"] as? Bool == false)
        #expect(terminal.writtenTexts.isEmpty)
    }

    /// Hub'ın ekranı controller'ın yazarken gördüğünden sonra değişti (izin menüsü açıldı).
    @Test func aDialogThatOpenedOnTheHubRefusesTheEnter() async throws {
        let (host, id) = try makeHost()
        screens.styled[id] = ClaudeScreens.permission()

        let frame = try await write("\r", expecting: .prompt, session: id.description, host: host)

        #expect(frame?.error == RemoteChatError.screenChanged)
        #expect(terminal.writtenTexts.isEmpty)
    }

    @Test func aWriteToAClosedTerminalSaysSo() async throws {
        let (host, _) = try makeHost()

        let frame = try await write("x", expecting: .prompt, session: UUID().uuidString, host: host)

        #expect(frame?.error == RemoteChatError.sessionNotFound)
        #expect(terminal.writtenTexts.isEmpty)
    }
}
