import Foundation
import LumiKit

/// `TerminalScreenReading` test ikamesi: test ekranı doğrudan yazar.
@MainActor
public final class FakeTerminalScreens: TerminalScreenReading {
    public var lines: [TerminalID: [String]] = [:]
    /// Doluysa her okumada çağrılır — tuşlara tepki veren ekran için.
    public var onRead: ((TerminalID) -> [String])?

    /// Biçimli ekran (karar 214); doluysa `lines` yerine bu okunur.
    public var styled: [TerminalID: TerminalScreen] = [:]
    public var onReadStyled: ((TerminalID) -> TerminalScreen)?

    public nonisolated init() {}

    public func screen(_ id: TerminalID) -> TerminalScreen {
        onReadStyled?(id) ?? styled[id] ?? TerminalScreen(lines: screenLines(id))
    }

    public func screenLines(_ id: TerminalID) -> [String] {
        onRead?(id) ?? lines[id] ?? []
    }

    public func show(_ screen: String, in id: TerminalID) {
        lines[id] = screen.components(separatedBy: "\n")
    }
}
