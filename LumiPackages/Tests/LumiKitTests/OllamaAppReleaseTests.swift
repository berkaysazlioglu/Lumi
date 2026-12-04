import Foundation
@testable import LumiKit
import XCTest

/// Karar 184: yalnız doğrulanabilir paket kabul edilir — `github.com` HTTPS
/// adresi ve GitHub'ın `sha256:` özeti.
final class OllamaAppReleaseTests: XCTestCase {
    private static let hash = String(repeating: "ab", count: 32)

    private func json(name: String = "Ollama-darwin.zip", url: String = "https://github.com/ollama/ollama/releases/download/v0.40.21/Ollama-darwin.zip",
                      digest: String? = "sha256:\(hash)") -> Data {
        var asset: [String: Any] = ["name": name, "size": 234_230_189, "browser_download_url": url]
        if let digest { asset["digest"] = digest }
        let others: [String: Any] = ["name": "Ollama.dmg", "browser_download_url": "https://github.com/a.dmg"]
        return try! JSONSerialization.data(withJSONObject: ["tag_name": "v0.40.21", "assets": [others, asset]])
    }

    func testParsesThePackage() throws {
        let release = try XCTUnwrap(OllamaAppRelease.parse(json()))
        XCTAssertEqual(release.version, "v0.40.21")
        XCTAssertEqual(release.sizeBytes, 234_230_189)
        XCTAssertEqual(release.sha256, Self.hash)
        XCTAssertEqual(release.downloadURL.lastPathComponent, "Ollama-darwin.zip")
    }

    func testRefusesWhatCannotBeVerified() {
        XCTAssertNil(OllamaAppRelease.parse(json(digest: nil)), "özet yok")
        XCTAssertNil(OllamaAppRelease.parse(json(digest: "sha512:\(Self.hash)")), "başka özet türü")
        XCTAssertNil(OllamaAppRelease.parse(json(digest: "sha256:xyz")), "bozuk özet")
        XCTAssertNil(OllamaAppRelease.parse(json(url: "http://github.com/x.zip")), "HTTPS değil")
        XCTAssertNil(OllamaAppRelease.parse(json(url: "https://example.com/Ollama-darwin.zip")), "github.com değil")
        XCTAssertNil(OllamaAppRelease.parse(json(name: "Ollama-linux.tgz")), "macOS paketi yok")
    }

    func testInstallProgressFractionOnlyWhileDownloading() {
        XCTAssertEqual(OllamaInstallProgress(stage: .downloading, completedBytes: 5, totalBytes: 10).fraction, 0.5)
        XCTAssertNil(OllamaInstallProgress(stage: .verifying, completedBytes: 10, totalBytes: 10).fraction)
        XCTAssertNil(OllamaInstallProgress(stage: .downloading).fraction)
    }
}
