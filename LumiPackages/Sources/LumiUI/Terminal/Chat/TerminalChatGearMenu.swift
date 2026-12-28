import LumiKit
import LumiState
import SwiftUI

/// Kart header'ındaki `Chat settings` (karar 214): sohbetin yazı boyu ve sütun
/// genişliği. Menü açık kalır ki etkisi görülerek ayarlansın.
struct TerminalChatGearButton: View {
    @Shell private var shell
    @State private var isOpen = false

    var body: some View {
        IconButton(systemName: "gearshape", label: "Chat settings", size: .caption) { isOpen.toggle() }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                PopoverMenu(items: TerminalChatGearMenu.items(shell.terminalChat.preferences) {
                    shell.settings.updateChat($0)
                })
                .environment(\.popoverMenuStyle, .chat)
            }
    }
}

enum TerminalChatGearMenu {
    typealias Change = @Sendable (inout TerminalChatPreferences) -> Void

    /// `apply` yalnız değişen alanı yazar: menü açıkken Settings'te yapılan
    /// başka bir değişiklik ezilmez.
    static func items(_ preferences: TerminalChatPreferences, apply: @escaping (@escaping Change) -> Void) -> [PopoverMenu.Item] {
        let sizes = TerminalChatPreferences.textSizeRange
        let size = preferences.textSize
        let normal = TerminalChatPreferences().textSize
        return [
            .section("Text size \(size) px"),
            .action("Increase font size", icon: "plus", isEnabled: size < sizes.upperBound) {
                apply { $0.textSize = min($0.textSize + 1, sizes.upperBound) }
            },
            .action("Decrease font size", icon: "minus", isEnabled: size > sizes.lowerBound) {
                apply { $0.textSize = max($0.textSize - 1, sizes.lowerBound) }
            },
            .action("Reset", icon: "arrow.counterclockwise", isEnabled: size != normal) {
                apply { $0.textSize = normal }
            },
            .divider,
            .section("Width"),
        ] + TerminalChatPreferences.Width.allCases.map { width in
            .toggle(width.rawValue.capitalized, isOn: preferences.width == width) { apply { $0.width = width } }
        }
    }
}
