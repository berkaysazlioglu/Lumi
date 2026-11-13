import Foundation

/// Araçların bir terminalde basabildiği tek tuşlar (karar 155): ajanın izin /
/// soru menüsünü cevaplamak (`1`–`3`, oklar, Enter) ve turn'ü kesmek (Esc, ⌃C)
/// için. Metin yazmak `send_to_terminal`'ın işidir.
public enum TerminalKey: String, CaseIterable, Sendable {
    case esc
    case enter
    case one = "1"
    case two = "2"
    case three = "3"
    case up
    case down
    case tab
    case ctrlC = "ctrl_c"

    /// PTY'ye yazılan bayt dizisi.
    public var sequence: String {
        switch self {
        case .esc: "\u{1B}"
        case .enter: "\r"
        case .one, .two, .three: rawValue
        case .up: "\u{1B}[A"
        case .down: "\u{1B}[B"
        case .tab: "\t"
        case .ctrlC: "\u{03}"
        }
    }

    /// JSON Schema `enum` gövdesi.
    static var schemaEnum: String {
        "[" + allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",") + "]"
    }

    static let argument = #""key":{"type":"string","enum":"# + schemaEnum + #","description":"esc interrupts an agent's turn or dismisses its prompt; 1/2/3, up/down and enter answer a permission or question menu; ctrl_c stops a shell command."}"#
}
