import Foundation
import LumiKit
import LumiTestSupport
import Testing
@testable import LumiRemote

/// Karar 222: telefon chat'inde görsel okuma ve gönderme.
@Suite @MainActor struct RemoteChatImagesTests {
    private struct Source: ChatTranscriptSourcing {
        let png: Data
        func stream(sessionID: String, repoPath: String) -> AsyncStream<ChatMirrorEvent> { AsyncStream { $0.finish() } }
        func image(sessionID: String, repoPath: String, imageID: String) async -> Data? {
            imageID == "u1#0" ? png : nil
        }
    }

    private let terminal = FakeTerminalService()
    private let screens = FakeTerminalScreens()
    private let png = makePNG(width: 8, height: 8)
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-chat-images-\(UUID().uuidString)")

    private func make() throws -> (RemoteChatImages, TerminalID) {
        let id = try terminal.spawn(repoPath: "/repo", task: nil, command: "claude").id
        screens.styled[id] = ClaudeScreens.prompt("")
        return (RemoteChatImages(
            terminal: terminal, chatSource: Source(png: png), locator: FakeTranscriptLocating(returning: "known"),
            scheduler: InstantScheduler(), screens: screens, directory: directory), id)
    }

    private func upload(_ images: RemoteChatImages, _ id: TerminalID) async throws -> String {
        let result = await images.handle(.uploadImage, [
            "commandId": "u", "sessionId": id.description, "data": png.base64EncodedString(), "ext": "png"])
        return try #require(result.data?["name"])
    }

    private func send(_ images: RemoteChatImages, _ id: TerminalID, _ text: String, _ names: [String]) async -> CommandResult {
        await images.handle(.sendMessage, ["commandId": "s", "sessionId": id.description, "text": text, "images": names])
    }

    @Test func imageIsReadFromTheSessionsTranscript() async throws {
        let (images, id) = try make()
        let found = await images.handle(.readImage, ["commandId": "r", "sessionId": id.description, "imageId": "u1#0"])
        #expect(found.ok && found.data?["image"] == png.base64EncodedString())
        let missing = await images.handle(.readImage, ["commandId": "r", "sessionId": id.description, "imageId": "/etc/passwd"])
        #expect(missing.error == "image_not_found")
    }

    @Test func uploadWritesNothingAndTheMessageGoesInOrder() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (images, id) = try make()
        let names = [try await upload(images, id), try await upload(images, id)]
        #expect(terminal.writtenTexts.isEmpty)

        let result = await send(images, id, "bu ne?", names)

        #expect(result.ok)
        #expect(terminal.writtenTexts.map(\.text) == names.map { directory.appendingPathComponent($0).path } + ["bu ne?", "\r"])
    }

    @Test func anOpenDialogIsNeverAnswered() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (images, id) = try make()
        let name = try await upload(images, id)

        screens.styled[id] = ClaudeScreens.permission()
        #expect(await send(images, id, "x", [name]).error == "screen_busy")
        #expect(terminal.writtenTexts.isEmpty)

        // Menü metin yazıldıktan sonra açılırsa Enter basılmaz.
        let terminal = self.terminal
        screens.onReadStyled = { _ in
            terminal.writtenTexts.count < 2 ? ClaudeScreens.prompt("") : ClaudeScreens.permission()
        }
        #expect(await send(images, id, "x", [name]).error == "not_submitted")
        #expect(!terminal.writtenTexts.contains { $0.text == "\r" })
    }

    @Test(arguments: ["../../etc/passwd", "/etc/passwd", "pasted-1-ab.png", ""])
    func onlyUploadedFilesCanBeAttached(_ name: String) async throws {
        let (images, id) = try make()
        #expect(await send(images, id, "x", [name]).error == "image_not_found")
        #expect(terminal.writtenTexts.isEmpty)
    }

    /// Telefon kanalı: komut servisten geçer, cevap relay'in tek frame sınırına sığar.
    @Test func thePhoneGetsAnImageThatFitsOneRelayFrame() async throws {
        let relay = FakeRelayConnection()
        let phoneTerminal = FakeTerminalServicing()
        let meta = try phoneTerminal.spawn(repoPath: "/repo", task: nil, command: "claude")
        let service = RemoteService(
            paths: .testDefaults(), terminal: phoneTerminal, repos: FakeRepoService(), connection: relay,
            chatSource: Source(png: makePNG(width: 1600, height: 1200, noisy: true)),
            transcriptLocator: FakeTranscriptLocating(returning: "known"), config: FakeConfigService())
        await service.start()
        await relay.injectInbound(type: "command", payload: [
            "action": "read_image", "commandId": "r", "sessionId": meta.id.description, "imageId": "u1#0"])
        try await relay.waitForCount(type: "command_result", atLeast: 1)
        #expect(await relay.lastBool(type: "command_result", key: "ok") == true)
        let size = await relay.lastFrameSize(type: "command_result")
        #expect(size > 100_000 && size < 1_000_000)
        service.stop()
    }
}

extension FakeRelayConnection {
    func lastFrameSize(type: String) -> Int {
        guard let payload = sent.last(where: { $0.type == type })?.payload else { return 0 }
        return RemoteProtocol.envelope(type: type, payload: payload)?.count ?? 0
    }
}
