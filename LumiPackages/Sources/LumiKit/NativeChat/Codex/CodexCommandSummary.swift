import Foundation

/// Codex'in koştuğu shell komutunun chat'teki hâli: kabuk sarması açılır,
/// başındaki `cd` / atama / `set` satırları atılır, Codex'in kendi ayrıştırması
/// (`parsed_cmd`) okuma / arama / listeleme olarak sınıflandırır.
enum CodexCommandSummary {
    struct Target: Equatable {
        var category: TerminalChatToolCategory = .command
        var label = ""
        /// Tek dosyalık okumada mutlak yol.
        var filePath: String?
    }

    static let titleLimit = 400
    /// Başlık betiğin bu kadarına bakar (gömülü veri MB'larca sürebilir).
    private static let titleSource = 4_096
    private static let namedFiles = 2
    private static let shells: Set<String> = ["bash", "zsh", "sh", "dash", "fish", "ksh"]
    private static let scriptFlags: Set<String> = ["-lc", "-c", "-ic", "-lic"]

    /// `["/bin/zsh", "-lc", script]` → `script`; sarmasız argv boşlukla birleşir.
    static func script(_ command: [String]) -> String {
        if command.count == 3, scriptFlags.contains(command[1]),
           shells.contains((command[0] as NSString).lastPathComponent) {
            return command[2]
        }
        return command.map { $0.contains(where: \.isWhitespace) ? "'\($0)'" : $0 }.joined(separator: " ")
    }

    // MARK: - Sınıf

    /// Bütün eylemler aynı türdense o tür; karışık ya da tanınmayanda düz komut.
    static func target(script: String, parsed: [[String: Any]], cwd: String) -> Target {
        let known = parsed.filter { category(of: $0) != nil }
        let kinds = Set(known.compactMap { category(of: $0) })
        guard kinds.count == 1, let kind = kinds.first else { return Target(label: title(script)) }
        var target = Target(category: kind)
        switch kind {
        case .read:
            let paths = known.compactMap { $0["path"] as? String }.uniqued()
            target.label = fileNames(paths)
            if paths.count == 1 { target.filePath = absolute(paths[0], cwd: cwd) }
        case .search:
            target.label = known.compactMap { $0["query"] as? String }.uniqued().joined(separator: ", ")
        default:
            let paths = known.compactMap { $0["path"] as? String }.uniqued()
            // Yolsuz listeleme çalışma dizinininkidir.
            target.label = paths.isEmpty ? (cwd as NSString).lastPathComponent : paths.joined(separator: ", ")
        }
        target.label = clip(target.label)
        return target
    }

    private static func category(of action: [String: Any]) -> TerminalChatToolCategory? {
        switch action["type"] as? String {
        case "read": .read
        case "search": .search
        case "list_files", "listFiles": .listFiles
        default: nil
        }
    }

    /// `a.swift, b.swift +3`
    private static func fileNames(_ paths: [String]) -> String {
        let names = paths.map { ($0 as NSString).lastPathComponent }
        let shown = names.prefix(namedFiles).joined(separator: ", ")
        return names.count > namedFiles ? "\(shown) +\(names.count - namedFiles)" : shown
    }

    /// `parsed_cmd` yolları çoğunlukla çalışma dizinine görelidir.
    static func absolute(_ path: String, cwd: String) -> String {
        if path.hasPrefix("/") { return path }
        if path.hasPrefix("~") { return (path as NSString).expandingTildeInPath }
        return ((cwd as NSString).appendingPathComponent(path) as NSString).standardizingPath
    }

    // MARK: - Başlık

    /// Komutun yaptığı iş, tek satırda; devamı varsa ` …`.
    static func title(_ script: String) -> String {
        let trimmed = CodexText.head(of: script, length: titleSource).trimmingCharacters(in: .whitespacesAndNewlines)
        let body = withoutLeadingSetup(trimmed)
        let joined = replacing(lineContinuation, in: body.isEmpty ? trimmed : body, with: " ")
        let lines = joined.split(whereSeparator: \.isNewline)
        guard let first = lines.first else { return "" }
        var text = String(first).trimmingCharacters(in: .whitespaces)
        let command = withoutLeadingSetup(text)
        if !command.isEmpty { text = command }
        return clip(lines.count > 1 ? text + " …" : text)
    }

    private static func withoutLeadingSetup(_ script: String) -> String {
        var text = script
        while let range = setup.lazy.compactMap({ match($0, in: text) }).first, !range.isEmpty {
            text.removeSubrange(range)
        }
        return text
    }

    private static func clip(_ text: String) -> String {
        text.count > titleLimit ? String(text.prefix(titleLimit)) + "…" : text
    }

    private static let lineContinuation = regex(#"[ \t]\\\r?\n[ \t]*"#)
    private static let setup = [
        // `cd "yol" && …`; `cd "$(kod)"` atılmaz.
        regex(#"^\s*cd[ \t]+(?:"[^"`$(]*"|'[^']*'|(?:[^\s;&|"'`$()<>\\]|\\.)+)\s*(?:&&|;|\n)\s*"#),
        regex(#"^\s*#[^\n]*(?:\n|$)\s*"#),
        regex(#"^\s*set(?:[ \t]+[-+]\w+(?:[ \t]+[a-z]+)?)+[ \t\r]*(?:&&|;|\n)\s*"#),
        // `AD=değer` satırı ya da komutun önündeki atama.
        regex(#"^\s*(?:export[ \t]+)?[A-Za-z_]\w*=(?:"(?:[^"`$]|\$(?!\())*"|'[^']*'|(?:[^\s"'`$()<>;&|]|\$(?!\())*)(?:[ \t]*(?:;|&&|\n)\s*|[ \t]+(?=\S))"#),
    ].compactMap(\.self)

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern)
    }

    private static func match(_ expression: NSRegularExpression, in text: String) -> Range<String.Index>? {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).flatMap { Range($0.range, in: text) }
    }

    private static func replacing(_ expression: NSRegularExpression?, in text: String, with replacement: String) -> String {
        guard let expression else { return text }
        return expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
