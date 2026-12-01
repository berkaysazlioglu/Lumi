import Foundation

/// ⌃Tab terminal değiştiricisinin (karar 161) tuş → niyet eşlemesi. AppKit
/// monitörü olayı buradan geçirir; eşleme saf olduğu için test edilebilir.
///
/// - ⌃Tab / ⌃⇧Tab: değiştiriciyi başlatır ya da seçimi ileri / geri taşır.
/// - Değiştirici açıkken: ←/↑ geri, →/↓ ileri, Return seçer, Esc vazgeçer;
///   diğer tuşlar yutulur ki altta kalan terminale yazılmasın.
/// - ⌃ bırakılınca seçili terminale geçilir.
public enum TerminalSwitcherInput: Equatable, Sendable {
    case cycle(reverse: Bool)
    case move(Int)
    case commit
    case cancel
    case swallow

    public enum KeyCode {
        public static let tab: UInt16 = 48
        public static let returnKey: UInt16 = 36
        public static let keypadEnter: UInt16 = 76
        public static let escape: UInt16 = 53
        public static let left: UInt16 = 123
        public static let right: UInt16 = 124
        public static let down: UInt16 = 125
        public static let up: UInt16 = 126
    }

    public struct Modifiers: Equatable, Sendable {
        public var control: Bool
        public var shift: Bool
        public var command: Bool
        public var option: Bool

        public init(control: Bool = false, shift: Bool = false, command: Bool = false, option: Bool = false) {
            self.control = control
            self.shift = shift
            self.command = command
            self.option = option
        }
    }

    /// `nil` → olay değiştiriciyi ilgilendirmiyor, olduğu gibi geçer.
    public static func keyDown(keyCode: UInt16, modifiers: Modifiers, isActive: Bool) -> TerminalSwitcherInput? {
        if keyCode == KeyCode.tab, modifiers.control, !modifiers.command, !modifiers.option {
            return .cycle(reverse: modifiers.shift)
        }
        guard isActive else { return nil }
        switch keyCode {
        case KeyCode.escape: return .cancel
        case KeyCode.returnKey, KeyCode.keypadEnter: return .commit
        case KeyCode.left, KeyCode.up: return .move(-1)
        case KeyCode.right, KeyCode.down: return .move(1)
        default: return .swallow
        }
    }

    /// Değiştirici açıkken ⌃'nin bırakılması seçimi onaylar.
    public static func modifiersChanged(_ modifiers: Modifiers, isActive: Bool) -> TerminalSwitcherInput? {
        isActive && !modifiers.control ? .commit : nil
    }
}
