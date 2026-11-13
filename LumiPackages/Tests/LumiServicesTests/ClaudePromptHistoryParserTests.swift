import XCTest
import LumiKit
@testable import LumiServices

/// Karar 152: `~/.claude/history.jsonl` ayrıştırması.
final class ClaudePromptHistoryParserTests: XCTestCase {
    static func line(
        _ display: String,
        ms: Int64 = 1_700_000_000_123,
        session: String? = "s1",
        project: String = "/w/Lumi",
        pasted: [String: Any]? = nil
    ) -> String {
        var object: [String: Any] = ["display": display, "timestamp": ms, "project": project]
        if let session { object["sessionId"] = session }
        if let pasted { object["pastedContents"] = pasted }
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private func parse(_ lines: [String], cache: @escaping (String) -> String? = { _ in nil }) -> [ClaudePromptHistoryParser.Entry] {
        ClaudePromptHistoryParser.parse(Data(lines.joined().utf8), pasteCache: cache)
    }

    func testEntryFields() {
        let entries = parse([Self.line("  login ekranını düzelt  ")])
        XCTAssertEqual(entries, [.init(
            id: "h:s1:1700000000123",
            text: "login ekranını düzelt",
            date: Date(timeIntervalSince1970: 1_700_000_000.123),
            project: "/w/Lumi",
            sessionID: "s1"
        )])
        XCTAssertEqual(entries.first?.id, PromptRecord.historyID(sessionID: "s1", timestampMilliseconds: 1_700_000_000_123))
    }

    func testSessionCommandsAreSkippedButSkillsPathsAndTextKept() {
        let entries = parse([
            Self.line("/clear", ms: 1),
            Self.line("/model opus", ms: 2),
            Self.line("/rewind", ms: 3),
            Self.line("/rename x", ms: 4),
            Self.line("/figma-ui args", ms: 5),
            Self.line("/Users/me/file.txt look at this", ms: 6),
            Self.line("düz metin", ms: 7),
        ])
        XCTAssertEqual(entries.map(\.text), ["/figma-ui args", "/Users/me/file.txt look at this", "düz metin"])
    }

    func testPasteExpandsFromInlineContent() {
        let entries = parse([Self.line(
            "şunu düzelt [Pasted text #1 +3 lines] lütfen",
            pasted: ["1": ["id": 1, "type": "text", "content": "satır1\nsatır2"]]
        )])
        XCTAssertEqual(entries.first?.text, "şunu düzelt satır1\nsatır2 lütfen")
    }

    func testPasteExpandsFromCacheViaContentHash() {
        var asked: [String] = []
        let entries = parse([Self.line(
            "[Pasted text #2] ve [Pasted text #3 +9 lines]",
            pasted: [
                "2": ["id": 2, "type": "text", "contentHash": "abc123"],
                "3": ["id": 3, "type": "text", "contentHash": "missing"],
            ]
        )]) { hash in
            asked.append(hash)
            return hash == "abc123" ? "cache içeriği" : nil
        }
        // Çözülemeyen yer tutucu olduğu gibi kalır.
        XCTAssertEqual(entries.first?.text, "cache içeriği ve [Pasted text #3 +9 lines]")
        XCTAssertEqual(Set(asked), ["abc123", "missing"])
    }

    func testEntryWithoutSessionID() {
        let entries = parse([Self.line("oturumsuz", ms: 42, session: nil)])
        XCTAssertEqual(entries.first?.id, "h::42")
        XCTAssertNil(entries.first?.sessionID)
    }

    func testMalformedLinesAreSkipped() {
        let lines = [
            "çöp satır\n",
            #"{"display":"zamansız"}"# + "\n",
            #"{"timestamp":5}"# + "\n",
            Self.line("   ", ms: 6),
            Self.line("geçerli", ms: 7),
            #"{"display":"yarım"#,
        ]
        XCTAssertEqual(parse(lines).map(\.text), ["geçerli"])
    }
}
