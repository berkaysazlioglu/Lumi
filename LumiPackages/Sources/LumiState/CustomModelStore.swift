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

    public init(service: any CustomModelServicing, toasts: ToastStore) {
        self.service = service
        self.toasts = toasts
    }

    // MARK: - Türevler

    /// Bakiye göstergesinin (karar 75) anahtarını taşıyan kayıt.
    public var deepSeek: CustomModel? {
        models.first { $0.isDeepSeek && $0.apiKey != nil }
    }

    public func model(named name: String) -> CustomModel? {
        models.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    /// Taslak neden kaydedilemiyor; `nil` = kaydedilebilir.
    public var editorProblem: String? {
        guard let editor else { return nil }
        if let problem = CustomModelEnvironment.problem(with: editor.draft) { return problem }
        let name = editor.draft.name.trimmingCharacters(in: .whitespaces)
        let clash = models.contains { model in
            model.envFilePath != editor.envFilePath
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

    public func delete(_ model: CustomModel) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let succeeded = await toasts.reporting { [service] in
            try await service.delete(envFilePath: model.envFilePath)
        }
        guard succeeded else { return }
        if editor?.envFilePath == model.envFilePath { editor = nil }
        await load()
        toasts.show(.info, title: "\(model.name) removed", message: "Running terminals are not affected.")
    }
}
