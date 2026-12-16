import Foundation

/// POSIX tek-tırnak quoting: ' → '\'' . Bir argümanı shell komut satırına
/// güvenle gömmek için (telefondan ve Lumi araçlarından açılan
/// `claude '<prompt>'` terminalleri — karar 89/155).
public func shellQuoted(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Drop edilen dosya path'lerinin shell-güvenli quote'lanması (karar 11 —
/// Electron'daki "boşluklu path bozulur" bug'ı taşınmaz). Karar 192: chat
/// composer'ının görsel ekleri de aynı biçimde yazılır — LumiKit'te ortak.
public enum ShellQuoting {
    private static let safeCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+=:,@%"
    )

    public static func quote(_ path: String) -> String {
        guard !path.isEmpty else { return "''" }
        if path.unicodeScalars.allSatisfy({ safeCharacters.contains($0) }) {
            return path
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func joinedPaths(_ paths: [String]) -> String {
        paths.map(quote).joined(separator: " ")
    }
}
