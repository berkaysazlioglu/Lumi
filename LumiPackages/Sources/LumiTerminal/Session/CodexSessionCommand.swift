import Foundation

/// Codex threads are identified by hook-reported `session_id` values. Unlike
/// Claude, a fresh ID cannot be injected at launch; it is learned at runtime.
public enum CodexSessionCommand {
    public static func resumeCommand(sessionID: String) -> String? {
        guard isSafe(sessionID) else { return nil }
        return "codex resume \(shellQuote(sessionID)) || codex"
    }

    /// Codex 0.156+ terminallerini tek bir arka plan sunucusunda koşturur; sunucu
    /// kendisini İLK başlatan terminalin ortamını taşır ve sonraki terminallerin
    /// hook'ları o terminale (ya da ölmüş bir Lumi'ye) gider — thread kimliği hiç
    /// öğrenilmez (karar 214). `-c` ile açılan Codex kendi sürecinde koşar.
    /// `--no-daemon` eski sürümlerde bilinmeyen bayraktır, bu ayar hepsinde geçerlidir.
    static let isolationFlag = "-c shell_environment_policy.set.LUMI_TERMINAL=on"
    /// Kendi ayarı ya da uzak sunucusu olan komuta dokunulmaz.
    private static let isolationOptOuts = ["-c", "--config", "--no-daemon", "--remote", "--cloud"]

    public static func isolated(_ command: String) -> String {
        let words = command.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.first == "codex", !words.contains(where: { word in
            isolationOptOuts.contains { word == $0 || word.hasPrefix($0 + "=") }
        }) else { return command }
        return command.replacingOccurrences(
            of: #"(^|\|\|\s*)codex(?=\s|$)"#, with: "$1codex \(isolationFlag)", options: .regularExpression
        )
    }

    public static func resumedSessionID(from command: String?) -> String? {
        guard let command else { return nil }
        let pattern = #"(?:^|\s)codex\s+resume\s+(['\"]?)([^\s'\"]+)\1(?:\s|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                  in: command, range: NSRange(command.startIndex..., in: command)
              ),
              let range = Range(match.range(at: 2), in: command) else { return nil }
        let value = String(command[range])
        return isSafe(value) ? value : nil
    }

    public static func isSafe(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:-]{0,511}$"#, options: .regularExpression) != nil
    }

    private static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
