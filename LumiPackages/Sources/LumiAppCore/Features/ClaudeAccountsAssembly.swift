import Foundation
import LumiKit
import LumiState
import LumiUI
import SwiftUI

/// Claude hesapları (karar 190): açılışta karar 56 verisinin tek seferlik
/// geçişini koşturur, seçili hesabın config dizinini terminal servisine
/// verir (sonraki spawn'ların `CLAUDE_CONFIG_DIR`'i) ve profilleri tazeler.
///
/// Listede workspace restore'dan ÖNCE durur: resume edilen terminaller de
/// doğru hesapla doğmalı (Codex hesapları ile aynı gerekçe, karar 80).
/// Kabuk katkısı yalnız silme onayı overlay'idir.
@MainActor
final class ClaudeAccountsAssembly: FeatureAssembly, ShellContributing {
    let bootstrapPhase = BootstrapPhase.ui
    /// Aynı hesabın profilini en fazla bu sıklıkta (spawn tetiklemeli) tazele.
    static let refreshInterval: TimeInterval = 30

    private(set) var claudeAccounts: ClaudeAccountStore!
    private var service: (any ClaudeAccountServicing)!
    private var terminal: (any TerminalSessionControlling)!
    private var spawnWatch: Task<Void, Never>?
    private var lastRefresh: [String: Date] = [:]

    /// Hesap değişince Claude kullanım göstergesi başka bir hesabı gösterir —
    /// store'a enjekte edilen bu kapama onu tazeler.
    private let refreshClaudeUsage: @MainActor () -> Void

    init(refreshClaudeUsage: @escaping @MainActor () -> Void) {
        self.refreshClaudeUsage = refreshClaudeUsage
    }

    func build(services: any ServiceRegistry, shared: SharedStores) {
        service = services.claudeAccounts
        terminal = services.terminal
        claudeAccounts = ClaudeAccountStore(
            service: services.claudeAccounts,
            toasts: shared.toasts,
            onAccountSwitched: refreshClaudeUsage,
            onLaunchDirectoryChanged: { [weak self] directory in
                // Senkron: seçimden hemen sonra açılan terminal de yeni hesabı alır.
                self?.terminal.setClaudeConfigDirectory(directory)
            }
        )
    }

    func registerShellItems(into registries: ShellRegistries) {
        registries.overlays.register(OverlayDescriptor(
            id: .removeClaudeAccountDialog,
            // Settings ▸ Accounts'tan açılır: Settings'in üstünde çizilir.
            layer: .dialog,
            isPresented: { $0.dialogs.removeClaudeAccountDialog != nil },
            makeView: { AnyView(RemoveClaudeAccountDialogOverlay()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .switchTerminalAccountDialog,
            layer: .dialog,
            isPresented: { $0.dialogs.switchTerminalAccountDialog != nil },
            makeView: { AnyView(SwitchTerminalAccountDialogOverlay()) }
        ))
    }

    func start() async {
        await service.prepareAtLaunch()
        await claudeAccounts.load()
        watchSpawns()
        // Varsayılan home'daki değişiklikler (ayarlar, Lumi hook'ları, yeni
        // skill'ler) profillere arka planda iner — açılışı bekletmez.
        let service = service!
        Task.detached(priority: .utility) { await service.refreshProfiles(accountIDs: nil) }
    }

    func shutdown() async {
        spawnWatch?.cancel()
        spawnWatch = nil
    }

    /// Bir hesapla terminal açılınca o hesabın profili (sınırlı sıklıkta)
    /// tazelenir. Spawn hiçbir zaman beklemez: ilk kurulum hesap eklenirken
    /// / geçişte yapıldığı için profil zaten kullanılabilir durumdadır.
    private func watchSpawns() {
        guard spawnWatch == nil else { return }
        let stream = terminal.events()
        spawnWatch = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self, case let .spawned(meta) = event,
                      let account = self.claudeAccounts.account(forConfigDirectory: meta.claudeConfigDir) else { continue }
                self.refreshIfDue(account.id)
            }
        }
    }

    private func refreshIfDue(_ accountID: String) {
        let now = Date()
        if let last = lastRefresh[accountID], now.timeIntervalSince(last) < Self.refreshInterval { return }
        lastRefresh[accountID] = now
        let service = service!
        Task.detached(priority: .utility) { await service.refreshProfiles(accountIDs: [accountID]) }
    }
}
