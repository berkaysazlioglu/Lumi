import Foundation
import LumiKit
import XCTest
@testable import LumiState

/// Karar 214: cevaptaki yol yalnız diskte duruyorsa link olur.
@MainActor
final class TerminalChatPathLinksTests: XCTestCase {
    func testOnlyExistingPathsBecomeLinksAndAreRemembered() async throws {
        let links = TerminalChatPathLinks { $0 == "/repo/src/a.ts" }
        let candidates = ["src/a.ts:42", "src/b.ts"]
        XCTAssertEqual(links.known(candidates, in: "/repo"), [:])

        let found = await links.resolve(candidates, in: "/repo")
        XCTAssertEqual(Array(found.keys), ["src/a.ts:42"])
        XCTAssertEqual(
            TerminalChatLinkTarget.resolve(try XCTUnwrap(found["src/a.ts:42"]), workingDirectory: "/repo"), .file("/repo/src/a.ts")
        )
        XCTAssertEqual(links.known(candidates, in: "/repo"), found, "satır yeniden kurulunca diske bakılmaz")
        XCTAssertEqual(links.known(candidates, in: "/other"), [:], "yol dizine göredir")
    }
}
