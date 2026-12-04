import Foundation
import LumiKit
@testable import LumiServices
import LumiTestSupport
import XCTest

/// Karar 184: Lumi var olan Ollama'yı kullanır — standart yoldaki uygulama,
/// başka yere taşınmış uygulama, yalnız CLI — ve geçici kopyaları saymaz.
final class OllamaInstallationLocatorTests: XCTestCase {
    private func locator(
        existing: Set<String>,
        registered: [String] = [],
        cli: String? = nil,
        symlinks: [String: String] = [:]
    ) -> OllamaInstallationLocator {
        OllamaInstallationLocator(
            appPaths: ["/Applications/Ollama.app", "/Users/me/Applications/Ollama.app"],
            registeredApps: { registered },
            binaryLocator: FakeBinaryLocator(paths: cli.map { ["ollama": $0] } ?? [:]),
            fileExists: { existing.contains($0) },
            resolveSymlinks: { symlinks[$0] ?? $0 }
        )
    }

    func testStandardAppWinsOverTheCLI() async {
        let found = await locator(existing: ["/Users/me/Applications/Ollama.app"], cli: "/opt/homebrew/bin/ollama").locate()
        XCTAssertEqual(found, .app("/Users/me/Applications/Ollama.app"))
    }

    func testAppMovedElsewhereIsFoundThroughLaunchServicesButNotFromTrashOrADiskImage() async {
        let registered = ["/Users/me/.Trash/Ollama.app", "/Volumes/Ollama/Ollama.app", "/Users/me/Tools/Ollama.app"]
        let found = await locator(existing: Set(registered), registered: registered).locate()
        XCTAssertEqual(found, .app("/Users/me/Tools/Ollama.app"))

        let onlyTemporary = await locator(existing: Set(registered.prefix(2)), registered: Array(registered.prefix(2))).locate()
        XCTAssertNil(onlyTemporary)
    }

    func testHomebrewCLIIsUsedWhenThereIsNoApp() async {
        let found = await locator(existing: [], cli: "/opt/homebrew/bin/ollama").locate()
        XCTAssertEqual(found, .cli("/opt/homebrew/bin/ollama"))
    }

    func testCLILinkIntoAnAppBundleCountsAsThatApp() async {
        let found = await locator(
            existing: [],
            cli: "/usr/local/bin/ollama",
            symlinks: ["/usr/local/bin/ollama": "/Users/me/Tools/Ollama.app/Contents/Resources/ollama"]
        ).locate()
        XCTAssertEqual(found, .app("/Users/me/Tools/Ollama.app"))
    }

    func testNothingFound() async {
        let found = await locator(existing: []).locate()
        XCTAssertNil(found)
    }

    func testEnclosingApp() {
        XCTAssertEqual(OllamaInstallationLocator.enclosingApp(of: "/Applications/Ollama.app/Contents/Resources/ollama"),
                       "/Applications/Ollama.app")
        XCTAssertNil(OllamaInstallationLocator.enclosingApp(of: "/opt/homebrew/Cellar/ollama/0.40.0/bin/ollama"))
    }
}
