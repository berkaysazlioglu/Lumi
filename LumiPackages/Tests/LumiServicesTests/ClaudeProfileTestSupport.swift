import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiServices

/// Karar 190 testlerinin geçici dünyası: sahte kullanıcı ev dizini (kendi
/// `~/.claude`'u + `~/.claude.json`'u ile) ve sahte `~/.lumi`. Hiçbir test
/// gerçek home'a, gerçek Keychain'e ya da gerçek `claude`'a dokunmaz.
struct ClaudeProfileSandbox {
    let root: URL
    let userHome: URL
    let paths: LumiPaths

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumi-claude-profiles-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        userHome = root.appendingPathComponent("user")
        paths = LumiPaths(
            mode: .production, homeDirectory: userHome,
            configDirectoryOverride: root.appendingPathComponent("lumi")
        )
        try FileManager.default.createDirectory(
            at: userHome.appendingPathComponent(".claude"), withIntermediateDirectories: true
        )
        try Data(#"{"oauthAccount":{"emailAddress":"me@personal.dev"}}"#.utf8)
            .write(to: userHome.appendingPathComponent(".claude.json"))
    }

    var defaultHome: URL { userHome.appendingPathComponent(".claude") }
    var accountsRoot: URL { paths.claudeAccountsDir }

    var locations: ClaudeProfileLocations {
        ClaudeProfileLocations(root: accountsRoot, userHome: userHome, userConfigDirectory: nil)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    func write(_ text: String, to relativePath: String, in base: URL? = nil) throws {
        let url = (base ?? defaultHome).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func read(_ url: URL) -> String? {
        FileManager.default.contents(atPath: url.path).map { String(decoding: $0, as: UTF8.self) }
    }

    func json(_ url: URL) -> [String: Any]? {
        ClaudeProfileFiles.readObject(url).value
    }

    func isSymlink(_ url: URL) -> Bool {
        ClaudeProfileFiles.isSymbolicLink(url)
    }

    static func credentials(_ token: String, email: String? = nil) -> String {
        guard let email else { return #"{"claudeAiOauth":{"accessToken":"\#(token)","refreshToken":"r-\#(token)"}}"# }
        return #"{"claudeAiOauth":{"accessToken":"\#(token)","refreshToken":"r-\#(token)","email":"\#(email)"}}"#
    }
}
