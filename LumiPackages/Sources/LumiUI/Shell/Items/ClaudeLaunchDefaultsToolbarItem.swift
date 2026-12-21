import LumiKit
import SwiftUI

/// Yeni Claude terminallerinin varsayılan modeli ve effort'u (karar 208).
///
/// Üretim bölgesinde grid ayarı ile `New <Provider>` arasında, tek çerçevede
/// yan yana iki yarı: `[⌘ Opus ⌄ | ◔ High ⌄]`. Seçilmemiş yarı eksenin adını
/// gösterir (`Model` / `Effort`) — o zaman bayrak eklenmez, Claude Code kendi
/// varsayılanıyla açılır. New Claude dropdown'undaki model kısayolları
/// (karar 121) kendi modelini açmaya devam eder. Aynı iki ayar Settings ▸
/// Agent ▸ Claude Models'tadır. Dar pencerede metinler düşer.
public struct ClaudeLaunchDefaultsToolbarItem: View {
    @Shell private var shell
    @Environment(\.toolbarDensity) private var density
    @State private var isModelMenuOpen = false
    @State private var isEffortMenuOpen = false

    public init() {}

    public var body: some View {
        let defaults = shell.settings.current.claudeLaunchDefaults
        HStack(spacing: 0) {
            modelButton(defaults.model)
            Rectangle()
                .fill(Theme.border)
                .frame(width: Theme.Stroke.hairline, height: Theme.Spacing.lg)
                .accessibilityHidden(true)
            effortButton(defaults.effort)
        }
        .toolbarControlOutline()
    }

    private func modelButton(_ model: ClaudeModelAlias?) -> some View {
        Button { isModelMenuOpen.toggle() } label: {
            ToolbarControlLabel(
                icon: "cpu",
                title: model?.displayName ?? "Model",
                showsTitle: density.showsLabels,
                hasChevron: true
            )
        }
        .buttonStyle(ToolbarControlStyle.outlined())
        .help(ClaudeLaunchDefaultsText.modelHelp(model))
        .accessibilityLabel(ClaudeLaunchDefaultsText.modelHelp(model))
        .popover(isPresented: $isModelMenuOpen, arrowEdge: .bottom) {
            PopoverMenu(items: modelItems(model), dismiss: { isModelMenuOpen = false })
        }
    }

    private func effortButton(_ effort: ClaudeEffortLevel?) -> some View {
        Button { isEffortMenuOpen.toggle() } label: {
            ToolbarControlLabel(
                icon: "speedometer",
                title: effort?.displayName ?? "Effort",
                showsTitle: density.showsLabels,
                hasChevron: true
            )
        }
        .buttonStyle(ToolbarControlStyle.outlined())
        .help(ClaudeLaunchDefaultsText.effortHelp(effort))
        .accessibilityLabel(ClaudeLaunchDefaultsText.effortHelp(effort))
        .popover(isPresented: $isEffortMenuOpen, arrowEdge: .bottom) {
            PopoverMenu(items: effortItems(effort), dismiss: { isEffortMenuOpen = false })
        }
    }

    private func modelItems(_ current: ClaudeModelAlias?) -> [PopoverMenu.Item] {
        let options: [ClaudeModelAlias?] = [nil] + ClaudeModelAlias.allCases
        return [.section("Model for new Claude")]
            + options.map { model in
                .toggle(model?.displayName ?? ClaudeLaunchDefaultsText.unsetTitle, isOn: model == current) {
                    shell.settings.setClaudeDefaultModel(model)
                    isModelMenuOpen = false
                }
            }
            + [.divider, .note(ClaudeLaunchDefaultsText.modelNote)]
    }

    private func effortItems(_ current: ClaudeEffortLevel?) -> [PopoverMenu.Item] {
        let options: [ClaudeEffortLevel?] = [nil] + ClaudeEffortLevel.allCases
        return [.section("Effort for new Claude")]
            + options.map { effort in
                .toggle(effort?.displayName ?? ClaudeLaunchDefaultsText.unsetTitle, isOn: effort == current) {
                    shell.settings.setClaudeDefaultEffort(effort)
                    isEffortMenuOpen = false
                }
            }
            + [.divider, .note(ClaudeLaunchDefaultsText.effortNote)]
    }
}

/// Top bar ve Settings'in ortak metinleri (karar 208).
enum ClaudeLaunchDefaultsText {
    /// Seçilmemiş değerin satır adı: bayrak eklenmez.
    static let unsetTitle = "Claude Code Default"

    static let modelNote = "Applies to new Claude terminals. New Claude ▸ Fable, Opus… still opens that model."
    static let effortNote = "Applies to new Claude terminals, model shortcuts included."

    static func modelHelp(_ model: ClaudeModelAlias?) -> String {
        "Model for new Claude terminals: \(model?.displayName ?? unsetTitle)"
    }

    static func effortHelp(_ effort: ClaudeEffortLevel?) -> String {
        "Effort for new Claude terminals: \(effort?.displayName ?? unsetTitle)"
    }
}
