import Foundation
import LumiKit
@testable import LumiServices
import XCTest

/// Karar 177: model kayıtlarının diske yazımı/okunması. Gerçek `~/.claude`'a
/// dokunulmaz — ev dizini temp'e enjekte edilir.
final class CustomModelServiceTests: XCTestCase {
    private var home: URL!
    private let qwen = CustomModelDefinition(name: "Qwen (local)", baseURL: "http://localhost:11434", model: "qwen3.6:35b")

    override func setUp() {
        super.setUp()
        home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lumi-models-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home)
        super.tearDown()
    }

    private var directory: URL { home.appendingPathComponent(".claude/lumi-models") }
    private var legacyFile: URL { home.appendingPathComponent(".claude/deepseek.env") }

    func testEmptyHomeListsNothing() async {
        let models = await CustomModelService(homeDirectory: home).list()

        XCTAssertTrue(models.isEmpty)
    }

    func testSaveWritesAnOwnerOnlyFileNamedAfterTheModel() async throws {
        let service = CustomModelService(homeDirectory: home)

        let saved = try await service.save(qwen, replacing: nil)

        XCTAssertEqual(saved.envFilePath, directory.appendingPathComponent("qwen-local.env").path)
        let attributes = try FileManager.default.attributesOfItem(atPath: saved.envFilePath)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let listed = await service.list()
        XCTAssertEqual(listed, [saved])
    }

    func testSameNameGetsANewFileInsteadOfOverwriting() async throws {
        let service = CustomModelService(homeDirectory: home)

        let first = try await service.save(qwen, replacing: nil)
        let second = try await service.save(qwen, replacing: nil)

        XCTAssertNotEqual(first.envFilePath, second.envFilePath)
        XCTAssertTrue(second.envFilePath.hasSuffix("qwen-local-2.env"))
    }

    func testEditingRewritesTheSameFile() async throws {
        let service = CustomModelService(homeDirectory: home)
        let saved = try await service.save(qwen, replacing: nil)
        var renamed = qwen
        renamed.name = "Qwen 3.6"

        let updated = try await service.save(renamed, replacing: saved.envFilePath)

        XCTAssertEqual(updated.envFilePath, saved.envFilePath)
        let names = await service.list().map(\.name)
        XCTAssertEqual(names, ["Qwen 3.6"])
    }

    /// Karar 54'ün dosyası olduğu yerde okunur, düzenlenir ve silinir.
    func testLegacyDeepSeekFileIsARecordInPlace() async throws {
        try FileManager.default.createDirectory(at: legacyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        export ANTHROPIC_BASE_URL="https://api.deepseek.com/anthropic"
        export ANTHROPIC_AUTH_TOKEN="sk-legacy"
        export ANTHROPIC_MODEL="deepseek-flash[1m]"
        """.write(to: legacyFile, atomically: true, encoding: .utf8)
        let service = CustomModelService(homeDirectory: home)

        let listed = await service.list()
        let legacy = try XCTUnwrap(listed.first)
        XCTAssertEqual(legacy.name, "DeepSeek")
        XCTAssertEqual(legacy.envFilePath, legacyFile.path)
        XCTAssertEqual(legacy.apiKey, "sk-legacy")

        var edited = legacy.definition
        edited.apiKey = "sk-new"
        _ = try await service.save(edited, replacing: legacy.envFilePath)
        let reread = await service.list().first?.apiKey
        XCTAssertEqual(reread, "sk-new")

        try await service.delete(envFilePath: legacy.envFilePath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyFile.path))
    }

    func testInvalidDefinitionNeverReachesDisk() async {
        let service = CustomModelService(homeDirectory: home)
        var broken = qwen
        broken.apiKey = "sk \"$(whoami)\""

        do {
            _ = try await service.save(broken, replacing: nil)
            XCTFail("geçersiz tanım kaydedilmemeli")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testRefusesToTouchFilesOutsideItsLocations() async throws {
        let outside = home.appendingPathComponent("notes.env")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "keep".write(to: outside, atomically: true, encoding: .utf8)
        let service = CustomModelService(homeDirectory: home)

        do {
            try await service.delete(envFilePath: outside.path)
            XCTFail("Lumi'nin dışındaki dosya silinmemeli")
        } catch {}
        do {
            _ = try await service.save(qwen, replacing: directory.appendingPathComponent("../../notes.env").path)
            XCTFail("Lumi'nin dışındaki dosya yazılmamalı")
        } catch {}
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "keep")
    }

    func testUnreadableFilesAreSkipped() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "not an env file".write(to: directory.appendingPathComponent("junk.env"), atomically: true, encoding: .utf8)
        try "ignored".write(to: directory.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
        let service = CustomModelService(homeDirectory: home)
        _ = try await service.save(qwen, replacing: nil)

        let names = await service.list().map(\.name)

        XCTAssertEqual(names, ["Qwen (local)"])
    }
}
