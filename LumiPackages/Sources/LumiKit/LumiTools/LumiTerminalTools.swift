import Foundation

/// Bu Mac'teki terminallerin araçları (karar 155): listeleme, okuma, açma,
/// mesaj gönderme, tuş basma ve kapatma. Her sağlayıcıyla çalışır.
public enum LumiTerminalTools {
    public static let listTerminals = "list_terminals"
    public static let readTerminal = "read_terminal"
    public static let startTerminal = "start_terminal"
    public static let sendToTerminal = "send_to_terminal"
    public static let pressKey = "press_key"
    public static let closeTerminal = "close_terminal"

    public static let defaultMessageLimit = 10
    public static let defaultScreenLines = 80
    public static let maxLimit = 200

    private static let terminalSchema = #"{"type":"object","properties":{"# + LumiTools.terminalArgument + #"},"required":["terminal_id"],"additionalProperties":false}"#

    public static let specs: [MCPToolSpec] = [
        MCPToolSpec(
            name: listTerminals,
            description: """
            List the terminals open in Lumi on this Mac: id, title, agent (claude / codex / shell), \
            project, checkout/branch, path, status and last activity. Status is one of: working, \
            needs-attention (finished a turn the user has not seen), waiting (finished, seen), \
            awaiting-decision (blocked on a permission/question prompt), idle, error. Claude rows carry \
            `session_id`. Optionally filter by a case-insensitive substring of the title, project, \
            checkout, branch or path, and/or by a custom view's name (`view`; members in the view's \
            order). With `view`, Claude rows also carry `conversation`: "empty" (new or /clear'ed) or \
            "started".
            """,
            inputSchema: #"{"type":"object","properties":{"query":{"type":"string","description":"Optional case-insensitive filter."},"view":{"type":"string","description":"Optional custom view name (case-insensitive)."}},"additionalProperties":false}"#
        ),
        MCPToolSpec(
            name: readTerminal,
            description: """
            Read a terminal once. A Claude terminal returns the last messages of its conversation \
            (prompts, replies, tool calls); other terminals return the last lines of the screen.
            """,
            inputSchema: #"{"type":"object","properties":{"# + LumiTools.terminalArgument + #","limit":{"type":"integer","minimum":1,"maximum":200,"description":"Messages (Claude) or screen lines to return. Default 10 / 80."}},"required":["terminal_id"],"additionalProperties":false}"#
        ),
        MCPToolSpec(
            name: startTerminal,
            description: """
            Open a new terminal in a folder: a checkout path from list_projects, or any existing folder \
            (then it is a loose terminal under `other`). `kind` is "claude" (default), "codex", \
            "deepseek" (Claude Code on the user's DeepSeek key), "custom" (Claude Code on a model the user \
            added in Settings ▸ Agent ▸ Models, named by `custom_model`) or "shell". For an agent, `prompt` \
            becomes its first message; `model` (fable / opus / sonnet / haiku) applies to claude only. \
            With `view` (a custom view's name, case-insensitive) the new terminal is added to the end of \
            that view. Returns the new terminal id.
            """,
            inputSchema: #"{"type":"object","properties":{"path":{"type":"string","description":"Absolute folder path (~ is expanded)."},"kind":{"type":"string","enum":["claude","codex","deepseek","custom","shell"]},"custom_model":{"type":"string","description":"Model name from Settings ▸ Agent ▸ Models (kind custom)."},"prompt":{"type":"string"},"model":{"type":"string","enum":["fable","opus","sonnet","haiku"]},"view":{"type":"string","description":"Optional custom view name (case-insensitive) to add the terminal to."}},"required":["path"],"additionalProperties":false}"#
        ),
        MCPToolSpec(
            name: sendToTerminal,
            description: """
            Type text into a terminal. With `submit` (default true) Enter is pressed too — for an agent \
            this sends a prompt, for a shell it runs a command. An agent that is busy or waiting for a \
            decision is refused and nothing is sent; try again once it is waiting for input. With \
            `submit` false the text is only pasted.
            """,
            inputSchema: #"{"type":"object","properties":{"# + LumiTools.terminalArgument + #","text":{"type":"string"},"submit":{"type":"boolean"}},"required":["terminal_id","text"],"additionalProperties":false}"#
        ),
        MCPToolSpec(
            name: pressKey,
            description: """
            Press one key in a terminal: interrupt an agent (esc), answer its permission or question \
            menu (1 / 2 / 3, up / down, enter) or stop a shell command (ctrl_c). Read the terminal \
            first so you know what the key will do.
            """,
            inputSchema: #"{"type":"object","properties":{"# + LumiTools.terminalArgument + "," + TerminalKey.argument + #"},"required":["terminal_id","key"],"additionalProperties":false}"#
        ),
        MCPToolSpec(
            name: closeTerminal,
            description: "Close (kill) a terminal on this Mac. Only when the user asked for it.",
            inputSchema: terminalSchema
        ),
    ]
}
