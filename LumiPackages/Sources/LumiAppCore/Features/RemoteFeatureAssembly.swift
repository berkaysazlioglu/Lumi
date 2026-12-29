import Foundation
import LumiKit
import LumiRemote
import LumiServices
import LumiState
import LumiTerminal
import LumiUI
import SwiftUI

/// Remote (terminal-ayna) özelliği: RemoteService + RemoteStore kurar, config
/// etkinse relay'e bağlanır. bootstrapPhase.config — terminal (system) kurulduktan
/// sonra başlaması yeterli.
///
/// Bağlantı ayrı Task'a alınır (eski AppContainer'ın `Task { await remoteService.start() }`
/// deseni): relay el sıkışması / ulaşılamayan relay bootstrap loop'unu bloke etmez.
@MainActor
final class RemoteFeatureAssembly: FeatureAssembly, ShellContributing {
    let bootstrapPhase = BootstrapPhase.config

    private(set) var remoteStore: RemoteStore!
    /// Mac'ten Mac'e remote'un controller tarafı (docs/design/08).
    private(set) var controllerStore: RemoteControllerStore!
    private var remoteService: RemoteService!
    private var controllerService: RemoteControllerService!
    private var configTask: Task<Void, Never>?
    private var directHubsTask: Task<Void, Never>?
    private var services: (any ServiceRegistry)!
    private weak var shared: SharedStores?
    /// Kota göstergeleri → telefon (karar 128).
    private let usageBridge: RemoteUsageBridge

    init(usage: UsageFeatureAssembly) {
        usageBridge = RemoteUsageBridge(usage: usage)
    }

    func build(services: any ServiceRegistry, shared: SharedStores) {
        self.services = services
        self.shared = shared
        remoteService = RemoteService(
            paths: services.paths,
            terminal: services.terminal,
            repos: services.repo,
            hubSecrets: RemoteHubSecrets(keychain: services.remoteKeychain),
            chatSource: TranscriptChatSource(),
            trust: ClaudeWorkspaceTrust.live(paths: services.paths),
            hookEvents: { services.agentHooks.events() },
            transcriptLocator: TranscriptLocator(),
            chatSessions: services.chatSessions,
            workspaces: services.workspaces,
            config: services.config,
            chatHost: RemoteChatHost.Services(
                screens: services.terminalScreens,
                transcripts: services.terminalChatSource,
                images: services.terminalChatImages,
                sideQuestions: services.sideQuestions,
                codexCatalog: services.codexChatCatalog,
                submitKeys: ClaudeKeybindingsFile(),
                // Serbest terminalin dizini ev dizini olabilir; taranmaz (karar 108).
                files: { [navigation = shared.navigation, repo = services.repo] path in
                    navigation.isLooseTerminalPath(path) ? [] : await repo.fileTree(repoPath: path)
                }
            ),
            // Telefonun / controller'ın açtığı terminal yazılmakta olan terminalden seçimi almaz.
            onBackgroundSpawn: { [weak terminals = shared.terminals] id in terminals?.noteBackgroundSpawn(id) }
        )
        remoteStore = RemoteStore(service: remoteService)
        controllerService = RemoteControllerService(keychain: services.remoteKeychain)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? services.paths.tempDir
        controllerStore = RemoteControllerStore(service: controllerService, chat: RemoteChatEnvironment(
            service: controllerService,
            mirrors: RemoteTerminalMirrorFactory(),
            images: services.terminalChatImages,
            toasts: shared.toasts,
            cacheDirectory: caches.appendingPathComponent("com.lumi.app/remote-chat-images", isDirectory: true)
        ), toasts: shared.toasts)
        // Karar 216: adresle eklenen hub'ların kaydı `remote.json`'dadır; yazımlar sırayla gider.
        let (changes, changed) = AsyncStream.makeStream(of: [DirectHub].self)
        controllerService.onDirectHubsChanged = { changed.yield($0) }
        directHubsTask = Task { [remoteService] in
            for await hubs in changes { await remoteService?.updateConfig { $0.directHubs = hubs } }
        }
    }

    func start() async {
        // store event köprüsü (senkron); servis bağlantısı ayrı Task'ta (bloke etmez).
        // config.enabled=false ise start() içi no-op.
        controllerStore.applyChatPreferences(await services.config.config().chat)
        remoteStore.start()
        controllerStore.start()
        // Controller sunucuyu (adres + token, karar 146) RemoteService'in config'inden alır;
        // config her değiştiğinde (ve ilk açılışta, hubId üretilince) yeniden kurulur.
        let configStream = remoteService.events()
        configTask = Task { [weak self] in
            for await event in configStream {
                if case .configChanged = event {
                    self?.configureController()
                    self?.syncHubClaudeMods()
                }
            }
        }
        Task { [weak self, remoteService] in
            await remoteService?.start()
            self?.syncHubClaudeMods()
        }
        let service = remoteService!
        usageBridge.start { report in await service.publishUsage(report) }
    }

