import Foundation
import XCTest
@testable import LumiKit

/// Karar 207: zaman çizelgesi artımlı kurulur — yeni kayıtlar eklenirken
/// öncekiler yeniden işlenmez ve sonuç tek seferlik kurulumla aynıdır.
final class TerminalChatTimelineBuilderTests: XCTestCase {
    private func record(_ id: String, _ role: TerminalTranscriptRecord.Role, _ parts: [TerminalTranscriptRecord.Part],
                        at seconds: Double? = nil) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(id: id, role: role, timestamp: seconds.map(Date.init(timeIntervalSince1970:)), parts: parts)
    }

    private func bash(_ id: String) -> TerminalTranscriptRecord.Part {
        .toolUse(TerminalChatToolCall(id: id, name: "Bash", label: "swift build", detail: "swift build"))
    }

    private func agent(_ id: String) -> TerminalTranscriptRecord.Part {
        .agentUse(TerminalChatAgentRun(toolUseID: id, description: "Görev", agentType: "general-purpose", prompt: "p"))
    }

    /// Mesaj, araç grubu (sonuçları sonradan gelen), ajan kartı ve tekrar eden
    /// turlardan oluşan bir sohbet.
    private var conversation: [TerminalTranscriptRecord] {
        var records: [TerminalTranscriptRecord] = []
        for turn in 0..<12 {
            records.append(record("u\(turn)", .user, [.text("soru \(turn)")], at: Double(turn * 10)))
            records.append(record("a\(turn)", .assistant, [.text("bakıyorum \(turn)"), bash("t\(turn)a"), bash("t\(turn)b")], at: Double(turn * 10 + 1)))
            records.append(record("r\(turn)a", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t\(turn)a", output: "ok"))]))
            if turn % 3 == 0 {
                records.append(record("g\(turn)", .assistant, [agent("ag\(turn)")], at: Double(turn * 10 + 2)))
                records.append(record("gr\(turn)", .user, [.toolResult(TerminalChatToolResult(
                    toolUseID: "ag\(turn)", output: "ham",
                    agent: .init(agentID: "x\(turn)", isLaunch: false, report: "## Rapor \(turn)", toolUses: 2, tokens: 10, durationMs: 5)
                ))]))
            }
            records.append(record("r\(turn)b", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t\(turn)b", isError: turn % 4 == 1, output: "çıktı"))]))
            records.append(record("f\(turn)", .assistant, [.text("bitti \(turn)")], at: Double(turn * 10 + 3)))
        }
        return records
    }

    func testFeedingRecordsInAnyChunksMatchesTheOneShotTimeline() {
        let records = conversation
        let expected = TerminalChatTimeline.snapshot(from: records)
        XCTAssertGreaterThan(expected.entries.count, 30)

        for chunk in [1, 2, 3, 7, 50, records.count] {
            var builder = TerminalChatTimelineBuilder()
            var index = 0
            while index < records.count {
                let end = min(index + chunk, records.count)
                builder.add(Array(records[index..<end]))
                index = end
            }
            XCTAssertEqual(builder.snapshot(), expected, "parça boyu \(chunk)")
            XCTAssertEqual(builder.recordCount, records.count)
        }
    }

    /// Ara anlık görüntü kurucuyu bozmaz: sonraki kayıtlar aynı sonucu verir
    /// (araç sonucu, anlık görüntü alındıktan SONRA gelen çağrıya bağlanır).
    func testTakingSnapshotsBetweenAddsDoesNotChangeTheResult() {
        let records = conversation
        var builder = TerminalChatTimelineBuilder()
        for (index, record) in records.enumerated() {
            builder.add([record])
            let partial = builder.snapshot(liveSince: Date(timeIntervalSince1970: 1_000))
            XCTAssertEqual(partial, TerminalChatTimeline.snapshot(
                from: Array(records[...index]), liveSince: Date(timeIntervalSince1970: 1_000)
            ), "kayıt \(index)")
        }
        XCTAssertEqual(builder.snapshot(), TerminalChatTimeline.snapshot(from: records))
    }

    func testEmptyBuilderHasNoRows() {
        let builder = TerminalChatTimelineBuilder()
        XCTAssertEqual(builder.snapshot(), TerminalChatSnapshot())
        XCTAssertEqual(builder.recordCount, 0)
    }
}
