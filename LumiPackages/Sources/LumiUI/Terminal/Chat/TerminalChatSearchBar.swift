import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Chat görünümünün arama çubuğu (karar 154, 214): yazdıkça arar, Enter sonraki,
/// ⇧Enter önceki, Esc kapatır. Eşleşme birimi mesajdır; metin içi tüm geçişler
/// vurgulanır.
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
                activeColor: Theme.Chat.textStrong,
                restColor: Theme.Chat.textMuted
            )
            if search.query.needle != nil {
                Text(search.statusText)
                    .font(Theme.Typography.ui(.body))
                    .monospacedDigit()
                    .foregroundStyle(Theme.Chat.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, Theme.Spacing.xs)
                    .accessibilityLabel("Search results: \(search.statusText)")
            }
            divider
            button("chevron.up", "Previous match") { store.previousMatch(terminalID) }
            button("chevron.down", "Next match") { store.nextMatch(terminalID) }
            divider
            button("xmark", "Close") { store.closeSearch(terminalID) }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(maxWidth: Theme.Chat.findBarWidth)
        .chatFloatingSurface(radius: Theme.Chat.floatingRadius)
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
        .padding(.top, Theme.Spacing.md)
        .padding(.horizontal, Theme.Chat.gutter)
        .onAppear(perform: focusFieldIfRequested)
        .onChange(of: search.focusRequest) { focusFieldIfRequested() }
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.Chat.composerBorder)
            .frame(width: Theme.Stroke.hairline, height: Theme.Spacing.xl)
            .accessibilityHidden(true)
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        IconButton(
            systemName: icon, label: label, size: .label, weight: .medium, side: Theme.Chat.controlSide,
            cornerRadius: Theme.Radius.lg, action: action
        )
    }

    private var field: some View {
        TextField("", text: Binding(
            get: { search.query.text },
            set: { store.setSearchText($0, for: terminalID) }
        ))
        .textFieldStyle(.plain)
        .foregroundStyle(Theme.Chat.textStrong)
        .background(alignment: .leading) {
            // Sistem ipucu yazısı pencere görünümüne göre renklenir, chat zeminine göre değil.
            if search.query.text.isEmpty {
                Text("Find in chat").foregroundStyle(Theme.Chat.textMuted).lineLimit(1).accessibilityHidden(true)
            }
        }
        .font(Theme.Typography.ui(.base))
        .frame(maxWidth: .infinity)
        .focused($isFieldFocused)
        .accessibilityLabel("Find in chat")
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