    /// Remote route'u (docs/design/08): seçili uzak terminal, bu Mac'in ağ/hub ayarları,
    /// telefon eşleştirmesi. Hub'lar Projects ▸ `Remote` bölümündedir.
    func registerShellItems(into registries: ShellRegistries) {
        let section = TasksPanelSection.remote
        let mirrors = RemoteTerminalMirrorFactory()
        registries.routes.register(ContentRouteDescriptor(
            id: section.routeID,
            title: section.title,
            icon: section.icon,
            makeView: { [weak self] _ in
                guard let self, let remote = self.remoteStore, let controller = self.controllerStore else {
                    return AnyView(RouteUnavailableView(title: section.title))
                }
                return AnyView(RemoteRouteView(remote: remote, controller: controller, mirrors: mirrors))
            }
        ))
        registries.toolbar.register(.routeTitle(for: section.routeID, title: section.title, icon: section.icon))
        // Mobile bölmesinin Regenerate Token onayı — hem Remote route'unda hem
        // Settings ▸ Remote'ta (Settings'in üstünde) çizilir.
        registries.overlays.register(OverlayDescriptor(
            id: .regenerateMobileTokenDialog,
            layer: .dialog,
            isPresented: { $0.dialogs.isPresenting(.regenerateMobileToken) },
            makeView: { AnyView(RegenerateMobileTokenDialogOverlay()) }
        ))
    }

    /// Claude terminallerinin `remote_*` araçları (karar 143 Faz 5; sunucu karar 155'te
    /// `LumiToolsFeatureAssembly`'ye taşındı) controller servisini buradan alır.
    var controller: any RemoteControllerServicing { controllerService }

    /// Karar 215: Settings ▸ Chat uzak chat'lerde de geçerlidir.
    func configDidChange(old: AppConfig, new: AppConfig) {
        if old.chat != new.chat { controllerStore.applyChatPreferences(new.chat) }
    }

    /// ⇧⌘J ve ⌘F: Remote route'u açıkken seçili uzak terminalin chat'i.
    func selectedChat(route: WorkspaceRoute) -> (hub: RemoteHubChat, id: TerminalID)? {
        guard route == .content(TasksPanelSection.remote.routeID) else { return nil }
        return controllerStore?.selectedFullChat
    }

    /// ⌘T: Remote route'u açıkken seçili uzak terminalin projesinde yeni terminal.
    func newTerminalOnRemoteRoute(route: WorkspaceRoute) -> Bool {
        guard route == .content(TasksPanelSection.remote.routeID) else { return false }
        return controllerStore?.startSessionBesideSelection() ?? false
    }

    /// ⌘W: Remote route'u açıkken seçili uzak terminali kapatır. Route açıksa `true` döner
    /// (seçim olmasa da) — kısayol arkada kalan yerel terminale düşmesin.
    func closeTerminalOnRemoteRoute(route: WorkspaceRoute) -> Bool {
        guard route == .content(TasksPanelSection.remote.routeID) else { return false }
        controllerStore?.closeSelectedSession()
        return true
    }

    func shutdown() async {
        usageBridge.stop()
        configTask?.cancel()
        directHubsTask?.cancel()
        controllerStore.stop()
        remoteService.stop()
    }

    /// Karar 143 ek: hub olarak paylaşılırken uyumsuz Claude modları kapalı, paylaşım
    /// kapanınca önceki durumlarına döner. Durum değişmiyorsa config'e yazılmaz.
    private func syncHubClaudeMods() {
        guard let settings = shared?.settings else { return }
        let isSharing = remoteService.currentConfig.isSharedAsHub
        guard ClaudeMods.applyingHubSharing(isSharing, to: settings.current) != settings.current else { return }
        settings.apply { $0 = ClaudeMods.applyingHubSharing(isSharing, to: $0) }
    }

    private func configureController() {
        let config = remoteService.currentConfig
        controllerStore.configure(
            endpoint: config.endpoint,
            identity: RemoteControllerIdentity(
                controllerId: config.hubId,
                name: remoteService.effectiveHubName,
                ownHubId: config.hubId))
        controllerService.loadDirectHubs(config.directHubs)
    }
}
