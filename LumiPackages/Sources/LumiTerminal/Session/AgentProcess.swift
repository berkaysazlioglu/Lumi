import Foundation
import LumiKit

/// Bir süreç argv'sinin ajana ait olup olmadığı (karar 192, 214).
enum AgentProcess {
    static func isRunning(_ provider: AgentProvider, argv: [String]) -> Bool {
        switch provider {
        case .claude: ClaudeLaunchArguments.resumable(fromProcessArguments: argv) != nil
        case .codex: isCodex(argv)
        }
    }

    private static let interpreters: Set<String> = ["node", "bun"]
    /// Etkileşimli olmayan alt komutlar: mesaj kutuları yoktur.
    private static let headlessCommands: Set<String> = ["exec", "e", "app-server", "mcp-server", "login", "logout"]

    /// Yerel ikili `codex …` (sürüm adıyla da: `codex-aarch64-apple-darwin`);
    /// npm / bun kurulumu `node …/bin/codex(.js) …`.
    private static func isCodex(_ argv: [String]) -> Bool {
        guard let first = argv.first else { return false }
        let name = (first as NSString).lastPathComponent
        if name == "codex" || name.hasPrefix("codex-") { return isInteractive(argv.dropFirst()) }
        guard interpreters.contains(name), argv.count > 1 else { return false }
        let script = (argv[1] as NSString).lastPathComponent
        return (script == "codex" || script == "codex.js") && isInteractive(argv.dropFirst(2))
    }

    private static func isInteractive(_ arguments: ArraySlice<String>) -> Bool {
        arguments.first.map(headlessCommands.contains) != true
    }
}
