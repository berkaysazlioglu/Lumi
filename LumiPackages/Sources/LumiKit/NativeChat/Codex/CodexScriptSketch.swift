import Foundation

/// Codex'in "code mode" sarmalayıcısı (`exec`) ham JavaScript'tir; gerçek
/// komutlar ancak bitince öğe olarak yazılır. Bitene dek gösterilecek etiket
/// betikten tahmin edilir — JavaScript'in kendisi asla gösterilmez.
struct CodexScriptSketch: Sendable, Equatable {
    enum Tool: Sendable, Equatable {
        case command
        case patch
        case image
        case web
        case mcp(server: String, tool: String)
        /// Turu bekleten soru; `literal` = soru metinleri, satır satır.
        case question
    }

    let tool: Tool
    /// İlk çağrının metin argümanı: komut, dosya yolu, sorgu.
    var literal: String?
    /// Metin `${…}` ya da `+` ile sürüyor: yalnız baş kısmı biliniyor.
    var isPartial = false

    private static let mcpPrefix = "mcp__"
    private static let toolCall = try? NSRegularExpression(pattern: #"\btools\.([A-Za-z_][A-Za-z0-9_]*)\s*\("#)
    private static let patchFile = try? NSRegularExpression(
        pattern: #"\*\*\* (?:Add|Update|Delete) File: ([^\n\\"'`]+)"#
    )

    /// Gösterilecek bir araç çağırmıyorsa `nil` (`view_image` anlıktır,
    /// `write_stdin` / `wait` yalnız tesisattır).
    static func sketch(script: String) -> CodexScriptSketch? {
        guard let toolCall else { return nil }
        let text = script as NSString
        for match in toolCall.matches(in: script, range: NSRange(location: 0, length: text.length)) {
            // Betiğin içinden sorulan soru, cevabıyla birlikte kendi satırını alır.
            guard let tool = tool(named: text.substring(with: match.range(at: 1))), tool != .question else { continue }
            var sketch = CodexScriptSketch(tool: tool)
            switch tool {
            case .command: (sketch.literal, sketch.isPartial) = argument("cmd", in: text, from: NSMaxRange(match.range))
            case .web: (sketch.literal, sketch.isPartial) = argument("q", in: text, from: NSMaxRange(match.range))
            case .patch: sketch.literal = patchedFile(in: script)
            case .image, .mcp, .question: break
            }
            return sketch
        }
        return nil
    }

    /// Kod modu dışındaki doğrudan çağrı (`function_call`).
    static func sketch(function name: String, namespace: String?, arguments: [String: Any]) -> CodexScriptSketch? {
        guard let tool = tool(named: (namespace.map { $0 + "__" } ?? "") + name) ?? tool(named: name) else { return nil }
        switch tool {
        case .command:
            let argv = (arguments["command"] as? [String]).map(CodexCommandSummary.script)
            return CodexScriptSketch(tool: tool, literal: arguments["cmd"] as? String ?? argv ?? arguments["command"] as? String)
        case .patch:
            return CodexScriptSketch(tool: tool, literal: (arguments["input"] as? String).flatMap(patchedFile))
        case .question:
            let questions = (arguments["questions"] as? [[String: Any]] ?? []).compactMap { $0["question"] as? String }
            return questions.isEmpty ? nil : CodexScriptSketch(tool: tool, literal: questions.joined(separator: "\n"))
        case .image, .web, .mcp:
            return CodexScriptSketch(tool: tool)
        }
    }

    static func patchedFile(in text: String) -> String? {
        guard let patchFile,
              let match = patchFile.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespaces)
    }

    static let questionTool = "request_user_input"

    private static func tool(named name: String) -> Tool? {
        switch name {
        case questionTool: return .question
        case "exec_command", "shell", "shell_command", "local_shell": return .command
        case "apply_patch": return .patch
        case "image_gen__imagegen": return .image
        case "web__run", "web_search": return .web
        default:
            guard name.hasPrefix(mcpPrefix) else { return nil }
            let parts = name.dropFirst(mcpPrefix.count).components(separatedBy: "__")
            guard parts.count >= 2, let server = parts.first, !server.isEmpty else { return nil }
            return .mcp(server: server, tool: parts.dropFirst().joined(separator: "__"))
        }
    }

    // MARK: - JavaScript metni

    /// Çağrıdan sonraki ilk `anahtar: "metin"` argümanı.
    private static func argument(_ key: String, in script: NSString, from start: Int) -> (String?, Bool) {
        guard let pattern = try? NSRegularExpression(pattern: "\\b\(key)[\"']?\\s*:\\s*([\"'`])"),
              let match = pattern.firstMatch(
                  in: script as String, range: NSRange(location: start, length: script.length - start)
              ) else { return (nil, false) }
        return literal(in: script, from: NSMaxRange(match.range), quote: script.character(at: match.range(at: 1).location))
    }

    private static func literal(in script: NSString, from start: Int, quote: unichar) -> (String?, Bool) {
        let (backslash, dollar, brace) = (unichar(0x5C), unichar(0x24), unichar(0x7B))
        let isTemplate = quote == 0x60
        var units: [unichar] = []
        var at = start
        while at < script.length {
            let unit = script.character(at: at)
            if unit == quote {
                return (String(decoding: units, as: UTF16.self), isConcatenated(script, after: at + 1))
            }
            if isTemplate, unit == dollar, at + 1 < script.length, script.character(at: at + 1) == brace {
                return units.isEmpty ? (nil, false) : (String(decoding: units, as: UTF16.self), true)
            }
            if unit == backslash, at + 1 < script.length {
                at += appendEscape(script, at: at + 1, to: &units)
            } else {
                units.append(unit)
            }
            at += 1
        }
        return (nil, false)   // kapanmayan metin
    }

    private static func isConcatenated(_ script: NSString, after start: Int) -> Bool {
        var at = start
        while at < script.length, UnicodeScalar(script.character(at: at)).map(CharacterSet.whitespacesAndNewlines.contains) == true {
            at += 1
        }
        return at < script.length && script.character(at: at) == 0x2B
    }

    /// Ters bölüden sonraki kaçışı ekler; ters bölü dışında tüketilen birim sayısını döner.
    private static func appendEscape(_ script: NSString, at index: Int, to units: inout [unichar]) -> Int {
        let unit = script.character(at: index)
        switch UnicodeScalar(unit).map(Character.init) {
        case "n": units.append(0x0A)
        case "t": units.append(0x09)
        case "r": units.append(0x0D)
        case "\n": break   // satır devamı
        case "u": return appendCode(script, at: index, digits: 4, to: &units)
        case "x": return appendCode(script, at: index, digits: 2, to: &units)
        default: units.append(unit)
        }
        return 1
    }

    private static func appendCode(_ script: NSString, at index: Int, digits: Int, to units: inout [unichar]) -> Int {
        guard index + digits < script.length,
              let code = UInt16(script.substring(with: NSRange(location: index + 1, length: digits)), radix: 16) else {
            return 1
        }
        units.append(code)
        return digits + 1
    }
}
