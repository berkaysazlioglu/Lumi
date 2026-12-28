import Foundation

public extension TerminalChatToolCategory {
    /// Araç adı → tür (karar 214; Orca'nın tablosu). Adlar küçük harfle
    /// karşılaştırılır; iki ajanın ve eski sürümlerin adları birlikte durur.
    private static let names: [String: TerminalChatToolCategory] = {
        let table: [(TerminalChatToolCategory, [String])] = [
            (.read, ["read", "read_file", "view_file", "notebookread"]),
            (.search, ["search", "grep", "glob", "grep_search", "find_by_name"]),
            (.listFiles, ["list", "ls", "list_dir", "list_files"]),
            (.command, [
                "bash", "exec", "exec_command", "shell", "local_shell", "shell_command", "powershell",
                "terminal", "execute", "run_command", "run_commands", "run_shell_command",
                "run_terminal_cmd", "run_terminal_command",
            ]),
            (.fileChange, [
                "edit", "multiedit", "write", "notebookedit", "apply_patch", "diff", "str_replace",
                "write_to_file", "write_file", "replace_file_content", "multi_replace_file_content", "edit_file",
            ]),
            (.webSearch, ["websearch", "web_search", "web search", "search_web"]),
            (.webFetch, ["webfetch", "web_fetch", "read_url_content"]),
            (.subagent, ["task", "agent", "subagent", "invoke_subagent"]),
            (.plan, ["todowrite", "taskcreate", "taskupdate", "update_plan", "update_steps"]),
        ]
        return Dictionary(uniqueKeysWithValues: table.flatMap { category, names in names.map { ($0, category) } })
    }()

    /// Tarayıcıyı süren MCP sunucuları (`claude-in-chrome`, `playwright`…).
    private static let browserServerWords = ["chrome", "browser", "playwright", "puppeteer"]

    /// `server` doluysa çağrı bir MCP aracıdır; adı yerleşik bir araca benzese
    /// de onun türünü almaz.
    static func of(toolName: String, server: String?) -> TerminalChatToolCategory {
        if let server = server?.lowercased() {
            return browserServerWords.contains(where: server.contains) ? .browser : .mcp
        }
        return names[toolName.trimmingCharacters(in: .whitespaces).lowercased()] ?? .other
    }
}
