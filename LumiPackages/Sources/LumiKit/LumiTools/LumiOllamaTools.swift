import Foundation

/// Yerel Ollama araçları (karar 182): Settings ▸ Agent ▸ Ollama'nın (karar 178)
/// formsuz hâli. Sormak Ollama'yı başlatmaz; sunucuyu yalnız `ollama_start` ve
/// `ollama_download` başlatır. `ollama_install` önce var olan kurulumu arar,
/// yalnız hiçbiri yoksa resmi uygulamayı kurar (karar 184).
public enum LumiOllamaTools {
    public static let status = "ollama_status"
    public static let install = "ollama_install"
    public static let start = "ollama_start"
    public static let download = "ollama_download"
    public static let cancelDownload = "ollama_cancel_download"
    public static let unload = "ollama_unload"
    public static let delete = "ollama_delete"

    static let modelArgument = #"{"type":"object","properties":{"model":{"type":"string","description":"Ollama model name, e.g. qwen3.8:27b."}},"required":["model"],"additionalProperties":false}"#

    public static let specs: [MCPToolSpec] = [
        MCPToolSpec(
            name: status,
            description: """
            Local Ollama: running (with version), stopped (with the install Lumi found — Ollama.app or \
            the ollama CLI, and its path) or not installed; an install in progress; downloaded models with \
            their size and the model record that opens each; models loaded in memory; downloads in progress \
            and failed ones; this Mac's memory; and Lumi's suggested Qwen models with download sizes. \
            Asking neither starts Ollama nor loads a model.
            """,
            inputSchema: LumiTools.emptySchema
        ),
        MCPToolSpec(
            name: install,
            description: """
            Make Ollama available. Lumi first looks for an existing install — Ollama.app anywhere on this \
            Mac or the ollama CLI (Homebrew, PATH) — and uses it; then nothing is installed. Only when \
            there is none it downloads the official Ollama.app from Ollama's GitHub releases (a few \
            hundred MB), checks GitHub's checksum and Ollama's Developer ID signature and moves it to \
            Applications. Returns at once; follow it with ollama_status. Only when the user asked for it.
            """,
            inputSchema: LumiTools.emptySchema
        ),
        MCPToolSpec(
            name: start,
            description: """
            Start the local Ollama server: opens Ollama.app, or runs `ollama serve` in the background for \
            a CLI-only install; waits up to 20 s. start_terminal does not start it, so call this before \
            opening a local Ollama record if Ollama is stopped.
            """,
            inputSchema: LumiTools.emptySchema
        ),
        MCPToolSpec(
            name: download,
            description: """
            Download a model into the local Ollama: a tag from ollama_status's `suggested` list or any \
            Ollama model name. Returns at once; the download continues in Lumi — follow it with \
            ollama_status. When it finishes Lumi adds a model record that start_terminal(kind: "custom") \
            opens. Starts Ollama if it is stopped. Models are tens of GB: only when the user asked for it.
            """,
            inputSchema: modelArgument
        ),
        MCPToolSpec(
            name: cancelDownload,
            description: """
            Stop a download in progress. Ollama keeps what was downloaded; ollama_download resumes it.
            """,
            inputSchema: modelArgument
        ),
        MCPToolSpec(
            name: unload,
            description: """
            Free the memory a loaded model holds right now. It loads again on its next request.
            """,
            inputSchema: modelArgument
        ),
        MCPToolSpec(
            name: delete,
            description: """
            Delete a downloaded model from disk. The model records that open it are removed too. Only when \
            the user asked for it.
            """,
            inputSchema: modelArgument
        ),
    ]
}
