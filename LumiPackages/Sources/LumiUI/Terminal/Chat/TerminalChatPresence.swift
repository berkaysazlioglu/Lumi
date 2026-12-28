import SwiftUI

/// Okur sohbete bakıyor mu (karar 214): kart ekranda ve pencere etkin. Pencere
/// durumunu yalnız bu boş görünüm okur; pencere öne gelince sohbet çizilmez.
struct TerminalChatPresence: View {
    let isOnscreen: Bool
    /// Bakıyor mu, hangi görünüm.
    let onChange: (Bool, UUID) -> Void

    @Environment(\.controlActiveState) private var windowState
    @State private var watcher = UUID()

    var body: some View {
        Color.clear
            .onChange(of: isOnscreen && windowState != .inactive, initial: true) { _, isWatching in
                onChange(isWatching, watcher)
            }
            .onDisappear { onChange(false, watcher) }
            .accessibilityHidden(true)
    }
}
