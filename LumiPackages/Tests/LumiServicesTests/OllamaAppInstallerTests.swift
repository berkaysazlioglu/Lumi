import CryptoKit
import Foundation
import LumiKit
@testable import LumiServices
import LumiTestSupport
import XCTest

/// Karar 184: Ollama.app kurulumu — paket GitHub'ın özetiyle eşleşmeli, açılan
/// uygulama Ollama'nın bundle kimliğini ve Developer ID takımını taşımalı; biri
/// tutmazsa hiçbir şey kurulmaz, var olan uygulamanın üstüne yazılmaz.
/// Ağa ve gerçek `/Applications`'a dokunmaz.
final class OllamaAppInstallerTests: XCTestCase {
    private static let package = Data("ollama-package".utf8)

    private var root: URL!
    private var applications: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ollama-installer-\(UUID().uuidString)")
        applications = root.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeInstaller(
        digest: String = OllamaAppInstallerTests.sha256(OllamaAppInstallerTests.package),
        bundleID: String = OllamaAppIdentity.bundleIdentifier,
        signedBy team: String? = OllamaAppIdentity.developerTeam,
        destinations: [String]? = nil
    ) -> (OllamaAppInstaller, StubDownloader) {
        let transport = FakeHTTPTransport()
        transport.respond("GET", "/repos/ollama/ollama/releases/latest", status: 200, json: [
            "tag_name": "v0.40.21",
            "assets": [[
                "name": "Ollama-darwin.zip",
                "size": Self.package.count,
                "digest": "sha256:\(digest)",
                "browser_download_url": "https://github.com/ollama/ollama/releases/download/v0.40.21/Ollama-darwin.zip",
            ]],
        ])
        let downloader = StubDownloader(payload: Self.package)
        let installer = OllamaAppInstaller(
            transport: transport,
            downloader: downloader,
            runner: UnpackingRunner(bundleID: bundleID),
            signatures: StubSignatures(team: team),
            stagingRoot: root.appendingPathComponent("staging"),
            destinations: destinations ?? [applications.path]
        )
        return (installer, downloader)
    }

    func testInstallsTheVerifiedAppAndCleansUp() async throws {
        let (installer, downloader) = makeInstaller()
        let stages = StageLog()

        let installation = try await installer.install { stages.append($0.stage) }

        XCTAssertEqual(installation, .app(applications.appendingPathComponent("Ollama.app").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installation.path + "/Contents/Info.plist"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("staging").path))
        XCTAssertEqual(downloader.urls.map(\.host), ["github.com"])
        XCTAssertEqual(stages.unique, [.preparing, .downloading, .verifying, .installing])
    }

    func testChecksumMismatchInstallsNothing() async {
        let (installer, _) = makeInstaller(digest: String(repeating: "0", count: 64))
        await assertFails(installer, mentioning: "checksum")
    }

    func testAnAppSignedBySomeoneElseInstallsNothing() async {
        let (installer, _) = makeInstaller(signedBy: "ABCDE12345")
        await assertFails(installer, mentioning: "signed")
    }

    func testAnAppWithAnotherBundleIdentifierInstallsNothing() async {
        let (installer, _) = makeInstaller(bundleID: "com.example.fake")
        await assertFails(installer, mentioning: "signed")
    }

    func testAnExistingAppIsNeverOverwrittenAndNothingIsDownloaded() async throws {
        let existing = applications.appendingPathComponent("Ollama.app")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        let (installer, downloader) = makeInstaller()

        await assertFails(installer, mentioning: "already exists", expectInstalled: true)
        XCTAssertTrue(downloader.urls.isEmpty, "hedef doluysa indirme başlamaz")
    }

    func testFallsBackToTheNextWritableDestination() async throws {
        let readOnly = root.appendingPathComponent("ReadOnly")
        try FileManager.default.createDirectory(at: readOnly, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.path) }
        let (installer, _) = makeInstaller(destinations: [readOnly.path, applications.path])

        let installation = try await installer.install { _ in }

        XCTAssertEqual(installation.path, applications.appendingPathComponent("Ollama.app").path)
    }

    func testReleaseWithoutAVerifiablePackageIsRefused() async {
        let transport = FakeHTTPTransport()
        transport.respond("GET", "/repos/ollama/ollama/releases/latest", status: 200, json: [
            "tag_name": "v0.40.21",
            "assets": [["name": "Ollama-darwin.zip", "browser_download_url": "https://github.com/x.zip"]],
        ])
        let installer = OllamaAppInstaller(
            transport: transport, downloader: StubDownloader(payload: Self.package),
            runner: UnpackingRunner(bundleID: OllamaAppIdentity.bundleIdentifier),
            signatures: StubSignatures(team: OllamaAppIdentity.developerTeam),
            stagingRoot: root.appendingPathComponent("staging"), destinations: [applications.path]
        )
        await assertFails(installer, mentioning: "verifiable")
    }

    // MARK: - Yardımcılar

    private func assertFails(
        _ installer: OllamaAppInstaller, mentioning text: String, expectInstalled: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await installer.install { _ in }
            XCTFail("hata bekleniyordu", file: file, line: line)
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(text), error.localizedDescription, file: file, line: line)
        }
        let app = applications.appendingPathComponent("Ollama.app").path
        XCTAssertEqual(FileManager.default.fileExists(atPath: app), expectInstalled, file: file, line: line)
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// İndirmeyi diske yazılmış sabit içerikle taklit eder.
private final class StubDownloader: FileDownloading, @unchecked Sendable {
    private let payload: Data
    private let lock = NSLock()
    private var recorded: [URL] = []

    init(payload: Data) { self.payload = payload }

    var urls: [URL] { lock.withLock { recorded } }

    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        lock.withLock { recorded.append(url) }
        try payload.write(to: destination)
        progress(Int64(payload.count), Int64(payload.count))
    }
}

/// `ditto -x -k <zip> <dir>` çağrısında `<dir>/Ollama.app`'i Info.plist'iyle oluşturur.
private struct UnpackingRunner: ProcessRunning {
    let bundleID: String

    func run(
        _ executable: String, arguments: [String], currentDirectory: String?, standardInput: Data?, timeout: TimeInterval
    ) async -> ProcessOutput? {
        guard executable == "/usr/bin/ditto", let directory = arguments.last else {
            return ProcessOutput(exitCode: 1, stdout: "", stderr: "unexpected \(executable)")
        }
        let contents = URL(fileURLWithPath: directory).appendingPathComponent("Ollama.app/Contents")
        try? FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        (["CFBundleIdentifier": bundleID] as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"), atomically: true)
        return ProcessOutput(exitCode: 0, stdout: "", stderr: "")
    }

    func runRaw(
        _ executable: String, arguments: [String], currentDirectory: String?, standardInput: Data?, timeout: TimeInterval
    ) async -> RawProcessOutput? { nil }
}

private struct StubSignatures: CodeSignatureVerifying {
    let team: String?
    func runningDeveloperIDTeam() -> String? { nil }
    func isSignedByDeveloperID(_ appURL: URL, team: String) -> Bool { team == self.team }
}

private final class StageLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stages: [OllamaInstallProgress.Stage] = []

    func append(_ stage: OllamaInstallProgress.Stage) { lock.withLock { stages.append(stage) } }

    /// Art arda tekrarlar (indirme ilerlemesi) tek sayılır.
    var unique: [OllamaInstallProgress.Stage] {
        lock.withLock { stages.reduce(into: []) { if $0.last != $1 { $0.append($1) } } }
    }
}
