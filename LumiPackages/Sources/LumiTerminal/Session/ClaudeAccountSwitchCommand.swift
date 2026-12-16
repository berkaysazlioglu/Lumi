import Foundation
import LumiKit

/// Karar 191: terminalin Claude'unu başka bir hesapla yeniden başlatan shell
/// komutu. Claude'un hesabı ortamından (`CLAUDE_CONFIG_DIR`) gelir, çalışan
/// süreçte değişemez; claude durdurulup bu komut shell'e yazılır.
///
/// Ortam `/usr/bin/env` ile YALNIZ claude sürecine verilir — her shell'de
/// (zsh/bash/fish) aynı çalışır ve shell'in kendi ortamı değişmez. Konuşma
/// `--resume <id>` ile sürer (transcript'ler `projects` linkiyle her hesabın
/// home'unda aynı dosyalardır, karar 190); bayraklar karar 141 beyaz
/// listesinden geçer. Kimlik yoksa taze claude açılır.
public enum ClaudeAccountSwitchCommand {
    /// Karar 191 eki: yeni oturum — `--resume` yok, Lumi'nin ürettiği kimlik
    /// `--session-id` ile verilir (Lumi oturumu baştan bilir: resume listesi,
    /// telefon chat'i, chat görünümü yeni transcript'e geçer).
    public static func newSession(
        configDirectory: String?,
        userConfigDirectory: String?,
        sessionID: String,
        arguments: [String]
    ) -> String {
        environmentPrefix(configDirectory: configDirectory, userConfigDirectory: userConfigDirectory)
            + AgentProvider.claude.launchCommand + ClaudeSessionCommand.flagsSuffix(arguments)
            + " --session-id \(sessionID)"
    }

    public static func make(
        configDirectory: String?,
        userConfigDirectory: String?,
        sessionID: String?,
        arguments: [String]
    ) -> String {
        let claude = environmentPrefix(configDirectory: configDirectory, userConfigDirectory: userConfigDirectory)
            + AgentProvider.claude.launchCommand
        guard let sessionID, isSafe(sessionID) else {
            return claude + ClaudeSessionCommand.flagsSuffix(arguments)
        }
        // Resume zinciri (resume || aynı kimlikle taze || taze) karar 141'deki gibi.
        return ClaudeSessionCommand.resumeCommand(sessionID: sessionID, arguments: arguments, launcher: claude)
    }

    /// `env -u …` önceki hesabın değişkenlerini temizler, ardından hedef
    /// hesabınkileri yazar (`ClaudeConfigDirectoryEnvironment` kuralı: yönetilen
    /// hesap işaretlerle, System default kullanıcının kendi değeriyle).
    static func environmentPrefix(configDirectory: String?, userConfigDirectory: String?) -> String {
        let keys = [
            ClaudeConfigDirectoryEnvironment.variable,
            ClaudeConfigDirectoryEnvironment.injectedMarker,
            ClaudeConfigDirectoryEnvironment.userValueMarker,
        ]
        var base: [String: String] = [:]
        base[ClaudeConfigDirectoryEnvironment.variable] = userConfigDirectory
        let target = ClaudeConfigDirectoryEnvironment.applying(configDirectory, to: base)
        let unsets = keys.map { "-u \($0)" }.joined(separator: " ")
        let assignments = keys.compactMap { key in target[key].map { "\(key)=\(shellQuoted($0)) " } }.joined()
        return "env \(unsets) \(assignments)"
    }

    private static func isSafe(_ sessionID: String) -> Bool {
        sessionID.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:-]{0,511}$"#, options: .regularExpression) != nil
    }
}
