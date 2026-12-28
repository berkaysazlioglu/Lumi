import Foundation
import LumiKit
import LumiServices
import LumiState
import LumiUI
import SwiftUI

/// Terminal özelliği (refactor 3.3): görünüm ayarlarının canlı uygulanması ve
/// kapanışta PTY temizliği.
///
/// `.system` fazı: hiçbir spawn bu assembly'den önce olamaz — `AppContainer`
/// prelude'ünde `fixProcessPath()` koşar, sonra ilk faz burasıdır.
@MainActor
final class TerminalFeatureAssembly: FeatureAssembly, ShellContributing {
    let bootstrapPhase = BootstrapPhase.system

    /// Serbest terminallerin konumu (karar 108).
    private(set) var looseTerminals: LooseTerminalStore!
    /// Kart içi chat görünümü (karar 154/192); varsayılan görünüm ayarı (karar
    /// 195) buradan beslenir.
    private(set) var terminalChat: TerminalChatStore!
    private var services: (any ServiceRegistry)!
    private var shared: SharedStores!
    /// Chat'in izin / soru kartları (karar 211) hook olaylarından beslenir.
    private var chatHooks: Task<Void, Never>?

    func build(services: any ServiceRegistry, shared: SharedStores) {
        self.services = services
        self.shared = shared
        looseTerminals = LooseTerminalStore(config: services.config, toasts: shared.toasts)
        terminalChat = TerminalChatStore(
            source: services.terminalChatSource,
            terminals: shared.terminals,
            images: services.terminalChatImages,
            screens: services.terminalScreens,
            sideQuestions: services.sideQuestions,
            files: TerminalChatFileIndex(
                isSearchable: { [navigation = shared.navigation] in !navigation.isLooseTerminalPath($0) },
                tree: { [repo = services.repo] in await repo.fileTree(repoPath: $0) }
            ),
            codexCatalog: services.codexChatCatalog,
            submitKeys: ClaudeKeybindingsFile()
        )
        wireCustomViewRemoval(shared)
        // Karar 195: doğan Claude terminali ayar açıksa chat görünümüyle açılır.
        shared.terminals.onSpawned = { [weak terminalChat] meta in
            terminalChat?.terminalSpawned(meta)
        }
        // Karar 214: mesaj kuyruğu tur bitişini görünümden bağımsız izler.
        shared.terminals.onEvent = { [weak terminalChat] event in
            terminalChat?.terminalChanged(event)
        }
        // Karar 214: chat'in kapladığı terminal çizilmez, ayrıştırılmaya devam eder.
        terminalChat.onCoverageChange = { [weak viewProvider = services.viewProvider] id, isCovered in
            viewProvider?.setCovered(isCovered, for: id)
        }
        let viewProvider = services.viewProvider
        viewProvider.onCoveredFocusRequest = { [weak terminalChat] id in terminalChat?.takeKeyboard(id) }
    }

    /// Karar 135: boş kalan view silinince yerleşim kayıtları düşer; açık
    /// olan view'ın route'u All Terminals'a döner.
    private func wireCustomViewRemoval(_ shared: SharedStores) {
        shared.terminals.onCustomViewsRemoved = { [weak shared] ids in
            guard let shared else { return }
            shared.layout.forgetCustomViews(ids)
            if let view = shared.navigation.activeRoute.terminalScope?.customViewID, ids.contains(view) {
                shared.navigation.setRoute(.content(.allTerminals))
            }
        }
    }

