import Foundation
import LumiKit

/// `LumiModelTools`'un yürütücüsü (karar 182): Settings ▸ Agent ▸ Models'ın
/// formsuz hâli. Kural arayüzle aynıdır — doğrulama `CustomModelStore.problem`,
/// yazım `CustomModelStore.add/remove`. Anahtar hiçbir yanıtta dönmez.
@MainActor
public final class LumiModelToolbox: MCPToolHandling {
    private let models: CustomModelStore

    public init(models: CustomModelStore) {
        self.models = models
    }

    public func call(name: String, arguments: Data) async -> MCPToolResult {
        let args = LumiToolSupport.arguments(arguments)
        do {
            switch name {
            case LumiModelTools.listModels: return await listModels()
            case LumiModelTools.addModel: return try await addModel(args)
            case LumiModelTools.removeModel: return try await removeModel(args)
            default: return .failure("Unknown tool \(name).")
            }
        } catch let failure as LumiToolFailure {
            return .failure(failure.message)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: - list_models

    private func listModels() async -> MCPToolResult {
        await models.load()
        let rows = models.models.map(Self.row)
        guard !rows.isEmpty else {
            return MCPToolResult(text: "No model records yet. Add one with add_model, or download an Ollama model with ollama_download.")
        }
        return MCPToolResult(text: LumiToolFormat.json([
            "models": rows,
            "open": "start_terminal(kind: \"custom\", custom_model: <name>)",
        ]))
    }

    static func row(_ model: CustomModel) -> [String: Any] {
        var row: [String: Any] = [
            "name": model.name,
            "server": model.definition.baseURL,
            "model": model.definition.model,
            "hasKey": model.apiKey != nil,
        ]
        if !model.definition.fastModel.isEmpty { row["fastModel"] = model.definition.fastModel }
        if model.definition.isLocalOllama { row["localOllama"] = true }
        return row
    }

    // MARK: - add_model

    private func addModel(_ args: [String: Any]) async throws -> MCPToolResult {
        let preset = try Self.preset(args)
        var definition = preset.definition
        if let value = LumiToolSupport.string(args, "base_url") { definition.baseURL = value }
        if let value = LumiToolSupport.string(args, "model") { definition.model = value }
        if let value = LumiToolSupport.string(args, "fast_model") { definition.fastModel = value }
        if let value = LumiToolSupport.string(args, "api_key") { definition.apiKey = value }
        definition.name = LumiToolSupport.string(args, "name") ?? Self.defaultName(preset, definition)
        if preset == .deepSeek, definition.apiKey.isEmpty {
            throw LumiToolFailure("preset \"deepseek\" needs api_key.")
        }
        await models.load()
        if let problem = models.problem(with: definition, replacing: nil) {
            throw LumiToolFailure("Nothing was added: \(problem).")
        }
        let saved = try await models.add(definition)
        var text = "Added \"\(saved.name)\" (\(saved.summary)). Open it with "
            + "start_terminal(kind: \"custom\", custom_model: \"\(saved.name)\")."
        if saved.definition.isLocalOllama {
            text += " It is a local Ollama model: the model must be downloaded (ollama_status) and Ollama "
                + "running (ollama_start) before the terminal can answer."
        }
        return MCPToolResult(text: text)
    }

    private static func preset(_ args: [String: Any]) throws -> CustomModelPreset {
        guard let raw = LumiToolSupport.string(args, "preset") else { return .custom }
        guard let preset = CustomModelPreset.allCases.first(where: { $0.rawValue.lowercased() == raw.lowercased() }) else {
            throw LumiToolFailure("preset must be one of: custom, ollama, deepseek.")
        }
        return preset
    }

    /// Ad verilmezse: Ollama'da katalog başlığı ya da model etiketi (indirmenin
    /// kaydıyla aynı kural), diğerlerinde şablonun adı.
    private static func defaultName(_ preset: CustomModelPreset, _ definition: CustomModelDefinition) -> String {
        guard preset == .ollama, !definition.model.isEmpty else { return preset.definition.name }
        return OllamaCatalogEntry.qwen.first { OllamaStore.sameModel($0.tag, definition.model) }?.title
            ?? definition.model
    }

    // MARK: - remove_model

    private func removeModel(_ args: [String: Any]) async throws -> MCPToolResult {
        let name = try LumiToolSupport.requiredString(args, "name")
        await models.load()
        guard let model = models.model(named: name) else {
            let known = models.models.map(\.name)
            let list = known.isEmpty ? "there are none" : "known: " + known.joined(separator: ", ")
            throw LumiToolFailure("No model record named \"\(name)\" (\(list)).")
        }
        try await models.remove(model)
        var text = "Removed \"\(model.name)\". Running terminals are not affected."
        if model.definition.isLocalOllama {
            text += " The Ollama model \(model.definition.model) stays on disk; ollama_delete removes it."
        }
        return MCPToolResult(text: text)
    }
}
