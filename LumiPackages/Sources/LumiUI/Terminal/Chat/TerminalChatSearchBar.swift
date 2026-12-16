import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Chat görünümünün arama çubuğu (karar 154) — terminal aramasıyla (karar
/// 144) aynı çerçeve ve tuşlar: yazdıkça arar, Enter sonraki, ⇧Enter önceki,
/// Esc kapatır. Eşleşme birimi balondur; metin içi tüm geçişler vurgulanır.
struct TerminalChatSearchBar: View {
    let terminalID: TerminalID
    let search: TerminalChatStore.Search
    let store: TerminalChatStore

    @FocusState private var isFieldFocused: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            field
            SearchOptionToggle(
                glyph: "Aa",
                help: "Case sensitive",
                isOn: Binding(
                    get: { search.query.isCaseSensitive },
                    set: { _ in store.toggleSearchCaseSensitive(terminalID) }
                ),
                activeColor: Theme.Chat.accent
            )
            Text(search.statusText)
                .font(Theme.Typography.mono(.caption))
                .monospacedDigit()
                .foregroundStyle(Theme.Chat.textMuted)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Theme.Spacing.xxs)
                .accessibilityLabel("Search results: \(search.statusText)")
            SearchBarSeparator()
            IconButton(systemName: "chevron.up", label: "Previous match", size: .caption) {
                store.previousMatch(terminalID)
            }
            IconButton(systemName: "chevron.down", label: "Next match", size: .caption) {
                store.nextMatch(terminalID)
            }
            SearchBarSeparator()
            IconButton(systemName: "xmark", label: "Close", size: .caption) {
                store.closeSearch(terminalID)
            }
        }
        .searchBarChrome(.chat)
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
        .onAppear(perform: focusFieldIfRequested)
        .onChange(of: search.focusRequest) { focusFieldIfRequested() }
    }

    private var field: some View {
        TextField("Search chat...", text: Binding(
            get: { search.query.text },
            set: { store.setSearchText($0, for: terminalID) }
        ))
        .textFieldStyle(.plain)
        .font(Theme.Typography.ui(.body))
        .foregroundStyle(Theme.Chat.textPrimary)
        .frame(maxWidth: .infinity)
        .focused($isFieldFocused)
        .accessibilityLabel("Search chat")
        .onKeyPress(.return, phases: .down) { press in
            if press.modifiers.contains(.shift) {
                store.previousMatch(terminalID)
            } else {
                store.nextMatch(terminalID)
            }
            return .handled
        }
        .onKeyPress(.escape) {
            store.closeSearch(terminalID)
            return .handled
        }
    }

    /// ⌘F (açıkken de): alan odaklanır ve metni seçilir.
    private func focusFieldIfRequested() {
        guard search.isFocusRequested else { return }
        store.didFocusSearchField(terminalID)
        isFieldFocused = true
        DispatchQueue.main.async {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
            editor.selectAll(nil)
        }
    }
}