    /// Faz 6.6: orta alanın terminals route'u BU assembly'nin katkısıdır.
    /// Karar 55: Sessions panel öğesi kaldırıldı — canlı ajanlar Projects
    /// panelinde checkout başına listeleniyor.
    func registerShellItems(into registries: ShellRegistries) {
        // Sol panelin üst bölümü: All Terminals / Custom View'lar / Remote
        // satırları. Kimlik `tasks` kalır — `ui-state` `panelLayout`'u bu
        // anahtarla yazılıdır (karar 9); Tasks satırı karar 198'de kalktı.
        // Projects'ten önce kaydedilir (yerleşimsiz kayıt sırası korunur).
        registries.panels.register(PanelItemDescriptor(
            id: .tasks,
            title: "Navigation",
            icon: "sidebar.left",
            defaultSlot: .left,
            sizing: .fit,
            makeView: { AnyView(TasksPanelItem()) }
        ))
        registries.routes.register(ContentRouteDescriptor(
            id: .terminals,
            title: "Terminals",
            icon: "terminal",
            makeView: { repoPath in AnyView(TerminalsRouteView(repoPath: repoPath)) }
        ))
        // Karar 103: tüm projelerin terminalleri — aynı görünüm, `.all` kapsamı.
        registries.routes.register(ContentRouteDescriptor(
            id: .allTerminals,
            title: AllTerminalsRoute.title,
            icon: AllTerminalsRoute.icon,
            makeView: { _ in AnyView(TerminalsRouteView(scope: .all)) }
        ))
        // Karar 135: her Custom View kendi route'udur (`customView:<id>`);
        // registry önekli id'leri bu aile descriptor'ına çözer.
        registries.routes.register(ContentRouteDescriptor(
            id: .customViewFamily,
            title: "View",
            icon: CustomViewRoute.icon,
            makeView: { _ in AnyView(CustomViewRouteView()) }
        ))
        // Dar pencerede kontroller için yer açar; sol panel route'u vurgular.
        registries.toolbar.register(.routeTitle(
            for: .allTerminals, title: AllTerminalsRoute.title, icon: AllTerminalsRoute.icon,
            dropsWhenNarrow: true
        ))
        // Karar 135: Custom View route'unun başlığı view'ın adıdır.
        registries.toolbar.register(ToolbarItemDescriptor(
            id: ToolbarItemID("route.customView"),
            region: .center,
            order: ShellToolbarItems.Order.routeTitle,
            isVisible: { $0.activeCustomViewName != nil },
            dropsWhenNarrow: true,
            makeView: { AnyView(CustomViewTitleToolbarItem()) }
        ))
        // Üretim bölgesi (Faz 6.4): grid ayarı, Edit ve birincil CTA her
        // terminal yüzeyinde (repo ya da All Terminals — CTA orada serbest
        // terminal açar, karar 108). Repo-dışı bir route'ta (Remote)
        // veya hiç tab yokken hepsi bar'dan düşer.
        registries.toolbar.register(ToolbarItemDescriptor(
            id: .gridSettings,
            region: .center,
            order: ShellToolbarItems.Order.gridSettings,
            isVisible: { $0.activeTerminalScope != nil },
            makeView: { AnyView(GridSettingsToolbarItem()) }
        ))
        registries.toolbar.register(ToolbarItemDescriptor(
            id: .arrangeTerminals,
            region: .center,
            order: ShellToolbarItems.Order.arrangeTerminals,
            isVisible: { $0.activeTerminalScope != nil },
            makeView: { AnyView(ArrangeTerminalsToolbarItem()) }
        ))
        // Karar 208: yeni Claude terminallerinin varsayılan model / effort'u —
        // grid ayarı ile birincil CTA arasında, CTA'nın açacağını belirler.
        registries.toolbar.register(ToolbarItemDescriptor(
            id: .claudeLaunchDefaults,
            region: .center,
            order: ShellToolbarItems.Order.claudeLaunchDefaults,
            isVisible: { $0.activeTerminalScope != nil },
            makeView: { AnyView(ClaudeLaunchDefaultsToolbarItem()) }
        ))
        registries.toolbar.register(ToolbarItemDescriptor(
            id: .newTerminal,
            region: .center,
            order: ShellToolbarItems.Order.newTerminal,
            isVisible: { $0.activeTerminalScope != nil },
            makeView: { AnyView(NewTerminalToolbarItem()) }
        ))
    }

    func start() async {
        let config = await services.config.config()
        looseTerminals.load(recent: await services.config.uiState().recentLooseLocations)
        applyAppearance(config)
        shared.terminals.applyAutoMinimize(config.autoMinimizeOnSend)
        terminalChat.applyOpensByDefault(config.claudeChatViewByDefault)
        applyChatPreferences(config.chat)
        services.terminal.setClaudeLaunchDefaults(config.claudeLaunchDefaults)
        startChatHooks()
    }

