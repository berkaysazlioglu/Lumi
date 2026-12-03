import Foundation
import LumiKit
import LumiServices
import LumiState

/// Lumi araç sunucusu (karar 155): her Lumi Claude terminalinin gömülü `lumi`
/// modu üzerinden gördüğü tek loopback MCP sunucusu — projeler, terminaller,
/// ayarlar, task'ler ve Mac'ten Mac'e remote.
///
/// `.config` fazı: sunucu terminaller açılmadan (resume `.ui` fazındadır) önce
/// kalkar ki adres + token ilk spawn'ların ortamına girsin. Toolbox'ların
/// okuduğu store'lar diğer assembly'lerin `build`'inde doğar — bütün `build`'ler
/// `start`'lardan önce koştuğu için burada hazırdır. Kabuk katkısı YOK.
@MainActor
final class LumiToolsFeatureAssembly: FeatureAssembly {
    let bootstrapPhase = BootstrapPhase.config

    private let repo: RepoFeatureAssembly
    private let terminal: TerminalFeatureAssembly
    private let remote: RemoteFeatureAssembly
    private let customModels: CustomModelsAssembly
    private let usage: UsageFeatureAssembly
    private let tasks: TasksFeatureAssembly
    private var services: (any ServiceRegistry)!
    private var shared: SharedStores!

    init(repo: RepoFeatureAssembly, terminal: TerminalFeatureAssembly, remote: RemoteFeatureAssembly,
         customModels: CustomModelsAssembly, usage: UsageFeatureAssembly, tasks: TasksFeatureAssembly) {
        self.usage = usage
        self.tasks = tasks
        self.repo = repo
        self.terminal = terminal
        self.remote = remote
        self.customModels = customModels
    }

    func build(services: any ServiceRegistry, shared: SharedStores) {
        self.services = services
        self.shared = shared
    }

    func start() async {
        guard let endpoint = try? await services.lumiTools.start(handler: makeRouter()) else { return }
        services.terminal.setLaunchEnvironment(endpoint.environment, for: .claude)
        // Karar 179: Lumi dışındaki yerel istemci (Forge Automation dağıtıcısı)
        // adresi buradan okur. Yazılamazsa terminaller yine çalışır.
        try? LumiToolsEndpointFile.write(endpoint, to: services.paths.mcpEndpointFile)
    }

    func shutdown() async {
        LumiToolsEndpointFile.remove(services.paths.mcpEndpointFile)
        await services.lumiTools.stop()
    }

    /// Alan başına toolbox; `LumiTools.specs` ile aynı gruplar.
    func makeRouter() -> LumiToolRouter {
        let terminalService = services.terminal
        let projects = LumiProjectToolbox(
            settings: shared.settings,
            workspaces: repo.workspaceStore,
            repos: repo.repoStore,
            terminals: shared.terminals,
            navigation: shared.navigation
        )
        let terminals = LumiTerminalToolbox(
            terminals: shared.terminals,
            workspaces: repo.workspaceStore,
            repos: repo.repoStore,
            transcripts: services.terminalTranscripts,
            screenText: { id in String(decoding: terminalService.serializeScrollback(id).data, as: UTF8.self) },
            promptQueue: terminal.promptQueue,
            trust: ClaudeWorkspaceTrust(),
            customModels: { [customModels] in customModels.customModels?.models ?? [] }
        )
        let settings = LumiSettingsToolbox(
            settings: shared.settings,
            layout: shared.layout,
            usageStores: { [usage] in usage.usageStores },
            deepSeekBalance: { [usage] in usage.deepSeekBalance }
        )
        var groups: [LumiToolRouter.Group] = [
            (LumiProjectTools.specs, projects),
            (LumiTerminalTools.specs, terminals),
            (LumiSettingsTools.specs, settings),
            (RemoteMCPTools.specs, RemoteMCPToolbox(controller: remote.controller)),
        ]
        if let store = tasks.tasks {
            let toolbox = LumiTaskToolbox(tasks: store, startAgent: { [tasks] key, payload in
                await tasks.startTaskAgent(key, payload: payload)
            })
            groups.append((LumiTaskTools.specs, toolbox))
        }
        return LumiToolRouter(groups: groups)
    }
}
