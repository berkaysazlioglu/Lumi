import Foundation

/// Composer'da ↩'in anlamı (karar 214) — saf. "Send messages with" ayarı hangi
/// birleşimin gönderdiğini söyler; diğerleri yeni satır açar.
public enum TerminalChatReturnAction: Sendable, Equatable {
    case send
    /// Kuyruk ayarının tersi: sıraya koy ↔ yönlendir; kutu boşsa ilk kart gider.
    case alternate
    /// İlk kuyruk kartını koşan tura yolla; taslağa dokunmaz.
    case steerHead
    case newline
    case ignore
}

public struct TerminalChatReturnKey: Sendable, Equatable {
    public var isCommand: Bool
    public var isShift: Bool
    public var isOption: Bool
    /// Basılı tutulan tuş hiçbir şey göndermez.
    public var isRepeat: Bool

    public init(isCommand: Bool = false, isShift: Bool = false, isOption: Bool = false, isRepeat: Bool = false) {
        self.isCommand = isCommand
        self.isShift = isShift
        self.isOption = isOption
        self.isRepeat = isRepeat
    }

    public var isPlain: Bool { !isCommand && !isShift && !isOption }

    public func action(sendingWith shortcut: TerminalChatPreferences.SendShortcut) -> TerminalChatReturnAction {
        let action = resolved(shortcut)
        return isRepeat && action != .newline ? .ignore : action
    }

    private func resolved(_ shortcut: TerminalChatPreferences.SendShortcut) -> TerminalChatReturnAction {
        if isCommand, isShift { return .steerHead }
        switch shortcut {
        case .enter:
            if isCommand { return .alternate }
            return isPlain ? .send : .newline
        case .commandEnter:
            guard isCommand else { return .newline }
            return isOption ? .alternate : .send
        case .shiftEnter:
            if isCommand { return .alternate }
            return isShift && !isOption ? .send : .newline
        }
    }
}
