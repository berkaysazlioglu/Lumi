import Foundation
@testable import LumiKit
import XCTest

/// Karar 215: hub ile controller farklı sürümde olabilir. Biçimin uyumsuz değişmesi
/// burada yakalanır; o zaman `RemoteChatDescriptor.currentVersion` artırılır.
final class RemoteChatWireTests: XCTestCase {
    /// Sürüm 1'in yazdığı gövde — elle düzenlenmez.
    private let v1 = #"{"isSnapshot":true,"token":7,"records":[{"id":"a1","role":{"assistant":{}},"parts":[{"text":{"_0":"merhaba"}},{"toolUse":{"_0":{"id":"t","name":"Bash","label":"ls","detail":"ls","isError":false,"images":[],"category":{"command":{}},"isFinished":true,"isInterrupted":false,"changes":[],"webHits":[]}}}],"effort":"high","isSteer":false},{"id":"new","role":{"assistant":{}},"parts":[{"hologram":{"_0":"?"}}],"isSteer":false}]}"#

    func testVersionOneBodyStillDecodesAndUnknownRecordsAreDropped() throws {
        let push = try JSONDecoder().decode(RemoteChatPush.self, from: Data(v1.utf8))
        guard case .transcript(let records, true, 7) = push else { return XCTFail("\(push)") }
        XCTAssertEqual(records.map(\.id), ["a1"])
        XCTAssertEqual(records[0].parts.first, .text("merhaba"))
        XCTAssertEqual(records[0].effort, .high)
    }

    func testPushesSurviveFraming() throws {
        let hook = AgentHookEvent(provider: .codex, terminalID: TerminalID(), kind: .unknown("X"), toolInput: "{}", receivedAt: Date(timeIntervalSince1970: 5))
        for push in [RemoteChatPush.hook(hook, isReplay: true), .interrupted, .ended, .transcript([], isSnapshot: false, resumeToken: 3)] {
            var assembler = RemoteChatAssembler()
            let packed = try RemoteChatFrames.parts(push).compactMap { assembler.append($0) }
            XCTAssertEqual(try RemoteChatFrames.decode(RemoteChatPush.self, from: XCTUnwrap(packed.first)), push)
        }
    }

    func testAssemblerDropsAMessageWithAMissingPart() {
        var assembler = RemoteChatAssembler()
        let body = Data("x".utf8).base64EncodedString()
        XCTAssertNil(assembler.append(["part": "0", "parts": "3", "body": body]))
        XCTAssertNil(assembler.append(["part": "2", "parts": "3", "body": body]))
        XCTAssertNil(assembler.append(["part": "1", "parts": "3", "body": body]))
        XCTAssertEqual(assembler.append(["part": "0", "parts": "1", "body": body]), Data("x".utf8), "sıradaki mesaj sağlam başlar")
    }

    func testAnotherVersionIsNotSupported() {
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/p", createdAt: Date(), provider: .claude)
        var descriptor = RemoteChatDescriptor(meta: meta, provider: .claude)
        XCTAssertTrue(descriptor.isSupported)
        descriptor.version += 1
        XCTAssertFalse(descriptor.isSupported)
    }
}
