import Foundation
import LumiKit

/// Claude'un `keybindings.json`'ı — yalnız okunur (karar 214). Dosya küçüktür ve
/// gönderimde bir kez okunur; yoksa ya da büyükse Enter geçerlidir.
public struct ClaudeKeybindingsFile: ClaudeSubmitKeyReading {
    private static let fileName = "keybindings.json"
    private static let sizeLimit = 256 * 1024
    private let defaultDirectory: String

    public init(defaultDirectory: String = ClaudeConfigDirectoryEnvironment.userConfigDirectory(in: ProcessInfo.processInfo.environment)
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").path) {
        self.defaultDirectory = defaultDirectory
    }

    public func submitSequence(configDirectory: String?) async -> String {
        let file = URL(fileURLWithPath: configDirectory ?? defaultDirectory).appendingPathComponent(Self.fileName)
        guard let data = try? Data(contentsOf: file), data.count <= Self.sizeLimit else { return ClaudeSubmitKey.enter }
        return ClaudeSubmitKey.sequence(keybindings: data)
    }
}
