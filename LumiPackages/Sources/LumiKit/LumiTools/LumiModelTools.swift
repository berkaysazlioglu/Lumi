import Foundation

/// Model kaydı araçları (karar 182): Settings ▸ Agent ▸ Models'ın (karar 177)
/// formsuz hâli. Anahtar tek yönlüdür — `add_model` yazar, hiçbir araç geri
/// döndürmez.
public enum LumiModelTools {
    public static let listModels = "list_models"
    public static let addModel = "add_model"
    public static let removeModel = "remove_model"

    public static let specs: [MCPToolSpec] = [
        MCPToolSpec(
            name: listModels,
            description: """
            List the model records from Settings ▸ Agent ▸ Models. Each one opens Claude Code against \
            another Anthropic-compatible server (DeepSeek, a local Ollama model, …) with \
            start_terminal(kind: "custom", custom_model: <name>). API keys are never returned; `hasKey` \
            says whether one is set.
            """,
            inputSchema: LumiTools.emptySchema
        ),
        MCPToolSpec(
            name: addModel,
            description: """
            Add a model record. `preset` fills the defaults: "ollama" (server http://localhost:11434), \
            "deepseek" (DeepSeek's server and models; needs `api_key`) or "custom" (the default; needs \
            `base_url` and `model`). Fields you pass override the preset. A model downloaded with \
            ollama_download gets its record automatically — don't add it again. Only when the user asked \
            for it.
            """,
            inputSchema: #"{"type":"object","properties":{"preset":{"type":"string","enum":["custom","ollama","deepseek"]},"name":{"type":"string","description":"Name shown in New Claude ▸ New <name>; must be unique."},"base_url":{"type":"string","description":"Anthropic-compatible server, http(s)."},"model":{"type":"string","description":"Main model id on that server."},"fast_model":{"type":"string","description":"Model for subagents and quick tasks. Default: the main model."},"api_key":{"type":"string","description":"Stored only in the record's env file (0600)."}},"additionalProperties":false}"#
        ),
        MCPToolSpec(
            name: removeModel,
            description: """
            Remove a model record by name. Its env file is deleted, API key included. Running terminals \
            keep working. A downloaded Ollama model stays on disk — ollama_delete removes it. Only when \
            the user asked for it.
            """,
            inputSchema: #"{"type":"object","properties":{"name":{"type":"string","description":"Record name from list_models (case-insensitive)."}},"required":["name"],"additionalProperties":false}"#
        ),
    ]
}
