import Foundation
import LumiKit
import Observation

/// Settings ▸ Agent ▸ Models ve `New <model>` satırları (karar 177).
///
/// Diskteki env dosyaları tek gerçek kaynaktır; store onların okunmuş hâlini
/// (`models`) ve açık düzenleyicinin taslağını (`editor`) taşır.
@Observable
@MainActor
public final class CustomModelStore {
    @ObservationIgnored private let service: any CustomModelServicing
    @ObservationIgnored private let toasts: ToastStore

    /// Yerel Ollama'nın indirme / RAM yönetimi (karar 178).
    public let ollama: OllamaStore
    public private(set) var models: [CustomModel] = []
    public private(set) var isBusy = false
    /// Açık düzenleyici; `nil` = kapalı.
    public var editor: Editor?

    public struct Editor: Equatable {
        /// `nil` = yeni kayıt.
        public let envFilePath: String?
        public let preset: CustomModelPreset?
        public var draft: CustomModelDefinition

        public var isNew: Bool { envFilePath == nil }
    }

    public init(service: any CustomModelServicing, ollama: any OllamaServicing, toasts: ToastStore) {
        self.service = service
        self.toasts = toasts
        self.ollama = OllamaStore(service: ollama, toasts: toasts)
        self.ollama.onDownloaded = { [weak self] model in await self?.addOllamaRecord(for: model) }
        self.ollama.onDeleted = { [weak self] model in await self?.removeOllamaRecords(for: model) }
    }

    // MARK: - Türevler

    /// Bakiye göstergesinin (karar 75) anahtarını taşıyan kayıt.
    public var deepSeek: CustomModel? {
        models.first { $0.isDeepSeek && $0.apiKey != nil }
    }

    public func model(named name: String) -> CustomModel? {
        models.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    /// Yerel Ollama'daki bu modeli açan kayıt.
    public func ollamaRecord(for model: String) -> CustomModel? {
        models.first { $0.definition.isLocalOllama && OllamaStore.sameModel($0.definition.model, model) }
    }

    /// Taslak neden kaydedilemiyor; `nil` = kaydedilebilir.
    public var editorProblem: String? {
        guard let editor else { return nil }
        return problem(with: editor.draft, replacing: editor.envFilePath)
    }

    /// Tanım neden kaydedilemiyor (biçim ya da ad çakışması); `nil` =
    /// kaydedilebilir. Düzenleyici ve Lumi araçları (karar 182) aynı kural.
    public func problem(with definition: CustomModelDefinition, replacing envFilePath: String?) -> String? {
        if let problem = CustomModelEnvironment.problem(with: definition) { return problem }
        let name = definition.name.trimmingCharacters(in: .whitespaces)
        let clash = models.contains { model in
            model.envFilePath != envFilePath
                && model.name.compare(name, options: .caseInsensitive) == .orderedSame
        }
        return clash ? "Another model already uses this name" : nil
    }

    public var canSave: Bool { !isBusy && editor != nil && editorProblem == nil }

    // MARK: - Eylemler

    public func load() async {
        models = await service.list()
    }

    public func beginAdding(_ preset: CustomModelPreset) {
        editor = Editor(envFilePath: nil, preset: preset, draft: preset.definition)
    }

    public func beginEditing(_ model: CustomModel) {
        editor = Editor(envFilePath: model.envFilePath, preset: nil, draft: model.definition)
    }

    public func cancelEditing() {
        editor = nil
    }

    /// Başarıda düzenleyici kapanır ve liste tazelenir.
    public func saveEditor() async {
        guard canSave, let editor else { return }
        isBusy = true
        defer { isBusy = false }
        var saved: CustomModel?
        let succeeded = await toasts.reporting { [service] in
            saved = try await service.save(editor.draft, replacing: editor.envFilePath)
        }
        guard succeeded, let saved else { return }
        self.editor = nil
        await load()
        toasts.show(
            .success,
            title: "\(saved.name) ready",
            message: "New \(saved.name) terminals run Claude Code on \(saved.summary)."
        )
    }

    /// `New <ad>` terminalinden önce: yerel Ollama kaydıysa sunucu gerekirse
    /// başlatılır (karar 178). Diğer kayıtlarda hiçbir şey yapmaz.
    public func prepareLaunch(_ model: CustomModel) async {
        guard model.definition.isLocalOllama else { return }
        await ollama.ensureRunning()
    }

    /// İndirilen (ya da listede `Use` ile seçilen) Ollama modeli için kayıt;
    /// zaten varsa dokunulmaz. Ad katalog başlığıdır, yoksa model etiketi.
    public func addOllamaRecord(for model: String) async {
        guard ollamaRecord(for: model) == nil else { return }
        let title = OllamaCatalogEntry.qwen.first { OllamaStore.sameModel($0.tag, model) }?.title ?? model
        let definition = CustomModelDefinition.ollama(name: uniqueName(title), model: model)
        guard CustomModelEnvironment.problem(with: definition) == nil else { return }
        var saved: CustomModel?
        let succeeded = await toasts.reporting { [service] in
            saved = try await service.save(definition, replacing: nil)
        }
        guard succeeded, let saved else { return }
        await load()
        toasts.show(.success, title: "\(saved.name) ready", message: "Open it from New Claude ▸ New \(saved.name).")
    }

    /// Silinen Ollama modelinin kayıtları da gider (açılamazlardı).
    func removeOllamaRecords(for model: String) async {
        let records = models.filter {
            $0.definition.isLocalOllama && OllamaStore.sameModel($0.definition.model, model)
        }
        for record in records {
            await toasts.reporting { [service] in try await service.delete(envFilePath: record.envFilePath) }
        }
        await load()
        toasts.show(.info, title: "\(model) removed", message: "Its disk space is free again.")
    }

    private func uniqueName(_ base: String) -> String {
        var candidate = base
        var index = 2
        while model(named: candidate) != nil {
            candidate = "\(base) \(index)"
            index += 1
        }
        return candidate
    }

    public func delete(_ model: CustomModel) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let succeeded = await toasts.reporting { try await self.remove(model) }
        guard succeeded else { return }
        toasts.show(.info, title: "\(model.name) removed", message: "Running terminals are not affected.")
    }

    // MARK: - Formsuz yazım (Lumi araçları, karar 182)

    /// Yeni kayıt; hata toast yerine çağırana döner. Ad çakışmasını çağıran
    /// `problem(with:replacing:)` ile önce sorar (biçimi servis de reddeder).
    public func add(_ definition: CustomModelDefinition) async throws -> CustomModel {
        let saved = try await service.save(definition, replacing: nil)
        await load()
        return saved
    }

    /// Kaydı siler; açık düzenleyicisi kapanır. Hata çağırana döner.
    public func remove(_ model: CustomModel) async throws {
        try await service.delete(envFilePath: model.envFilePath)
        if editor?.envFilePath == model.envFilePath { editor = nil }
        await load()
    }
}
