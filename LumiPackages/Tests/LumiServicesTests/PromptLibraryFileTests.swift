import XCTest
import LumiKit
@testable import LumiServices

/// Karar 152: `~/.lumi/prompts/` ek-günlüğü + ayar dosyası.
final class PromptLibraryFileTests: XCTestCase {
    private var directory: URL!
    private var recordsFile: URL { directory.appendingPathComponent("prompts.jsonl") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumi-prompt-tests-\(UUID().uuidString)")
            .appendingPathComponent("prompts")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }

    private func record(
        _ id: String,
        text: String = "metin",
        model: String? = "claude-opus-5-5",
        session: String? = "s1",
        tags: [String]? = nil
    ) -> PromptRecord {
        PromptRecord(
            id: id,
            text: text,
            date: Date(timeIntervalSince1970: 1_700_000_000.123),
            cwd: "/w/Lumi",
            project: "Lumi",
            model: model,
            sessionID: session,
            tags: tags
        )
    }

    private func sorted(_ records: [PromptRecord]) -> [PromptRecord] {
        records.sorted { $0.id < $1.id }
    }

    func testLoadWithoutDirectoryIsEmptyWithDefaultSettings() async {
        let snapshot = await PromptLibraryFile(directory: directory).load()
        XCTAssertEqual(snapshot, PromptLibrarySnapshot())
        XCTAssertEqual(snapshot.settings, PromptLibrarySettings(captureEnabled: false, tags: []))
    }

    func testAppendRoundTripsAllFields() async throws {
        let file = PromptLibraryFile(directory: directory)
        let records = [
            record("a", text: "çok\nsatırlı \"tırnak\" /yol", tags: ["bug-fix", "ui"]),
            record("b", model: nil, session: nil, tags: []),
            record("c", tags: nil),
        ]
        try await file.append(records.map { .upsert($0) })

        let snapshot = await file.load()
        XCTAssertEqual(sorted(snapshot.records), records)
        XCTAssertEqual(snapshot.records.first { $0.id == "b" }?.tags, [])
        XCTAssertNil(snapshot.records.first { $0.id == "c" }?.tags)
        XCTAssertNil(snapshot.records.first { $0.id == "b" }?.model)
        XCTAssertEqual(snapshot.deletedIDs, [])
    }

    func testLaterUpsertWins() async throws {
        let file = PromptLibraryFile(directory: directory)
        try await file.append([.upsert(record("a"))])
        try await file.append([.upsert(record("a", tags: ["refactor"]))])
        let snapshot = await file.load()
        XCTAssertEqual(snapshot.records, [record("a", tags: ["refactor"])])
    }

    func testDeleteWritesTombstoneAndUpsertRevives() async throws {
        let file = PromptLibraryFile(directory: directory)
        try await file.append([.upsert(record("a")), .upsert(record("b")), .delete(id: "a")])
        var snapshot = await file.load()
        XCTAssertEqual(snapshot.records.map(\.id), ["b"])
        XCTAssertEqual(snapshot.deletedIDs, ["a"])

        try await file.append([.upsert(record("a", text: "geri"))])
        snapshot = await file.load()
        XCTAssertEqual(sorted(snapshot.records).map(\.id), ["a", "b"])
        XCTAssertEqual(snapshot.records.first { $0.id == "a" }?.text, "geri")
        XCTAssertEqual(snapshot.deletedIDs, [])
    }

    func testTornAndGarbageLinesAreIgnored() async throws {
        let file = PromptLibraryFile(directory: directory)
        try await file.append([.upsert(record("a"))])
        let handle = try FileHandle(forWritingTo: recordsFile)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("çöp\n{\"id\":\"x\"}\n{\"id\":\"b\",\"text\":\"yar".utf8))
        try handle.close()

        let snapshot = await file.load()
        XCTAssertEqual(snapshot.records, [record("a")])
        XCTAssertEqual(snapshot.deletedIDs, [])
    }

    func testResetClearsRecordsAndTombstonesButKeepsSettings() async throws {
        let file = PromptLibraryFile(directory: directory)
        let settings = PromptLibrarySettings(captureEnabled: true, tags: [PromptTag(id: "t1", name: "ui", detail: "arayüz")])
        try await file.saveSettings(settings)
        try await file.append([.upsert(record("a")), .delete(id: "b")])

        try await file.reset()
        let snapshot = await file.load()
        XCTAssertEqual(snapshot.records, [])
        XCTAssertEqual(snapshot.deletedIDs, [])
        XCTAssertEqual(snapshot.settings, settings)

        // Dosya yokken reset de hata vermez.
        try await file.reset()
    }

    func testSettingsRoundTrip() async throws {
        let file = PromptLibraryFile(directory: directory)
        let settings = PromptLibrarySettings(captureEnabled: true, tags: [
            PromptTag(id: "t1", name: "bug-fix", detail: "Hata düzeltme istekleri"),
            PromptTag(id: "t2", name: "refactor", detail: ""),
        ])
        try await file.saveSettings(settings)
        let loaded = await PromptLibraryFile(directory: directory).load().settings
        XCTAssertEqual(loaded, settings)
    }

    func testCompactionRewritesLogWhenDeadLinesPileUp() async throws {
        let file = PromptLibraryFile(directory: directory)
        let churn = PromptLibraryFile.compactionSlack + 100
        var changes: [PromptLibraryChange] = (0..<churn).map { .upsert(record("a", text: "sürüm \($0)")) }
        changes += [.upsert(record("b")), .upsert(record("gone")), .delete(id: "gone")]
        try await file.append(changes)
        let sizeBefore = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: recordsFile.path)[.size] as? Int)

        let first = await file.load()
        let sizeAfter = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: recordsFile.path)[.size] as? Int)
        XCTAssertLessThan(sizeAfter, sizeBefore)
        let lines = try String(contentsOf: recordsFile, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)

        let second = await PromptLibraryFile(directory: directory).load()
        XCTAssertEqual(sorted(first.records), sorted(second.records))
        XCTAssertEqual(sorted(second.records).map(\.id), ["a", "b"])
        XCTAssertEqual(second.records.first { $0.id == "a" }?.text, "sürüm \(churn - 1)")
        XCTAssertEqual(second.deletedIDs, ["gone"])
        XCTAssertEqual(first.deletedIDs, second.deletedIDs)
    }

    func testNoCompactionBelowSlack() async throws {
        let file = PromptLibraryFile(directory: directory)
        try await file.append((0..<10).map { .upsert(record("a", text: "\($0)")) })
        _ = await file.load()
        let lines = try String(contentsOf: recordsFile, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 10)
    }

    /// Karar 153: son seçilen sekme ayarlarla birlikte saklanır; anahtar yoksa
    /// (karar 152 dosyası) ya da tanınmıyorsa Prompts açılır.
    func testSelectedTabRoundTripsAndDefaultsToPrompts() throws {
        let saved = try PromptLibraryCodec.encode(PromptLibrarySettings(selectedTab: .chats))
        XCTAssertEqual(PromptLibraryCodec.decodeSettings(saved)?.selectedTab, .chats)
        XCTAssertEqual(PromptLibraryCodec.decodeSettings(Data(#"{"captureEnabled":true}"#.utf8))?.selectedTab, .prompts)
        XCTAssertEqual(PromptLibraryCodec.decodeSettings(Data(#"{"selectedTab":"nope"}"#.utf8))?.selectedTab, .prompts)
    }
}
