import Foundation

/// Shell komutunun tek satırda okunan hâli (karar 214): login shell sarmalayıcısı
/// ve baştaki kurulum (`cd … &&`, yorum, `set -e`, düz atama) atılır, ilk gerçek
/// satır kalır. Tanınmayan sözdizimi olduğu gibi bırakılır.
public enum TerminalChatCommandText {
    /// Satır zaten sığdığı yerde kesilir; üst sınır yalnız ölçümü sınırlar.
    static let maxRowLength = 400
    /// Bir betiğin gövdesi okunmadan uzun bir `cd` geçilebilsin.
    private static let maxTidiedLength = 4_000

    /// `cd /repo && pnpm test \` … → `pnpm test …`.
    public static func row(_ command: String) -> String {
        let script = String(unwrapped(command).prefix(maxTidiedLength)).trimmed
        let body = withoutLeadingSetup(script)
        let joined = replace(lineContinuation, in: body.isEmpty ? script : body, with: " ")
        let lines = joined.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first else { return "" }
        let words = collapsed(String(first))
        let text = lines.count > 1 ? words + " …" : words
        return text.count > maxRowLength ? String(text.prefix(maxRowLength)) + "…" : text
    }

    /// `/bin/zsh -lc 'git status'` → `git status`; yalnız gövdenin tamamı tek
    /// tırnaklı bir sözcükse (boru hattı ve eşsiz tırnak olduğu gibi kalır).
    public static func unwrapped(_ command: String) -> String {
        guard let prefix = match(loginShellPrefix, in: command) else { return command }
        let quoted = command[prefix.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let quote = quoted.first, quoted.count >= 2 else { return command }
        return (quote == "'" ? singleQuoted(quoted) : doubleQuoted(quoted)) ?? command
    }

    static func withoutLeadingSetup(_ script: String) -> String {
        var text = Substring(script)
        while true {
            let line = String(text)
            let skipped = plainChangeDirectory(in: line)
                ?? match(setupLine, in: line) ?? match(plainAssignment, in: line)
            guard let skipped, !skipped.isEmpty else { return line }
            text = Substring(line[skipped.upperBound...])
        }
    }

    // MARK: - Tırnaklar

    private static func singleQuoted(_ text: String) -> String? {
        let body = text.dropFirst().replacingOccurrences(of: #"'\''"#, with: "\u{0}")
            .replacingOccurrences(of: #"'"'"'"#, with: "\u{0}")
        guard body.last == "'", !body.dropLast().contains("'") else { return nil }
        return body.dropLast().replacingOccurrences(of: "\u{0}", with: "'")
    }

    private static func doubleQuoted(_ text: String) -> String? {
        var result = ""
        var isEscaped = false
        let body = text.dropFirst()
        for index in body.indices {
            let character = body[index]
            if isEscaped {
                if !"$`\"\\".contains(character) { result.append("\\") }
                result.append(character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "\"" {
                return body.index(after: index) == body.endIndex ? result : nil
            } else {
                result.append(character)
            }
        }
        return nil
    }

    // MARK: - Desenler

    /// Komut çalıştırabilen `cd` (`cd $(git rev-parse …)`) atılmaz.
    private static func plainChangeDirectory(in text: String) -> Range<String.Index>? {
        guard let range = match(leadingChangeDirectory, in: text),
              text[range].rangeOfCharacter(from: executableMarks) == nil else { return nil }
        return range
    }

    private static let executableMarks = CharacterSet(charactersIn: "`<>()")
    private static let loginShellPrefix = regex(#"\A\s*(?:[^'"\s]*/)?(?:ba|z|k|da|fi)?sh\s+-[a-zA-Z]*c\s+(?=['"])"#)
    private static let leadingChangeDirectory = regex(
        #"\A\s*cd[ \t]+(?:"[^"\n]*"|(?:[^\s;&|\\"']|'[^'\n]*'|\\\S|\\ )+)\s*(?:&&|;|\n)\s*"#
    )
    private static let setupLine = regex(
        #"\A(?:#[^\n]*(?:\n|\z)|set(?:[ \t]+[-+]\w+(?:[ \t]+[a-z]+)?)+[ \t\r]*(?:&&|;|\n)|\\\r?\n)\s*"#
    )
    private static let plainAssignment = regex(
        #"\A(?:export[ \t]+)?[A-Za-z_]\w*=(?:[\w./:$@%+~-]*|"[\w./:$@%+~ -]*"|'[^'\r\n]*')[ \t]*(?:\r?\n\s*|\z)"#
    )
    private static let lineContinuation = regex(#"[ \t]\\\r?\n[ \t]*"#)

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern)
    }

    private static func match(_ expression: NSRegularExpression?, in text: String) -> Range<String.Index>? {
        expression?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).flatMap { Range($0.range, in: text) }
    }

    private static func replace(_ expression: NSRegularExpression?, in text: String, with template: String) -> String {
        expression?.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template
        ) ?? text
    }

    static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Komut çıktısının okunan hâli: renk kodları atılır, aynı satırı `\r` ile
/// yeniden yazan ilerleme çubukları son karesine iner.
public enum TerminalChatOutputText {
    public static func tidied(_ output: String) -> String {
        let text = TerminalChatText.strippingANSI(output).replacingOccurrences(of: "\r\n", with: "\n")
        guard text.contains("\r") else { return text }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.split(separator: "\r").last.map(String.init) ?? ""
        }.joined(separator: "\n")
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
