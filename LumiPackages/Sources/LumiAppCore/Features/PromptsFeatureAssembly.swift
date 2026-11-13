import Foundation
import LumiKit
import LumiServices
import LumiState
import LumiUI
import SwiftUI

/// Prompt kütüphanesi (karar 152) ve Chats sekmesi (karar 153): sol paneldeki
/// Prompts satırının iki sekmeli route'u, etiket düzenleyicisi + silme onayı
/// overlay'leri ve canlı yakalama.
///
/// Yakalama hook olaylarını dinler ama prompt'u hook gövdesinden ALMAZ: olay
/// yalnız "bu oturumda yeni bir tur var" sinyalidir, store prompt'u oturumun
/// transcript'inden okur. Hook sunucusunun yayını çok aboneli olduğu için
/// terminal durum makinesinin tüketicisine (`AgentHooksAssembly`) dokunulmaz.
@MainActor
final class PromptsFeatureAssembly: FeatureAssembly, ShellContributing {
    let bootstrapPhase = BootstrapPhase.ui

    /// `build`'den önce nil — kabuk kaydı testlerde `build` olmadan da kurulur,
    /// bu yüzden descriptor'lar store'u çağrı anında ve zayıf okur.
    private(set) var prompts: PromptLibraryStore?
    /// Karar 153: Chats sekmesi — prompt'ların okunduğu Claude sohbetleri.
    private(set) var chats: PromptChatStore?
    private var services: (any ServiceRegistry)?
    private let hookConsumer = EventConsumer(label: "prompts.hooks")

    func build(services: any ServiceRegistry, shared: SharedStores) {
        self.services = services
        let config = services.config
        let library = PromptLibraryStore(
            persistence: services.promptLibrary,
            source: services.promptSource,
            tagger: services.promptTagger,
            toasts: shared.toasts,
            roots: { Self.projectRoots(in: await config.config()) }
        )
        prompts = library
        chats = PromptChatStore(
            service: services.promptChats,
            library: library,
            toasts: shared.toasts,
            roots: { Self.projectRoots(in: await config.config()) }
        )
    }

    /// Lumi'nin bildiği kökler: Projects'teki projeler kendi adlarıyla,
    /// workspace'ler ait oldukları projenin adıyla.
    static func projectRoots(in config: AppConfig) -> [PromptProjectRoot] {
        let projects = config.sidebarProjectPaths.map {
            PromptProjectRoot(path: $0, name: ($0 as NSString).lastPathComponent)
        }
        let workspaces = config.workspaces.map {
            PromptProjectRoot(path: $0.path, name: ($0.projectPath as NSString).lastPathComponent)
        }
        return projects + workspaces
    }

    func registerShellItems(into registries: ShellRegistries) {
        let section = TasksPanelSection.prompts
        registries.routes.register(ContentRouteDescriptor(
            id: section.routeID,
            title: section.title,
            icon: section.icon,
            makeView: { [weak self] _ in
                guard let store = self?.prompts, let chats = self?.chats else {
                    return AnyView(TasksRouteView(section: section))
                }
                return AnyView(PromptsScreen(store: store, chats: chats))
            }
        ))
        registries.toolbar.register(ToolbarItemDescriptor(
            id: ToolbarItemID("route.\(section.rawValue)"),
            region: .center,
            order: ShellToolbarItems.Order.routeTitle,
            isVisible: { $0.navigation.activeRoute == .content(section.routeID) },
            makeView: { AnyView(TasksRouteToolbarItem(section: section)) }
        ))
        registerOverlay(.promptTags, into: registries, isPresented: { $0.isTagEditorPresented }) {
            AnyView(PromptTagsOverlay(store: $0))
        }
        registerOverlay(.promptDeletion, into: registries, isPresented: { $0.pendingDeletion != nil }) {
            AnyView(PromptDeletionDialog(store: $0))
        }
        registries.overlays.register(OverlayDescriptor(
            id: .promptChatDeletion,
            isPresented: { [weak self] _ in self?.chats?.pendingDeletion != nil },
            makeView: { [weak self] in
                guard let chats = self?.chats else { return AnyView(EmptyView()) }
                return AnyView(PromptChatDeletionDialog(store: chats))
            }
        ))
    }

    private func registerOverlay(
        _ id: OverlayID,
        into registries: ShellRegistries,
        isPresented: @escaping @MainActor (PromptLibraryStore) -> Bool,
        makeView: @escaping @MainActor (PromptLibraryStore) -> AnyView
    ) {
        registries.overlays.register(OverlayDescriptor(
            id: id,
            isPresented: { [weak self] _ in self?.prompts.map(isPresented) ?? false },
            makeView: { [weak self] in
                guard let store = self?.prompts else { return AnyView(EmptyView()) }
                return makeView(store)
            }
        ))
    }

    /// Kütüphaneyi okur (yakalama anahtarı ayarların içinde) ve hook yayınına
    /// abone olur. Anahtar kapalıyken olaylar store'da elenir.
    func start() async {
        guard let prompts, let services else { return }
        await prompts.load()
        hookConsumer.start(services.agentHooks.events()) { [weak prompts] event in
            prompts?.handleHook(event)
        }
    }

    func shutdown() async {
        hookConsumer.stop()
        await prompts?.flush()
    }
}
