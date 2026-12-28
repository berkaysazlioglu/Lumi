import Foundation
import LumiKit
import SQLite3
import Testing
@testable import LumiServices

/// Karar 214: Codex rollout'unu bulma, izleme ve kaldığı yerden sürdürme.
@Suite struct CodexRolloutTailTests {
    private static let thread = "01a2bbd7-ab84-7aa1-b221-3c6a68fcd33c"
    private static let segment = "01a2bbd8-750d-7893-82d3-ba1981d29f16"
    private static let child = "01a2bbd9-624a-74a3-b392-14459e825e17"

    /// Geçici bir `CODEX_HOME`.
    private final class Home {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-codex-\(UUID().uuidString)")
        deinit { try? FileManager.default.removeItem(at: url) }

        func file(_ day: String, _ ids: String, folder: String = "sessions") -> URL {
            url.appendingPathComponent("\(folder)/2026/12/\(day)/rollout-2026-12-\(day)T10-00-00-\(ids).jsonl")
        }

        @discardableResult
        func write(_ lines: [String], to file: URL) throws -> URL {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: file)
            return file
        }

        func append(_ text: String, to file: URL) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
    }

    private static func meta(_ id: String, ordinal: Int = 0, extra: String = "") -> String {
        #"{"timestamp":"2026-12-24T10:00:00.000Z","ordinal":\#(ordinal),"type":"session_meta","payload":{"id":"\#(id)","cwd":"/work/app","history_mode":"paginated"\#(extra)}}"#
    }

    private static func said(_ text: String, _ ordinal: Int) -> String {
        #"{"timestamp":"2026-12-24T10:00:01.000Z","ordinal":\#(ordinal),"type":"event_msg","payload":{"type":"item_completed","thread_id":"t","turn_id":"T","item":{"type":"AgentMessage","id":"m\#(ordinal)","content":[{"type":"Text","text":"\#(text)"}],"phase":"final_answer"}}}"#
    }

    private func tail(_ home: Home, thread: String = thread, hint: String? = nil, cursor: TerminalChatTranscriptCursor? = nil) -> CodexRolloutTail {
        CodexRolloutTail(locator: CodexRolloutLocator(home: home.url), threadID: thread, hint: hint, cwd: "/work/app", resumingAt: cursor)
    }

    /// Dizin taraması seyrektir: dosya birkaç yoklama sonra bulunur.
    private func pollUntilUpdate(_ tail: inout CodexRolloutTail) -> TerminalChatTranscriptUpdate? {
        for _ in 0..<20 {
            if let update = tail.poll() { return update }
        }
        return nil
    }

    private func texts(_ update: TerminalChatTranscriptUpdate?) -> [String] {
        let records: [TerminalTranscriptRecord] = switch update?.event {
        case .snapshot(let records), .append(let records): records
        case nil: []
        }
        return records.flatMap(\.parts).compactMap { if case .text(let text) = $0 { text } else { nil } }
    }

    private func isSnapshot(_ update: TerminalChatTranscriptUpdate?) -> Bool {
        if case .snapshot = update?.event { return true }
        return false
    }

    // MARK: - İzleme

    @Test func missingFileIsAnEmptySnapshotUntilTheFirstPrompt() throws {
        let home = Home()
        var tail = tail(home)
        #expect(tail.poll()?.event == .snapshot([]))
        #expect(tail.poll() == nil, "beklerken yeniden yayılmaz")
        try home.write([Self.meta(Self.thread), Self.said("hello", 1)], to: home.file("24", Self.thread))
        let update = pollUntilUpdate(&tail)
        #expect(isSnapshot(update))
        #expect(texts(update) == ["hello"])
    }

    @Test func halfWrittenHeaderCountsAsAMissingFile() throws {
        let home = Home()
        let header = Self.meta(Self.thread)
        let file = home.file("24", Self.thread)
        try home.write([], to: file)
        try home.append(String(header.prefix(30)), to: file)
        var tail = tail(home)
        #expect(tail.poll()?.event == .snapshot([]))
        try home.append(header.dropFirst(30) + "\n" + Self.said("hello", 1) + "\n", to: file)
        #expect(texts(pollUntilUpdate(&tail)) == ["hello"])
    }

    @Test func appendsAndResumesFromTheCursor() throws {
        let home = Home()
        let file = try home.write([Self.meta(Self.thread), Self.said("one", 1)], to: home.file("24", Self.thread))
        var tail = tail(home)
        let first = tail.poll()
        #expect(texts(first) == ["one"])
        #expect(tail.poll() == nil)

        let next = Self.said("two", 2)
        try home.append(String(next.prefix(40)), to: file)
        #expect(tail.poll() == nil, "yarım satır beklenir")
        try home.append(next.dropFirst(40) + "\n", to: file)
        let second = tail.poll()
        #expect(!isSnapshot(second))
        #expect(texts(second) == ["two"])

        var resumed = self.tail(home, cursor: second?.cursor)
        #expect(resumed.poll() == nil, "eklenen yok")
        try home.append(Self.said("three", 3) + "\n", to: file)
        let third = resumed.poll()
        #expect(!isSnapshot(third))
        #expect(texts(third) == ["three"])
        #expect(third?.cursor?.lineIndex == 4)
    }

    @Test func liveRowSurvivesAResume() throws {
        let home = Home()
        let call = #"{"timestamp":"2026-12-24T10:00:01.000Z","ordinal":1,"type":"response_item","payload":{"type":"custom_tool_call","id":"c","call_id":"call_1","name":"exec","input":"tools.exec_command({cmd:\"make\"})"}}"#
        let item = #"{"timestamp":"2026-12-24T10:00:02.000Z","ordinal":2,"type":"event_msg","payload":{"type":"item_completed","item":{"type":"CommandExecution","id":"exec-1","command":["/bin/zsh","-lc","make"],"parsed_cmd":[],"status":"completed","exit_code":0}}}"#
        let file = try home.write([Self.meta(Self.thread), call], to: home.file("24", Self.thread))
        var tail = tail(home)
        let first = tail.poll()
        var resumed = self.tail(home, cursor: first?.cursor)
        try home.append(item + "\n", to: file)
        guard case .append(let records)? = resumed.poll()?.event, case .toolUse(let done)? = records.first?.parts.first else {
            return #expect(Bool(false), "öğe gelmedi")
        }
        #expect(done.id == "live:call_1" && done.isFinished)
    }

    @Test func rewrittenOrShorterFileIsReadAgain() throws {
        let home = Home()
        let file = try home.write([Self.meta(Self.thread), Self.said("one", 1), Self.said("two", 2)], to: home.file("24", Self.thread))
        var tail = tail(home)
        _ = tail.poll()
        try home.write([Self.meta(Self.thread), Self.said("only", 1)], to: file)
        let shorter = tail.poll()
        #expect(isSnapshot(shorter) && texts(shorter) == ["only"])

        try FileManager.default.removeItem(at: file)
        #expect(tail.poll() == nil, "silinen dosyanın satırları durur")
        try home.write([Self.meta(Self.thread), Self.said("a", 1), Self.said("b", 2), Self.said("c", 3)], to: file)
        let replaced = pollUntilUpdate(&tail)
        #expect(isSnapshot(replaced) && texts(replaced) == ["a", "b", "c"])
    }

    @Test func heavyLinesAreSkippedAndKeepTheOffsetRight() throws {
        let home = Home()
        let image = String(repeating: "A", count: 3 << 20)
        let heavy = #"{"timestamp":"2026-12-24T10:00:01.000Z","ordinal":1,"type":"response_item","payload":{"type":"custom_tool_call_output","id":"x","call_id":"call_1","output":[{"type":"input_image","image_url":"data:image/png;base64,\#(image)"}]}}"#
        let file = try home.write([Self.meta(Self.thread), heavy, Self.said("after", 2)], to: home.file("24", Self.thread))
        var tail = tail(home)
        let update = tail.poll()
        #expect(texts(update) == ["after"])
        #expect(update?.cursor?.offset == TranscriptTail.fileSize(file))
        #expect(update?.cursor?.lineIndex == 3)
    }

    // MARK: - Dosyayı bulma

    @Test func rewoundThreadReadsItsBaseThenTheNewestSegment() throws {
        let home = Home()
        let kept = [Self.meta(Self.thread), Self.said("kept", 1)]
        let length = kept.map { $0.utf8.count + 1 }.reduce(0, +)
        let base = try home.write(kept + [Self.said("abandoned", 2)], to: home.file("24", Self.thread))
        var tail = tail(home)
        #expect(texts(tail.poll()) == ["kept", "abandoned"])

        let history = #","history_base":{"thread_id":"\#(Self.thread)","end_ordinal_exclusive":2,"end_byte_offset":\#(length)}"#
        let next = try home.write(
            [Self.meta(Self.thread, ordinal: 2, extra: history), Self.said("after rewind", 3)],
            to: home.file("25", "\(Self.thread)_\(Self.segment)")
        )
        #expect(CodexRolloutLocator(home: home.url).locate(threadID: Self.thread, hint: nil, searchesDirectories: true)?.lastPathComponent == next.lastPathComponent)
        var fresh = self.tail(home, hint: next.path)
        #expect(texts(fresh.poll()) == ["kept", "after rewind"])
        #expect(CodexRolloutLocator(home: home.url).rollout(physicalID: Self.thread)?.lastPathComponent == base.lastPathComponent)

        // Kaynak parça yoksa sohbetin kalanı yine açılır.
        try FileManager.default.removeItem(at: base)
        var partial = self.tail(home, hint: next.path)
        guard case .snapshot(let records)? = partial.poll()?.event else { return #expect(Bool(false)) }
        #expect(records.contains { $0.parts.contains { if case .alert = $0 { true } else { false } } })
        #expect(records.last?.parts == [.text("after rewind")])
    }

    @Test func locatorChecksTheHintAndSearchesTheArchive() throws {
        let home = Home()
        let other = try home.write([Self.meta(Self.child)], to: home.file("24", Self.child))
        let archived = try home.write([Self.meta(Self.thread)], to: home.url.appendingPathComponent(
            "archived_sessions/rollout-2026-11-02T10-00-00-\(Self.thread).jsonl"
        ))
        let locator = CodexRolloutLocator(home: home.url)
        #expect(locator.locate(threadID: Self.thread, hint: other.path, searchesDirectories: true)?.path == archived.path,
                "başka thread'in dosyası kabul edilmez")
        #expect(locator.locate(threadID: Self.thread, hint: nil, searchesDirectories: false) == nil)
        #expect(CodexRolloutName(fileName: "rollout-2026-12-24T10-00-00-\(Self.thread).jsonl.zst") == nil)
        #expect(CodexRolloutName(fileName: "rollout-x.jsonl") == nil)
    }

    @Test func stateDatabaseGivesThePathWithoutASearch() throws {
        let home = Home()
        let file = try home.write([Self.meta(Self.thread)], to: home.file("24", Self.thread))
        for version in [4, 12] {
            var connection: OpaquePointer?
            #expect(sqlite3_open(home.url.appendingPathComponent("state_\(version).sqlite").path, &connection) == SQLITE_OK)
            let path = version == 12 ? file.path : "/eski/yol"
            let sql = "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL);"
                + "INSERT INTO threads VALUES ('\(Self.thread)', '\(path)');"
            #expect(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
            sqlite3_close(connection)
        }
        #expect(CodexStateDatabase.newestDatabase(in: home.url)?.lastPathComponent == "state_12.sqlite")
        #expect(CodexStateDatabase.rolloutPath(threadID: Self.thread, home: home.url) == file.path)
        #expect(CodexStateDatabase.rolloutPath(threadID: Self.child, home: home.url) == nil)
        #expect(CodexRolloutLocator(home: home.url).locate(threadID: Self.thread, hint: nil, searchesDirectories: false)?.path == file.path)
    }

    @Test func readingTheStateDatabaseLeavesNoFilesBehind() throws {
        let home = Home()
        try FileManager.default.createDirectory(at: home.url, withIntermediateDirectories: true)
        let database = home.url.appendingPathComponent("state_5.sqlite").path
        func run(_ connection: OpaquePointer?, _ sql: String) -> Bool { sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK }
        var writer: OpaquePointer?
        #expect(sqlite3_open(database, &writer) == SQLITE_OK)
        #expect(run(writer, "PRAGMA journal_mode=WAL; CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL);"))
        #expect(run(writer, "INSERT INTO threads VALUES ('\(Self.thread)', '/a');"))
        #expect(CodexStateDatabase.rolloutPath(threadID: Self.thread, home: home.url) == "/a", "yazılan ama aktarılmamış kayıt görülür")
        #expect(run(writer, "PRAGMA wal_checkpoint(TRUNCATE);"))
        sqlite3_close(writer)
        // Apple'ın SQLite'ı bu dosyaları kapanışta silmez.
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: database + suffix) }

        #expect(try FileManager.default.contentsOfDirectory(atPath: home.url.path) == ["state_5.sqlite"])
        #expect(CodexStateDatabase.rolloutPath(threadID: Self.thread, home: home.url) == "/a")
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.url.path) == ["state_5.sqlite"])
    }

    // MARK: - Kaynak

    private func first(_ source: TerminalChatTranscriptSource, _ reference: TerminalChatTranscriptReference) async -> TerminalChatTranscriptUpdate? {
        var iterator = source.updates(reference, resumingAt: nil).makeAsyncIterator()
        return await iterator.next()
    }

    @Test func sourceUsesTheThreadsOwnHomeAndOpensSubagents() async throws {
        let (own, standard) = (Home(), Home())
        try own.write([Self.meta(Self.thread), Self.said("own", 1)], to: own.file("24", Self.thread))
        try own.write([Self.meta(Self.child), Self.said("child", 1)], to: own.file("24", Self.child))
        try standard.write([Self.meta(Self.thread), Self.said("other account", 1)], to: standard.file("24", Self.thread))
        let source = TerminalChatTranscriptSource(
            home: standard.url, environment: ["CODEX_HOME": standard.url.path], pollInterval: .seconds(60)
        )
        let reference = TerminalChatTranscriptReference.codex(Self.thread, in: "/work/app", home: own.url.path)
        #expect(texts(await first(source, reference)) == ["own"])
        #expect(texts(await first(source, reference.subagent(Self.child))) == ["child"])
        #expect(texts(await first(source, .codex(Self.thread, in: "/work/app"))) == ["other account"])
        let missing = TerminalChatTranscriptReference.codex(Self.segment, in: "/work/app", home: own.url.path)
        #expect(await first(source, missing)?.event == .snapshot([]), "başka hesaba düşülmez")
    }

    @Test func claudeSubagentTranscriptIsReadFromItsOwnFile() async throws {
        let home = Home()
        let session = "44444444-4444-4444-4444-444444444444"
        let line = #"{"type":"assistant","uuid":"a1","isSidechain":true,"message":{"content":[{"type":"text","text":"from the agent"}]}}"#
        let folder = home.url.appendingPathComponent(".claude/projects/-work-app")
        try home.write([line], to: folder.appendingPathComponent("\(session)/subagents/agent-a12f.jsonl"))
        try home.write([line], to: folder.appendingPathComponent("\(session).jsonl"))
        let source = TerminalChatTranscriptSource(home: home.url, environment: [:], pollInterval: .seconds(60))
        let reference = TerminalChatTranscriptReference.claude(session, in: "/work/app")
        #expect(texts(await first(source, reference.subagent("a12f"))) == ["from the agent"])
        #expect(texts(await first(source, reference)).isEmpty, "ana sohbette alt ajan mesajı gösterilmez")
        #expect(await first(source, reference.subagent("../x")) == nil)
    }

    // MARK: - Görseller

    @Test func deletedPasteIsReadFromTheRawPrompt() async throws {
        let home = Home()
        let pixels = [Data([1, 2, 3]), Data([4, 5, 6])]
        let blocks = pixels.map {
            #"{"type":"input_text","text":"<image>"},{"type":"input_image","image_url":"data:image/png;base64,\#($0.base64EncodedString())"}"#
        }
        let raw = #"{"timestamp":"2026-12-24T10:00:01.000Z","ordinal":1,"type":"response_item","payload":{"type":"message","id":"r","role":"user","content":[\#(blocks.joined(separator: ","))]}}"#
        let prompt = #"{"timestamp":"2026-12-24T10:00:01.000Z","ordinal":2,"type":"event_msg","payload":{"type":"item_completed","item":{"type":"UserMessage","id":"u","content":[{"type":"local_image","path":"/yok/a.png"},{"type":"local_image","path":"/yok/b.png"},{"type":"text","text":"[Image #1] [Image #2]"}]}}}"#
        let made = #"{"timestamp":"2026-12-24T10:00:02.000Z","ordinal":3,"type":"event_msg","payload":{"type":"item_completed","item":{"type":"Extension","kind":"image_gen.generation","id":"g","status":"completed","revisedPrompt":"kite","result":"\#(Data([7, 8]).base64EncodedString())","savedPath":"/yok/c.png"}}}"#
        try home.write([Self.meta(Self.thread), raw, prompt, made], to: home.file("24", Self.thread))
        var tail = tail(home)
        guard case .snapshot(let records)? = tail.poll()?.event else { return #expect(Bool(false)) }
        let images = TerminalChatTimeline.entries(from: records).flatMap(\.images)
        #expect(images.count == 3)
        let service = TerminalChatImageService(
            cacheDirectory: home.url.appendingPathComponent("cache"), attachmentsDirectory: home.url.appendingPathComponent("attachments")
        )
        let files = await [service.file(for: images[0]), service.file(for: images[1]), service.file(for: images[2])]
        #expect(try files.map { try $0.map { try Data(contentsOf: $0) } } == [pixels[0], pixels[1], Data([7, 8])])
    }
}
