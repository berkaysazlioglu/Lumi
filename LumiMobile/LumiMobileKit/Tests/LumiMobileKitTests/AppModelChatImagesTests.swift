import XCTest
import LumiWire
@testable import LumiMobileKit

private let png = RemotePastedImage(data: Data([1, 2, 3]), ext: "png")

/// Decision 222: images in the phone chat, both ways.
@MainActor
final class AppModelChatImagesTests: XCTestCase {
    private func makeModel(directory: URL? = nil) -> (AppModel, FakeRelayClient) {
        let client = FakeRelayClient()
        return (AppModel(client: client, store: InMemorySecureStore(), chatImages: ChatImageStore(directory: directory)), client)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Answers the `index`-th command the phone sends.
    private func answer(_ model: AppModel, _ client: FakeRelayClient, _ index: Int, ok: Bool = true,
                        error: String? = nil, data: [String: String]? = nil) async {
        await waitUntil { client.commands.count > index }
        guard client.commands.count > index else { return XCTFail("command \(index) was not sent") }
        model.handle(.commandResult(CommandResult(commandId: client.commands[index].commandId, ok: ok, error: error, data: data)))
    }

    func testRowsShareOneRequestAndTheImageStaysOnThePhone() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-images-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let (model, client) = makeModel(directory: directory)
        async let first = model.chatImage("s1", imageId: "u1#0.0")
        async let second = model.chatImage("s1", imageId: "u1#0.0")
        await answer(model, client, 0, data: ["image": png.data.base64EncodedString(), "ext": "png"])
        let loaded = await [first, second]
        XCTAssertEqual(loaded, [png.data, png.data])
        XCTAssertEqual(client.commands.map(\.action), [.readImage(sessionId: "s1", imageId: "u1#0.0")])

        let (reopened, silent) = makeModel(directory: directory)
        let cached = await reopened.chatImage("s1", imageId: "u1#0.0")
        XCTAssertEqual(cached, png.data)
        XCTAssertTrue(silent.commands.isEmpty)
    }

    func testAtMostTwoImagesAreAskedAtOnce() async {
        let (model, client) = makeModel()
        let loads = (0..<3).map { index in Task { await model.chatImage("s1", imageId: "u\(index)#0") } }
        await waitUntil { client.commands.count >= 2 }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(client.commands.count, 2)
        for index in 0..<3 { await answer(model, client, index, ok: false, error: "image_not_found") }
        for load in loads { let data = await load.value; XCTAssertNil(data) }
    }

    func testAnUnansweredImageCanBeAskedAgain() async {
        let (model, client) = makeModel()
        model.imageReadTimeout = .milliseconds(20)
        let missing = await model.chatImage("s1", imageId: "u1#0")
        XCTAssertNil(missing)
        model.imageReadTimeout = .seconds(5)
        async let retry = model.chatImage("s1", imageId: "u1#0")
        await answer(model, client, 1, data: ["image": png.data.base64EncodedString()])
        let data = await retry
        XCTAssertEqual(data, png.data)
    }

    func testMessageGoesOutAfterEveryImageAndItsEchoRetires() async {
        let (model, client) = makeModel()
        async let outcome = model.sendMessage("s1", text: "bu ne?", images: [png, png])
        await answer(model, client, 0, data: ["name": "a.png"])
        await answer(model, client, 1, data: ["name": "b.png"])
        await waitUntil { client.commands.count == 3 }
        XCTAssertEqual(client.commands[2].action, .sendMessage(sessionId: "s1", text: "bu ne?", images: ["a.png", "b.png"]))
        XCTAssertEqual(model.chatRenderMessages("s1").first?.blocks,
                       [.text("bu ne?", presentation: nil), .image(id: "local-a.png"), .image(id: "local-b.png")])
        let local = await model.chatImage("s1", imageId: "local-a.png")
        XCTAssertEqual(local, png.data)

        let landed = ChatMessage(id: "u1", role: .user, blocks: [
            .text("[Image #1] [Image #2] bu ne?", presentation: nil), .image(id: "u1#1"), .image(id: "u1#2"),
        ], timestampMs: nil, turnId: nil)
        model.handle(.chat(sessionId: "s1", messages: [landed]))
        XCTAssertEqual(model.chatRenderMessages("s1").map(\.id), ["u1"], "the echo must not stay beside the real message")
        await answer(model, client, 2)
        let sent = await outcome
        XCTAssertEqual(sent, .sent)
    }

    func testFailuresSayWhetherTheDraftIsSafeToResend() async {
        for (error, keepsDraft) in [("screen_busy", true), ("not_submitted", false)] {
            let (model, client) = makeModel()
            async let outcome = model.sendMessage("s1", text: "", images: [png])
            await answer(model, client, 0, data: ["name": "a.png"])
            await answer(model, client, 1, ok: false, error: error)
            guard case .failed(_, let keeps) = await outcome else { return XCTFail("expected a failure") }
            XCTAssertEqual(keeps, keepsDraft)
            XCTAssertTrue(model.chatRenderMessages("s1").isEmpty)
        }
    }

    func testAnOlderMacIsNamedAndNothingIsSent() async {
        let (model, client) = makeModel()
        async let outcome = model.sendMessage("s1", text: "x", images: [png])
        await answer(model, client, 0, ok: false, error: "unknown_action")
        let result = await outcome
        XCTAssertEqual(result, .failed("Update Lumi on your Mac to send images.", keepsDraft: true))
        XCTAssertEqual(client.commands.count, 1)
    }
}