    private func startChatHooks() {
        guard chatHooks == nil else { return }
        let stream = services.agentHooks.events()
        chatHooks = Task { @MainActor [weak terminalChat] in
            for await event in stream {
                terminalChat?.noteHook(event)
                terminalChat?.noteQueueHook(event)
            }
        }
    }

    /// Karar 214: görünüm token'ları önce, sohbetler sonra — satırlar yeni
    /// ölçülerle çizilir.
    private func applyChatPreferences(_ preferences: TerminalChatPreferences) {
        Theme.Chat.apply(preferences)
        terminalChat.applyPreferences(preferences)
    }

    /// Font/cursor callback dansı (eski `ConfigSideEffectCoordinator` +
    /// `AppContainer.rebuildFont` ikilisi) burada tek bloğa indi: yeni değer
    /// zaten elimizde, taze config'i yeniden okumaya gerek yok.
    func configDidChange(old: AppConfig, new: AppConfig) {
        // Aile ve boyut TEK NSFont'a birlikte çözülür — hangisi değişirse değişsin
        // font yeniden kurulur.
        if old.terminalFontFamily != new.terminalFontFamily
            || old.terminalFontSize != new.terminalFontSize
            || old.terminalFontLigatures != new.terminalFontLigatures {
            applyFont(new)
        }
        if old.terminalCursorStyle != new.terminalCursorStyle
            || old.terminalCursorBlink != new.terminalCursorBlink {
            applyCursor(new)
        }
        // Karar 57
        if old.terminalLinkActionsEnabled != new.terminalLinkActionsEnabled {
            services.terminal.applyLinkActions(enabled: new.terminalLinkActionsEnabled)
        }
        // Karar 197
        if old.terminalScrollSpeed != new.terminalScrollSpeed {
            services.terminal.applyScrollSpeed(new.terminalScrollSpeed)
        }
        // Karar 24
        if old.autoMinimizeOnSend != new.autoMinimizeOnSend {
            shared.terminals.applyAutoMinimize(new.autoMinimizeOnSend)
        }
        // Karar 195
        if old.claudeChatViewByDefault != new.claudeChatViewByDefault {
            terminalChat.applyOpensByDefault(new.claudeChatViewByDefault)
        }
        // Karar 214
        if old.chat != new.chat { applyChatPreferences(new.chat) }
        // Karar 208
        if old.claudeLaunchDefaults != new.claudeLaunchDefaults {
            services.terminal.setClaudeLaunchDefaults(new.claudeLaunchDefaults)
        }
    }

    func shutdown() async {
        chatHooks?.cancel()
        services.terminal.killAll()
        // Global NSEvent monitörleri (klavye/odak) bırakılır — sızıntı önlemi.
        services.terminal.shutdown()
    }

    // MARK: - Görünüm

    private func applyAppearance(_ config: AppConfig) {
        applyFont(config)
        applyCursor(config)
        services.terminal.applyLinkActions(enabled: config.terminalLinkActionsEnabled)
        services.terminal.applyScrollSpeed(config.terminalScrollSpeed)
    }

    /// Karar 61: kullanıcının font boyutu ayarı arayüz ölçeğiyle ÇARPILIR —
    /// SwiftTerm SwiftUI token'larını kullanmadığı için ölçek ona ayrıca iner.
    private func applyFont(_ config: AppConfig) {
        let font = LumiFonts.terminal(
            family: config.terminalFontFamily,
            size: Theme.scaled(CGFloat(config.terminalFontSize)),
            ligatures: config.terminalFontLigatures
        )
        services.terminal.applyFont(font)
    }

    private func applyCursor(_ config: AppConfig) {
        let shape = TerminalCursorShape.parse(config.terminalCursorStyle)
        services.terminal.applyCursor(shape: shape, blink: config.terminalCursorBlink)
    }
}
