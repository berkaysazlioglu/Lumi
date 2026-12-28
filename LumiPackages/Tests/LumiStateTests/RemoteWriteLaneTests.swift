import Foundation
import LumiKit
import XCTest
@testable import LumiState

/// Uzak terminale giden yazımların sırası ve hükümleri (karar 215).
@MainActor
final class RemoteWriteLaneTests: XCTestCase {
    private var sent: [String] = []
    private var verdicts: [String: RemoteWriteVerdict] = [:]
    /// Doluysa gönderim bu kapı açılana dek hükmünü vermez.
    private var gate: CheckedContinuation<Void, Never>?
    private var holdsFirst = false

    private func makeLane() -> RemoteWriteLane {
        RemoteWriteLane { [unowned self] write in
            sent.append(write.text)
            if holdsFirst, sent.count == 1 { await withCheckedContinuation { gate = $0 } }
            return verdicts[write.text] ?? .written
        }
    }

    private func write(_ text: String, to lane: RemoteWriteLane) {
        lane.write(.init(text: text, expecting: .prompt))
    }

    func testWritesGoInOrderOneAtATime() async {
        holdsFirst = true
        let lane = makeLane()
        write("a", to: lane)
        write("b", to: lane)
        write("c", to: lane)
        while gate == nil { await Task.yield() }
        XCTAssertEqual(sent, ["a"], "öncekinin hükmü gelmeden sıradaki gitmez")

        gate?.resume()
        let verdict = await lane.settle()

        XCTAssertEqual(sent, ["a", "b", "c"])
        XCTAssertEqual(verdict, .written)
        XCTAssertTrue(lane.isIdle)
    }

    /// Reddedilen yazımın arkasındakiler aynı bayat ekrana göre yazılmıştı.
    func testARefusalDropsWhatWasQueuedBehindIt() async {
        verdicts["a"] = .refused(RemoteChatError.screenChanged)
        let lane = makeLane()
        write("a", to: lane)
        write("\r", to: lane)

        let verdict = await lane.settle()

        XCTAssertEqual(sent, ["a"], "Enter hiç yola çıkmadı")
        XCTAssertEqual(verdict, .refused(RemoteChatError.screenChanged))
    }

    /// Hüküm bir kez sorulur; sonraki yazımlar temiz başlar.
    func testAVerdictIsReportedOnceAndLaterWritesStartClean() async {
        verdicts["a"] = .refused(RemoteChatError.screenChanged)
        let lane = makeLane()
        write("a", to: lane)
        _ = await lane.settle()
        let idle = await lane.settle()
        XCTAssertEqual(idle, .idle, "doğrulanacak yazım kalmadı")

        write("b", to: lane)
        let verdict = await lane.settle()

        XCTAssertEqual(sent, ["a", "b"])
        XCTAssertEqual(verdict, .written)
    }

    /// Cevapsız yazım akışı durdurmaz: sonuç ekrandan okunacaktır.
    func testAnUnansweredWriteLetsTheRestThrough() async {
        verdicts["a"] = .unanswered
        let lane = makeLane()
        write("a", to: lane)
        write("b", to: lane)

        let verdict = await lane.settle()

        XCTAssertEqual(sent, ["a", "b"])
        XCTAssertEqual(verdict, .unanswered)
    }

    func testARefusalOutweighsAnUnansweredWrite() async {
        verdicts["a"] = .unanswered
        verdicts["b"] = .refused(RemoteWriteVerdict.notConnected)
        let lane = makeLane()
        write("a", to: lane)
        write("b", to: lane)

        let verdict = await lane.settle()

        XCTAssertEqual(verdict, .refused(RemoteWriteVerdict.notConnected))
    }

    func testCancelDropsTheQueue() async {
        holdsFirst = true
        let lane = makeLane()
        write("a", to: lane)
        write("b", to: lane)
        while gate == nil { await Task.yield() }

        lane.cancel()
        gate?.resume()
        _ = await lane.settle()

        XCTAssertEqual(sent, ["a"])
    }

    func testNoticesNameTheReason() {
        XCTAssertNil(RemoteWriteVerdict.written.refusalNotice(agent: "Claude"))
        XCTAssertNil(RemoteWriteVerdict.idle.refusalNotice(agent: "Claude"))
        XCTAssertNil(RemoteWriteVerdict.unanswered.refusalNotice(agent: "Claude"))
        XCTAssertEqual(
            RemoteWriteVerdict.refused(RemoteChatError.screenChanged).refusalNotice(agent: "Claude"),
            "The hub didn't type this — Claude's screen there isn't what Lumi was showing. Check it and send again."
        )
        XCTAssertEqual(
            RemoteWriteVerdict.refused(RemoteWriteVerdict.notConnected).refusalNotice(agent: "Codex"),
            "The hub isn't connected — nothing was sent."
        )
        XCTAssertTrue(RemoteWriteVerdict.refused("too_large").refusalNotice(agent: "Claude")?.contains("too_large") == true)
    }
}
