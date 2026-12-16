import Foundation

/// `CLAUDE_CONFIG_DIR`'in bir süreç ortamına nasıl girdiği (karar 190).
///
/// Lumi yönetilen bir Claude hesabını seçtiğinde o hesabın profil home'unu
/// `CLAUDE_CONFIG_DIR` olarak verir. Kullanıcının KENDİ değeri (shell'inde ya
/// da Lumi'nin başladığı ortamda tanımlı) karışmasın diye enjeksiyon iki
/// işaretle birlikte yapılır: enjekte edilen değer ve kullanıcının asıl değeri.
/// Lumi bir Lumi terminalinden başlatılırsa (`swift run Lumi`) miras aldığı
/// `CLAUDE_CONFIG_DIR` bir yönetilen hesaba ait olabilir — işaretler sayesinde
/// "System default" yine kullanıcının kendi dizinine çözülür.
public enum ClaudeConfigDirectoryEnvironment {
    public static let variable = "CLAUDE_CONFIG_DIR"
    /// Lumi'nin enjekte ettiği değer (kopyası).
    public static let injectedMarker = "LUMI_CLAUDE_INJECTED_CONFIG_DIR"
    /// Enjeksiyondan önce kullanıcının kendi değeri (yoksa anahtar yazılmaz).
    public static let userValueMarker = "LUMI_CLAUDE_USER_CONFIG_DIR"
    /// Spawn başına ortamda bu değer "System default" demektir: miras kalan
    /// seçimi ezmek için (eski bir resume kaydı) boş dize kullanılır, çünkü
    /// ortam sözlüğü "anahtarı sil" ifade edemez.
    public static let systemDefaultOverride = ""

    /// Kullanıcının kendi `CLAUDE_CONFIG_DIR`'i — Lumi'nin enjekte ettiği değer
    /// sayılmaz. Değer olduğu gibi (literal) döner: Claude Code Keychain servis
    /// adını bu yazımdan türetir, normalize etmek başka bir kayda bakmak olur.
    public static func userConfigDirectory(in environment: [String: String]) -> String? {
        guard let value = nonEmpty(environment[variable]) else { return nil }
        if let injected = nonEmpty(environment[injectedMarker]), injected == value {
            return nonEmpty(environment[userValueMarker])
        }
        return value
    }

    /// `directory` verilirse ortama o yazılır (işaretleriyle); `nil` = System
    /// default: kullanıcının kendi değeri geri konur ya da anahtar silinir.
    public static func applying(_ directory: String?, to environment: [String: String]) -> [String: String] {
        var result = environment
        let userValue = userConfigDirectory(in: environment)
        result[injectedMarker] = nil
        result[userValueMarker] = nil
        guard let directory = nonEmpty(directory) else {
            result[variable] = userValue
            return result
        }
        result[variable] = directory
        result[injectedMarker] = directory
        result[userValueMarker] = userValue
        return result
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
}
