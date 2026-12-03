import Foundation
import LumiKit
import LumiState

/// Model kayıtları (karar 177): env dosyalarını okuyup `CustomModelStore`'a
/// koyar. Settings ▸ Agent ▸ Models, `New <model>` dropdown satırları, DeepSeek
/// bakiye göstergesinin kapısı ve Lumi araçlarının `start_terminal`'ı bu
/// store'dan beslenir.
///
/// Kabuk katkısı YOK: Settings sekmesi `SettingsTab` kaydından, dropdown öğesi
/// terminal toolbar öğesinden gelir.
@MainActor
final class CustomModelsAssembly: FeatureAssembly {
    let bootstrapPhase = BootstrapPhase.ui

    private(set) var customModels: CustomModelStore!

    func build(services: any ServiceRegistry, shared: SharedStores) {
        customModels = CustomModelStore(
            service: services.customModels, ollama: services.ollama, toasts: shared.toasts
        )
    }

    func start() async {
        await customModels.load()
    }

    func shutdown() async {}
}
