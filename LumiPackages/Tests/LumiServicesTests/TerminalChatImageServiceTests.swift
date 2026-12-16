import Foundation
import ImageIO
import LumiKit
import Testing
import UniformTypeIdentifiers
@testable import LumiServices

/// Karar 192: terminal chat kaynağı + görsel çözücü — geçici dizinlerle.
@Suite struct TerminalChatImageServiceTests {
    static let sessionID = "44444444-4444-4444-4444-444444444444"
    static let repo = "/Users/x/chat-images"

    private struct Fixture {
        let root: URL
        let home: URL
        let service: TerminalChatImageService

        var transcript: URL {
            home.appendingPathComponent(".claude/projects/\(AgentDataRoots.encodedProjectName(TerminalChatImageServiceTests.repo))/\(TerminalChatImageServiceTests.sessionID).jsonl")
        }
    }

    private func makeFixture(lines: [String]) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-chat-img-\(UUID().uuidString)")
        let home = root.appendingPathComponent("home")
        let fixture = Fixture(
            root: root,
            home: home,
            service: TerminalChatImageService(
                cacheDirectory: root.appendingPathComponent("cache"),
                attachmentsDirectory: root.appendingPathComponent("attachments")
            )
        )
        try FileManager.default.createDirectory(at: fixture.transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: fixture.transcript)
        return fixture
    }

    private func records(_ fixture: Fixture) async -> [TerminalTranscriptRecord] {
        let source = TerminalChatTranscriptSource(home: fixture.home, pollInterval: .seconds(60))
        var iterator = source.stream(sessionID: Self.sessionID, repoPath: Self.repo).makeAsyncIterator()
        guard case .snapshot(let records)? = await iterator.next() else { return [] }
        return records
    }

    private static let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03])

    private static func userImageLine(original: String? = nil) -> String {
        let cwd = original.map { #","cwd":"\#($0)""# } ?? ""
        return #"{"type":"user","uuid":"u1","imagePasteIds":[1]\#(cwd),"message":{"content":[{"type":"text","text":"[Image #1] bak"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(payload.base64EncodedString())"}}]}}"#
    }

    @Test func missingOriginalFallsBackToTheTranscriptBase64AndCachesIt() async throws {
        let fixture = try makeFixture(lines: [
            #"{"type":"assistant","uuid":"a0","message":{"content":[{"type":"text","text":"önce"}]}}"#,
            Self.userImageLine(),
        ])
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let all = await records(fixture)
        let image = try #require(TerminalChatTimeline.entries(from: all).last?.images.first)
        #expect(image.location?.line.offset ?? 0 > 0, "ikinci satırın ofseti")

        let file = try #require(await fixture.service.file(for: image))
        #expect(file.path.hasPrefix(fixture.root.appendingPathComponent("cache/\(Self.sessionID)").path))
        #expect(file.pathExtension == "png")
        #expect(try Data(contentsOf: file) == Self.payload)

        // Önbellek kopyası yeniden çözülmeden döner.
        try FileManager.default.removeItem(at: fixture.transcript)
        #expect(await fixture.service.file(for: image) == file)
    }

    @Test func existingOriginalFileWins() async throws {
        let fixture = try makeFixture(lines: [Self.userImageLine()])
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let original = fixture.root.appendingPathComponent("1.png")
        try Data([1, 2, 3]).write(to: original)
        let base = try #require(TerminalChatTimeline.entries(from: await records(fixture)).first?.images.first)
        let image = base.with(candidatePaths: [original.path])
        #expect(await fixture.service.file(for: image) == original)
    }

    @Test func unsafeSessionIDIsNotCached() {
        let service = TerminalChatImageService(cacheDirectory: URL(fileURLWithPath: "/tmp/c"), attachmentsDirectory: URL(fileURLWithPath: "/tmp/a"))
        let image = TerminalChatImage(id: "u1#1")
        #expect(service.cacheFile(for: image, sessionID: "../etc") == nil)
        #expect(service.cacheFile(for: image, sessionID: "abc-1")?.lastPathComponent == "u1_1.png")
    }

    @Test func corruptLocationResolvesToNil() async throws {
        let fixture = try makeFixture(lines: [Self.userImageLine()])
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let line = TranscriptLineLocation(transcriptPath: fixture.transcript.path, sessionID: Self.sessionID, offset: 3, length: 10)
        let image = TerminalChatImage(id: "x#1", location: TranscriptImageLocation(line: line, path: [.key("message")]))
        #expect(await fixture.service.file(for: image) == nil)
    }

    @Test func pastedImageIsWrittenAsPNGIntoTheAttachmentsDirectory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-chat-att-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = TerminalChatImageService(cacheDirectory: root.appendingPathComponent("c"), attachmentsDirectory: root.appendingPathComponent("a"))
        let file = try await service.storeAttachment(try Self.tinyPNG())
        #expect(file.deletingLastPathComponent().path == root.appendingPathComponent("a").path)
        #expect(["png", "jpg"].contains(file.pathExtension))
        await #expect(throws: TerminalChatImageError.unsupportedImage) {
            _ = try await service.storeAttachment(Data([0, 1, 2]))
        }
    }

    private static func tinyPNG() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
