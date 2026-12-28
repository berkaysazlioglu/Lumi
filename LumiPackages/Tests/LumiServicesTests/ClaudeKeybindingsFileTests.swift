import Foundation
import XCTest
@testable import LumiServices

/// Karar 214: gönderme tuşu terminalin hesap dizininden okunur, dosya yoksa Enter.
final class ClaudeKeybindingsFileTests: XCTestCase {
    func testReadsTheAccountDirectoryAndFallsBackToEnter() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = ClaudeKeybindingsFile(defaultDirectory: "/nonexistent")
        let missing = await file.submitSequence(configDirectory: directory.path)
        XCTAssertEqual(missing, "\r")
        try Data(#"{"bindings":[{"context":"Chat","bindings":{"enter":"chat:newline","cmd+enter":"chat:submit"}}]}"#.utf8)
            .write(to: directory.appendingPathComponent("keybindings.json"))
        let bound = await file.submitSequence(configDirectory: directory.path)
        XCTAssertEqual(bound, "\u{1B}[13;9u")
        let fallback = await file.submitSequence(configDirectory: nil)
        XCTAssertEqual(fallback, "\r")
    }
}
